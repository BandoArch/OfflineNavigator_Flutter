import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/map_storage/map_library.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint_repository.dart';
import 'package:sqlite3/sqlite3.dart';

WaypointInput input({
  String name = 'Meeting point',
  double latitude = -1.043395,
  double longitude = 37.054365,
  String? notes,
}) => WaypointInput(
  name: name,
  latitude: latitude,
  longitude: longitude,
  notes: notes,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('model normalizes text; bounds, Unicode lengths and optional notes', () {
    final value = input(
      name: '  Our\n meeting\t point  ',
      notes: '  first  line\r\n second\tline  ',
    );
    expect(value.name, 'Our meeting point');
    expect(value.notes, 'first line\nsecond line');
    expect(input(notes: ' \n\t ').notes, isNull);
    expect(input(name: '😀' * 120).name.runes.length, 120);
    expect(() => input(name: '😀' * 121), throwsA(isA<WaypointException>()));
    expect(() => input(name: '  \n  '), throwsA(isA<WaypointException>()));
    expect(() => input(name: 'x' * 121), throwsA(isA<WaypointException>()));
    expect(() => input(notes: 'x' * 4001), throwsA(isA<WaypointException>()));
    expect(() => input(name: 'bad\x00name'), throwsA(isA<WaypointException>()));
    expect(
      () => input(notes: 'bad\x01note'),
      throwsA(isA<WaypointException>()),
    );
    expect(
      input(latitude: waypointLatitudeLimit, longitude: 180).longitude,
      180,
    );
    expect(
      input(latitude: -waypointLatitudeLimit, longitude: -180).latitude,
      -waypointLatitudeLimit,
    );
  });
  test('model rejects nonfinite and out-of-range coordinates; never substitutes zero', () {
    for (final lat in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
      90.0,
      -90.0,
      waypointLatitudeLimit + 0.000001,
    ]) {
      expect(() => input(latitude: lat), throwsA(isA<WaypointException>()));
    }
    for (final lon in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
      180.000001,
      -180.000001,
    ]) {
      expect(() => input(longitude: lon), throwsA(isA<WaypointException>()));
    }
    expect(input(latitude: 0, longitude: 0).latitude, 0);
  });

  group('native worker-isolate repository', () {
    late Directory work;
    late String path;
    late WaypointRepository repository;
    setUp(() async {
      final parent = await Directory('build/a005-tests')
          .create(recursive: true);
      work = await parent.createTemp('case-');
      path = '${work.path}/waypoints/waypoints.sqlite';
      repository = await WaypointRepository.open(path);
    });
    tearDown(() async {
      await repository.close();
      await work.delete(recursive: true);
    });

    test(
      'schema v1, application ID, numeric coordinates and UTC timestamps',
      () async {
        final waypoint = await repository.create(input());
        expect(waypoint.id, matches(r'^[a-f0-9]{32}$'));
        expect(waypoint.createdAt.isUtc, isTrue);
        expect(waypoint.modifiedAt, waypoint.createdAt);
        final db = sqlite3.open(path);
        expect(db.userVersion, 1);
        expect(
          db.select('PRAGMA application_id').single.values.single,
          WaypointRepository.applicationId,
        );
        final row = db
            .select(
              'SELECT typeof(latitude) AS lat,typeof(longitude) AS lon FROM waypoints',
            )
            .single;
        expect(row['lat'], 'real');
        expect(row['lon'], 'real');
        db.close();
      },
    );
    test(
      'CRUD, editing preserves identity/creation and advances modified time',
      () async {
        final first = await repository.create(input(notes: 'original'));
        final edited = await repository.update(
          first.id,
          input(
            name: 'Renamed',
            latitude: -1.044,
            longitude: 37.055,
            notes: 'updated',
          ),
        );
        expect(edited.id, first.id);
        expect(edited.createdAt, first.createdAt);
        expect(edited.modifiedAt.isAfter(first.modifiedAt), isTrue);
        expect((await repository.getById(first.id))!.name, 'Renamed');
        expect(edited.latitude, -1.044);
        expect(edited.longitude, 37.055);
        expect((await repository.list()).length, 1);
        await repository.delete(first.id);
        expect(await repository.getById(first.id), isNull);
        expect(await repository.list(), isEmpty);
      },
    );
    test(
      'full repository close/reopen preserves independent duplicate-name IDs',
      () async {
        final a = await repository.create(input());
        final b = await repository.create(input());
        expect(a.id, isNot(b.id));
        await repository.close();
        repository = await WaypointRepository.open(path);
        expect(
          (await repository.list()).map((w) => w.id),
          containsAll([a.id, b.id]),
        );
        await repository.delete(a.id);
        expect((await repository.getById(b.id))!.name, b.name);
      },
    );
    test(
      'case-insensitive literal substring search including Unicode',
      () async {
        await repository.create(input(name: 'Thika Café ÄREA'));
        await repository.create(input(name: '100%_literal'));
        expect(
          (await repository.searchByName('cAFÉ äre')).single.name,
          'Thika Café ÄREA',
        );
        expect(
          (await repository.searchByName('%_')).single.name,
          '100%_literal',
        );
        expect(await repository.searchByName('missing'), isEmpty);
        expect((await repository.searchByName('  ')).length, 2);
      },
    );
    test(
      'SQL injection text and ID parameters cannot execute SQL or mass-delete',
      () async {
        final a = await repository.create(
          input(
            name: "Robert'); DROP TABLE waypoints;--",
            notes: "'); DELETE FROM waypoints;--",
          ),
        );
        await repository.create(input());
        expect((await repository.searchByName("Robert');")).single.id, a.id);
        expect(await repository.getById("' OR 1=1 --"), isNull);
        await expectLater(
          repository.delete("' OR 1=1 --"),
          throwsA(isA<WaypointException>()),
        );
        expect((await repository.list()).length, 2);
        await expectLater(
          repository.update('missing', input()),
          throwsA(isA<WaypointException>()),
        );
        expect((await repository.getById(a.id))!.notes, a.notes);
      },
    );
    test(
      'newer version is refused without downgrade, reset or data loss',
      () async {
        final saved = await repository.create(input());
        final db = sqlite3.open(path);
        db.userVersion = 2;
        db.close();
        final before = await MapLibrary.digest(File(path));
        await expectLater(
          WaypointRepository.open(path),
          throwsA(isA<WaypointException>()),
        );
        expect(await MapLibrary.digest(File(path)), before);
        final read = sqlite3.open(path);
        expect(read.userVersion, 2);
        expect(read.select('SELECT id FROM waypoints').single['id'], saved.id);
        read.close();
      },
    );
    test(
      'unclaimed v0 nonempty database is never adopted or overwritten',
      () async {
        final other = '${work.path}/foreign.sqlite';
        final db = sqlite3.open(other);
        db.execute(
          'CREATE TABLE precious(value TEXT); INSERT INTO precious VALUES (\'keep me\')',
        );
        db.close();
        final before = await MapLibrary.digest(File(other));
        await expectLater(
          WaypointRepository.open(other),
          throwsA(isA<WaypointException>()),
        );
        expect(await MapLibrary.digest(File(other)), before);
      },
    );
    test(
      'damaged database and schema errors preserve existing bytes',
      () async {
        final other = File('${work.path}/damaged.sqlite');
        await other.writeAsString('important damaged database bytes');
        final before = await other.readAsBytes();
        await expectLater(
          WaypointRepository.open(other.path),
          throwsA(isA<WaypointException>()),
        );
        expect(await other.readAsBytes(), before);
        final saved = await repository.create(input());
        final db = sqlite3.open(path);
        db.execute('ALTER TABLE waypoints RENAME TO preserved_waypoints');
        db.close();
        await expectLater(
          WaypointRepository.open(path),
          throwsA(isA<WaypointException>()),
        );
        final read = sqlite3.open(path);
        expect(
          read.select('SELECT id FROM preserved_waypoints').single['id'],
          saved.id,
        );
        read.close();
      },
    );
    test(
      'failed SQL update rolls back and does not poison later operations',
      () async {
        final saved = await repository.create(input());
        final db = sqlite3.open(path);
        db.execute(
          "CREATE TRIGGER reject_update BEFORE UPDATE ON waypoints BEGIN SELECT RAISE(ABORT,'test failure'); END;",
        );
        db.close();
        await expectLater(
          repository.update(saved.id, input(name: 'not committed')),
          throwsA(isA<WaypointException>()),
        );
        expect((await repository.getById(saved.id))!.name, saved.name);
        final repair = sqlite3.open(path);
        repair.execute('DROP TRIGGER reject_update');
        repair.close();
        expect(
          (await repository.update(saved.id, input(name: 'retry'))).name,
          'retry',
        );
      },
    );
    test(
      'concurrent queued writes complete; closed repository rejects new work',
      () async {
        final created = await Future.wait(
          List.generate(8, (i) => repository.create(input(name: 'Point $i'))),
        );
        expect(created.map((w) => w.id).toSet().length, 8);
        await repository.close();
        await expectLater(repository.list(), throwsA(isA<WaypointException>()));
      },
    );
    test(
      'map-package deletion and library recovery never touch waypoint DB',
      () async {
        final saved = await repository.create(input());
        final before = await MapLibrary.digest(File(path));
        final source = await File('assets/maps/synthetic_test.mbtiles')
            .copy('${work.path}/import.mbtiles');
        final edit = sqlite3.open(source.path);
        edit.execute(
          "UPDATE metadata SET value='Independent imported test' WHERE name='name'",
        );
        edit.close();
        const bundle = MapRecord(
          id: 'thika',
          hash: 'test',
          bytes: 1,
          bundled: true,
          info: MapInfo(
            format: 'png',
            west: 0,
            south: 0,
            east: 1,
            north: 1,
            minZoom: 4,
            maxZoom: 6,
          ),
        );
        final library = MapLibrary(Directory('${work.path}/map-library'));
        await library.initialize(bundles: [bundle]);
        final imported = await library.importMap(
          ImportSource(size: await source.length(), open: source.openRead),
          cancel: ImportCancellation(),
        );
        await library.select(imported.id);
        await library.select('thika');
        await library.remove(imported.id);
        await File('${library.root.path}/library.json')
            .writeAsString('damaged');
        await MapLibrary(library.root).initialize(bundles: [bundle]);
        expect(await MapLibrary.digest(File(path)), before);
        expect((await repository.getById(saved.id))!.name, saved.name);
      },
    );
    test(
      'foreign application ID is refused without changing user data',
      () async {
        final saved = await repository.create(input());
        final db = sqlite3.open(path);
        db.execute('PRAGMA application_id=123');
        db.close();
        final before = await MapLibrary.digest(File(path));
        await expectLater(
          WaypointRepository.open(path),
          throwsA(isA<WaypointException>()),
        );
        expect(await MapLibrary.digest(File(path)), before);
        final read = sqlite3.open(path);
        expect(read.select('SELECT id FROM waypoints').single['id'], saved.id);
        read.close();
      },
    );
    test(
      'a missing database is not silently recreated by an operation',
      () async {
        final saved = await repository.create(input());
        final moved = await File(path).rename('$path.retained');
        await expectLater(repository.list(), throwsA(isA<WaypointException>()));
        expect(await File(path).exists(), isFalse);
        await moved.rename(path);
        expect((await repository.getById(saved.id))!.id, saved.id);
      },
    );
    test('modified UTC time remains monotonic if the stored time is ahead of the clock', () async {
      final saved = await repository.create(input());
      final future = DateTime.now()
          .toUtc()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch;
      final db = sqlite3.open(path);
      db.execute('UPDATE waypoints SET modified_at=? WHERE id=?', [
        future,
        saved.id,
      ]);
      db.close();
      final updated = await repository.update(
        saved.id,
        input(name: 'Clock-safe update'),
      );
      expect(updated.modifiedAt.millisecondsSinceEpoch, future + 1);
      expect(updated.createdAt, saved.createdAt);
    });

    test(
      'controller reload errors preserve last known markers and permit retry',
      () async {
        final controller = WaypointController(open: () async => repository);
        await controller.load();
        final saved = await controller.save(input());
        final db = sqlite3.open(path);
        db.userVersion = 2;
        db.close();
        await controller.load();
        expect(controller.error, isNotNull);
        expect(controller.items.single.id, saved.id);
        final repair = sqlite3.open(path);
        repair.userVersion = 1;
        repair.close();
        await controller.load();
        expect(controller.error, isNull);
        expect(controller.items.single.id, saved.id);
        controller.dispose();
      },
    );
  });
}
