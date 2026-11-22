import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/location/location_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup.dart';
import 'package:offline_navigator/features/waypoints/waypoint_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup_documents.dart';
import 'package:offline_navigator/features/waypoints/waypoint_repository.dart';
import 'package:sqlite3/sqlite3.dart';

import 'location_fakes.dart';
import 'waypoint_backup_documents_test.dart' show FakeBackupDocuments;
import 'waypoint_backup_test.dart' show backupPoint, backupTime, invalidBackup;

WaypointBackup sample([int count = 2]) => WaypointBackup.decode(
  WaypointBackup.encode(
    List.generate(count, (i) => backupPoint(i + 1)),
    backupTime,
  ),
);
Future<String> fingerprint(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;
  late String path;
  late WaypointRepository repository;
  setUp(() async {
    final parent = await Directory('build/a007/tests').create(recursive: true);
    work = await parent.createTemp('repository-');
    path = '${work.path}/waypoints.sqlite';
    repository = await WaypointRepository.open(path);
  });
  tearDown(() async {
    await repository.close();
    await work.delete(recursive: true);
  });

  test('zero-waypoint repository export/restore keeps schema and DB bytes unchanged', () async {
    final before = await fingerprint(path);
    final bytes = await repository.exportBackup(backupTime);
    expect(WaypointBackup.decode(bytes).waypoints, isEmpty);
    final plan = await repository.previewRestore(sample(0));
    final result = await repository.restore(plan);
    expect(result.imported, 0);
    expect(result.items, isEmpty);
    expect(await fingerprint(path), before);
    final db = sqlite3.open(path);
    expect(db.userVersion, 1);
    expect(
      db.select('PRAGMA application_id').single.values.single,
      WaypointRepository.applicationId,
    );
    db.close();
  });
  test('read-only export snapshot in ID order; roundtrip stable IDs/timestamps and persistence', () async {
    final backup = sample();
    final plan = await repository.previewRestore(backup);
    final before = await fingerprint(path);
    expect(plan.additions.length, 2);
    expect(await fingerprint(path), before);
    final result = await repository.restore(plan);
    expect(result.imported, 2);
    final after = await fingerprint(path);
    final bytes = await repository.exportBackup(backupTime);
    expect(await fingerprint(path), after);
    expect(bytes, WaypointBackup.encode(backup.waypoints, backupTime));
    await repository.close();
    repository = await WaypointRepository.open(path);
    expect(
      (await repository.list()).map(WaypointBackup.record),
      backup.waypoints.map(WaypointBackup.record),
    );
  });
  test('merge adds new IDs, skips identical and exposes conflicts without overwriting', () async {
    await repository.restore(await repository.previewRestore(sample(1)));
    final changed = await repository.update(
      backupPoint(1).id,
      backupPoint(1, name: 'Saved edit').input,
    );
    final bytes = await repository.exportBackup(backupTime);
    final plan = await repository.previewRestore(sample());
    expect(plan.conflicts.single.savedName, 'Saved edit');
    expect(plan.conflicts.single.backupName, backupPoint(1).name);
    expect(plan.additions.length, 1);
    final result = await repository.restore(plan);
    expect((result.imported, result.skipped, result.conflicts), (1, 0, 1));
    expect(
      WaypointBackup.record((await repository.getById(changed.id))!),
      WaypointBackup.record(changed),
    );
    expect(bytes, isNotEmpty);
  });
  test(
    'repeat imports idempotent, identical restore has no DB writes',
    () async {
      await repository.restore(await repository.previewRestore(sample()));
      final before = await fingerprint(path);
      final plan = await repository.previewRestore(sample());
      expect(plan.identical, 2);
      expect(plan.additions, isEmpty);
      final result = await repository.restore(plan);
      expect((result.imported, result.skipped, result.conflicts), (0, 2, 0));
      expect((await repository.list()).length, 2);
      expect(await fingerprint(path), before);
    },
  );
  test('conflict timestamp/content differences retained and repeated conflict does not duplicate', () async {
    final first = backupPoint(1);
    await repository.restore(await repository.previewRestore(sample(1)));
    await repository.update(
      first.id,
      first.input,
    ); // only modified time changes
    final plan = await repository.previewRestore(sample(1));
    expect(plan.conflicts.length, 1);
    final before = await fingerprint(path);
    for (var i = 0; i < 2; i++) {
      final result = await repository.restore(plan);
      expect(result.conflicts, 1);
      expect(result.imported, 0);
    }
    expect(await fingerprint(path), before);
  });
  test('stale preview after add/edit/delete aborts and requires renewed confirmation', () async {
    await repository.restore(await repository.previewRestore(sample(1)));
    var plan = await repository.previewRestore(sample());
    await repository.update(
      backupPoint(1).id,
      backupPoint(1, name: 'Changed').input,
    );
    await expectLater(repository.restore(plan), invalidBackup);
    expect(await repository.getById(backupPoint(2).id), isNull);
    plan = await repository.previewRestore(sample());
    await repository.delete(backupPoint(1).id);
    await expectLater(repository.restore(plan), invalidBackup);
    expect(await repository.list(), isEmpty);
  });
  test('failure on second insert rolls back first insert and preserves existing bytes', () async {
    final existing = await repository.create(
      backupPoint(99, name: 'Existing').input,
    );
    final db = sqlite3.open(path);
    db.execute(
      "CREATE TRIGGER reject_second BEFORE INSERT ON waypoints WHEN NEW.id='${backupPoint(2).id}' BEGIN SELECT RAISE(ABORT,'synthetic failure'); END;",
    );
    db.close();
    final plan = await repository.previewRestore(sample());
    final before = await fingerprint(path);
    await expectLater(repository.restore(plan), invalidBackup);
    expect(await fingerprint(path), before);
    expect((await repository.list()).single.id, existing.id);
    final repair = sqlite3.open(path);
    repair.execute('DROP TRIGGER reject_second');
    repair.close();
    expect((await repository.restore(plan)).imported, 2);
  });
  test('capacity checked under transaction; no partial set or schema rewrite at 10,000', () async {
    final db = sqlite3.open(path);
    db.execute(
      '''WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<10000)
      INSERT INTO waypoints SELECT printf('%032x',i),'Synthetic','synthetic',0.0,0.0,NULL,1700000000123,1700000000456 FROM n''',
    );
    db.close();
    final backup = WaypointBackup.decode(
      WaypointBackup.encode([backupPoint(10001)], backupTime),
    );
    final plan = await repository.previewRestore(backup);
    expect(plan.fits, isFalse);
    final before = await fingerprint(path);
    await expectLater(repository.restore(plan), invalidBackup);
    expect(await fingerprint(path), before);
    expect((await repository.list()).length, 10000);
  });
  test('same names/coordinates with distinct IDs are deliberately separate records', () async {
    final result = await repository.restore(
      await repository.previewRestore(sample()),
    );
    expect(result.imported, 2);
    expect(result.items.map((w) => w.id).toSet().length, 2);
  });
  test(
    'controller publishes committed restore items, clearing prior read error',
    () async {
      final controller = WaypointController(open: () async => repository);
      await controller.load();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final plan = await controller.previewRestore(sample());
      expect(controller.items, isEmpty);
      expect(notifications, 0);
      controller.error = 'Previous read error';
      final result = await controller.restore(plan);
      expect(controller.items.map((w) => w.id), result.items.map((w) => w.id));
      expect(controller.error, isNull);
      expect(notifications, 1);
      controller.dispose();
    },
  );
  test('malformed streamed import leaves real SQLite bytes and existing identity untouched', () async {
    final saved = await repository.create(backupPoint(99).input);
    final before = await fingerprint(path);
    final controller = WaypointController(open: () async => repository);
    await controller.load();
    final documents = FakeBackupDocuments()..use([123]);
    await expectLater(
      WaypointBackupTransfer(controller, documents).preview(),
      invalidBackup,
    );
    expect(await fingerprint(path), before);
    expect((await repository.list()).single.id, saved.id);
    controller.dispose();
  });
  test('failed in-transaction result refresh also rolls back all inserted rows', () async {
    final db = sqlite3.open(path);
    db.execute(
      "INSERT INTO waypoints VALUES ('${'Z' * 32}','Broken','broken',0.0,0.0,NULL,1700000000123,1700000000456)",
    );
    db.close();
    final plan = await repository.previewRestore(sample());
    final before = await fingerprint(path);
    await expectLater(repository.restore(plan), invalidBackup);
    expect(await fingerprint(path), before);
    expect(await repository.getById(backupPoint(1).id), isNull);
    final read = sqlite3.open(path);
    expect(read.select('SELECT count(*) AS n FROM waypoints').single['n'], 1);
    read.close();
  });
  test(
    'queued export is a consistent snapshot between concurrent CRUD writes',
    () async {
      final first = repository.create(backupPoint(99, name: 'First').input);
      final exported = repository.exportBackup(backupTime);
      final second = repository.create(backupPoint(100, name: 'Second').input);
      final a = await first;
      final backup = WaypointBackup.decode(await exported);
      await second;
      expect(backup.waypoints.single.id, a.id);
      expect((await repository.list()).length, 2);
    },
  );

  test('backup/restore never changes MBTiles, map index or transient location session/history', () async {
    final mapPaths = [
      'assets/maps/thika_demo.mbtiles',
      'assets/maps/synthetic_test.mbtiles',
    ];
    final hashes = await Future.wait(mapPaths.map(fingerprint));
    final index = File('${work.path}/map-index.json')
      ..writeAsStringSync('{"selected":"synthetic-test"}');
    final indexHash = await fingerprint(index.path);
    final fake = FakeLocationProvider();
    final location = LocationController(provider: fake, now: () => fake.now);
    await location.enable();
    fake.emit(fake.point());
    final fix = location.fix, starts = fake.positionStarts;
    await repository.restore(await repository.previewRestore(sample()));
    await repository.exportBackup(backupTime);
    expect(location.fix, same(fix));
    expect(location.current, isTrue);
    expect(fake.positionStarts, starts);
    expect(fake.positionCancels, 0);
    expect(await Future.wait(mapPaths.map(fingerprint)), hashes);
    expect(await fingerprint(index.path), indexHash);
    expect(work.listSync().map((f) => f.uri.pathSegments.last).toSet(), {
      'waypoints.sqlite',
      'map-index.json',
    });
    location.dispose();
    fake.close();
  });
}
