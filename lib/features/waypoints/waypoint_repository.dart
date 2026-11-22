import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'waypoint.dart';
import 'waypoint_backup.dart';

/// Short-lived, serialized worker-isolate connections. No SQLite handles cross
/// isolates or remain open between operations; map providers never use this DB.
class WaypointRepository {
  WaypointRepository._(this.path);
  final String path;
  Future<void> _tail = Future.value();
  bool _closed = false;
  static const schemaVersion = 1;
  static const applicationId = 0x4f4e5750; // ONWP

  static Future<WaypointRepository> open(String path) async {
    if (!path.endsWith('.sqlite')) {
      throw const WaypointException(
        'Waypoints require a separate .sqlite database, never MBTiles.',
      );
    }
    final repository = WaypointRepository._(File(path).absolute.path);
    await repository._request('initialize');
    return repository;
  }

  Future<T> _request<T>(String operation, [Object? argument]) {
    if (_closed) {
      return Future.error(
        const WaypointException('Waypoint database is closed.'),
      );
    }
    final path =
        this.path; // Capture data only, never this repository or its queue.
    final next = _tail.then(
      (_) => Isolate.run<T>(() => _execute(path, operation, argument) as T),
    );
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<Waypoint> create(WaypointInput input) => _request('create', input);
  Future<List<Waypoint>> list() => _request('list');
  Future<Waypoint?> getById(String id) => _request('get', id);
  Future<List<Waypoint>> searchByName(String query) =>
      _request('search', normalizeWaypointName(query).toLowerCase());
  Future<Waypoint> update(String id, WaypointInput input) =>
      _request('update', (id, input));
  Future<void> delete(String id) => _request('delete', id);
  Future<Uint8List> exportBackup(DateTime exportedAt) =>
      _request('exportBackup', exportedAt);
  Future<WaypointRestorePlan> previewRestore(WaypointBackup backup) =>
      _request('previewRestore', backup);
  Future<WaypointRestoreResult> restore(WaypointRestorePlan plan) =>
      _request('restore', plan);
  Future<void> close() async {
    _closed = true;
    await _tail;
  }
}

Object? _execute(String path, String operation, Object? argument) {
  Database? db;
  try {
    if (operation == 'initialize') {
      Directory(File(path).parent.path).createSync(recursive: true);
    }
    db = sqlite3.open(
      path,
      mode: operation == 'initialize'
          ? OpenMode.readWriteCreate
          : OpenMode.readWrite,
    );
    db.execute('PRAGMA busy_timeout=3000; PRAGMA trusted_schema=OFF;');
    if (operation == 'initialize') {
      _initialize(db);
      return null;
    }
    _checkVersion(db);
    switch (operation) {
      case 'exportBackup':
        return _transaction(db, () {
          final statement = db!.prepare('SELECT * FROM waypoints ORDER BY id');
          try {
            final cursor = statement.selectCursor();
            Iterable<Waypoint> points() sync* {
              while (cursor.moveNext()) {
                yield Waypoint.fromRow(cursor.current);
              }
            }

            return WaypointBackup.encode(points(), argument as DateTime);
          } finally {
            statement.close();
          }
        }, write: false);
      case 'previewRestore':
        return _transaction(
          db,
          () => _restorePlan(db!, argument as WaypointBackup),
          write: false,
        );
      case 'restore':
        return _transaction(db, () {
          final expected = argument as WaypointRestorePlan;
          final plan = _restorePlan(db!, expected.backup);
          if (plan.signature != expected.signature) {
            throw const WaypointException(
              'Saved waypoints changed. Preview the backup again; no data was changed.',
            );
          }
          if (!plan.fits) {
            throw const WaypointException(
              'Restore would exceed 10,000 saved waypoints. No data was changed.',
            );
          }
          for (final point in plan.additions) {
            _write(
              db,
              'INSERT INTO waypoints (id,name,name_key,latitude,longitude,notes,created_at,modified_at) VALUES (?,?,?,?,?,?,?,?)',
              [
                point.id,
                point.name,
                point.name.toLowerCase(),
                point.latitude,
                point.longitude,
                point.notes,
                point.createdAt.millisecondsSinceEpoch,
                point.modifiedAt.millisecondsSinceEpoch,
              ],
            );
          }
          // Read inside the transaction: a failed refresh rolls back the inserts.
          // No fallible post-commit reload can misreport a committed restore.
          final items = _select(
            db,
            'SELECT * FROM waypoints ORDER BY name_key,id',
          ).map(Waypoint.fromRow).toList();
          return WaypointRestoreResult(
            plan.additions.length,
            plan.identical,
            plan.conflicts.length,
            items,
          );
        });
      case 'list':
        return _select(
          db,
          'SELECT * FROM waypoints ORDER BY name_key,id',
        ).map(Waypoint.fromRow).toList();
      case 'search':
        return _select(
          db,
          'SELECT * FROM waypoints WHERE instr(name_key,?)>0 ORDER BY name_key,id',
          [argument],
        ).map(Waypoint.fromRow).toList();
      case 'get':
        return _get(db, argument as String);
      case 'create':
        return _transaction(db, () {
          if ((_select(db!, 'SELECT count(*) AS n FROM waypoints').single['n']
                  as int) >=
              10000) {
            throw const WaypointException(
              'Waypoint limit reached (10,000). No data was changed.',
            );
          }
          final input = argument as WaypointInput;
          final random = Random.secure();
          final id = List.generate(
            16,
            (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
          final now = DateTime.now().toUtc().millisecondsSinceEpoch;
          _write(
            db,
            'INSERT INTO waypoints (id,name,name_key,latitude,longitude,notes,created_at,modified_at) VALUES (?,?,?,?,?,?,?,?)',
            [
              id,
              input.name,
              input.name.toLowerCase(),
              input.latitude,
              input.longitude,
              input.notes,
              now,
              now,
            ],
          );
          return _get(db, id)!;
        });
      case 'update':
        return _transaction(db, () {
          final (id, input) = argument as (String, WaypointInput);
          final previous = _get(db!, id);
          if (previous == null) {
            throw const WaypointException(
              'Waypoint no longer exists. Refresh the list.',
            );
          }
          final modified = max(
            DateTime.now().toUtc().millisecondsSinceEpoch,
            previous.modifiedAt.millisecondsSinceEpoch + 1,
          );
          _write(
            db,
            'UPDATE waypoints SET name=?,name_key=?,latitude=?,longitude=?,notes=?,modified_at=? WHERE id=?',
            [
              input.name,
              input.name.toLowerCase(),
              input.latitude,
              input.longitude,
              input.notes,
              modified,
              id,
            ],
          );
          return _get(db, id)!;
        });
      case 'delete':
        return _transaction(db, () {
          _write(db!, 'DELETE FROM waypoints WHERE id=?', [argument]);
          if (db.updatedRows != 1) {
            throw const WaypointException(
              'Waypoint no longer exists. Refresh the list.',
            );
          }
          return null;
        });
      default:
        throw const WaypointException('Unsupported waypoint operation.');
    }
  } on WaypointException {
    rethrow;
  } on SqliteException {
    throw const WaypointException(
      'Could not access the waypoint database (storage, lock or SQLite error). Data was not reset. Retry after checking storage.',
    );
  } on FileSystemException {
    throw const WaypointException(
      'Waypoint storage is unavailable. Existing data was not reset.',
    );
  } catch (_) {
    throw const WaypointException(
      'Waypoint data could not be read safely. Database preserved; no automatic reset was attempted.',
    );
  } finally {
    db?.close();
  }
}

List<Row> _select(
  Database db,
  String sql, [
  List<Object?> parameters = const [],
]) {
  final statement = db.prepare(sql);
  try {
    return statement.select(parameters).toList();
  } finally {
    statement.close();
  }
}

void _write(Database db, String sql, List<Object?> parameters) {
  final statement = db.prepare(sql);
  try {
    statement.execute(parameters);
  } finally {
    statement.close();
  }
}

Waypoint? _get(Database db, String id) {
  final rows = _select(db, 'SELECT * FROM waypoints WHERE id=?', [id]);
  return rows.isEmpty ? null : Waypoint.fromRow(rows.single);
}

WaypointRestorePlan _restorePlan(Database db, WaypointBackup backup) =>
    WaypointRestorePlan.compare(
      backup,
      savedCount:
          _select(db, 'SELECT count(*) AS n FROM waypoints').single['n'] as int,
      lookup: (id) => _get(db, id),
    );

T _transaction<T>(Database db, T Function() action, {bool write = true}) {
  db.execute(write ? 'BEGIN IMMEDIATE' : 'BEGIN');
  try {
    final result = action();
    db.execute('COMMIT');
    return result;
  } catch (_) {
    try {
      db.execute('ROLLBACK');
    } catch (_) {
      // Preserve the original failure; closing the connection is the final
      // rollback/recovery boundary if storage itself prevented this statement.
    }
    rethrow;
  }
}

void _checkVersion(Database db) {
  final version = db.userVersion;
  final app = db.select('PRAGMA application_id').single.values.single;
  if (version != WaypointRepository.schemaVersion ||
      app != WaypointRepository.applicationId) {
    throw const WaypointException(
      'Unsupported waypoint schema/version. Database preserved; use a compatible app or an explicit migration.',
    );
  }
}

void _initialize(Database db) {
  // v0 -> v1 ONLY for an empty, unclaimed database. All future migrations must
  // be explicit transactional steps. Never downgrade, drop or recreate data.
  final version = db.userVersion;
  final app = db.select('PRAGMA application_id').single.values.single;
  if (version == 0 && app == 0) {
    if (db
        .select(
          "SELECT name FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' LIMIT 1",
        )
        .isNotEmpty) {
      throw const WaypointException(
        'Unrecognized existing database. It was preserved, not replaced.',
      );
    }
    _transaction(db, () {
      db.execute(
        '''CREATE TABLE waypoints (
        id TEXT PRIMARY KEY NOT NULL CHECK(length(id)=32),
        name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 120),
        name_key TEXT NOT NULL,
        latitude REAL NOT NULL CHECK(latitude BETWEEN -85.05112878 AND 85.05112878),
        longitude REAL NOT NULL CHECK(longitude BETWEEN -180 AND 180),
        notes TEXT CHECK(notes IS NULL OR length(notes)<=4000),
        created_at INTEGER NOT NULL,
        modified_at INTEGER NOT NULL CHECK(modified_at>=created_at)
      ); CREATE INDEX waypoints_name_key ON waypoints(name_key,id);
      PRAGMA application_id=${WaypointRepository.applicationId}; PRAGMA user_version=1;''',
      );
    });
  }
  _checkVersion(db);
  if (db.select('PRAGMA quick_check(1)').single.values.single != 'ok') {
    throw const WaypointException(
      'Waypoint integrity check failed. Database preserved.',
    );
  }
  _select(
    db,
    'SELECT id,name,name_key,latitude,longitude,notes,created_at,modified_at FROM waypoints LIMIT 0',
  );
}
