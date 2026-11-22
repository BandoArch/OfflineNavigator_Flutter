import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/map_storage/demo_package.dart';
import 'package:offline_navigator/features/map_storage/map_library.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:offline_navigator/features/map_storage/mbtiles_validator.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory work;
  late File source;
  final validator = MbtilesValidator();
  const bundle = MapRecord(
    id: 'thika',
    hash: 'bundled-hash',
    bytes: 512000,
    bundled: true,
    info: MapInfo(
      name: 'Protected test bundle',
      format: 'png',
      west: -22.5,
      south: -21.94304553,
      east: 22.5,
      north: 21.94304553,
      minZoom: 4,
      maxZoom: 6,
    ),
  );

  setUp(() async {
    final parent = await Directory('build/a004-tests').create(recursive: true);
    work = await parent.createTemp('case-');
    source = await File('assets/maps/synthetic_test.mbtiles')
        .copy('${work.path}/document.mbtiles');
    final db = sqlite3.open(source.path);
    db.execute(
      "UPDATE metadata SET value='Imported orientation fixture' WHERE name='name'",
    );
    db.close();
  });
  tearDown(() async {
    await work.delete(recursive: true);
  });

  Future<MapLibrary> library({
    Future<int?> Function()? space,
    Future<void> Function(File, List<int>)? write,
  }) async {
    final lib = MapLibrary(
      Directory('${work.path}/library'),
      freeBytes: space,
      writeChunk: write,
    );
    await lib.initialize(bundles: [bundle]);
    return lib;
  }

  ImportSource document([File? file]) => ImportSource(
    size: (file ?? source).lengthSync(),
    open: (file ?? source).openRead,
  );
  Matcher failure(MapFailureCode code) =>
      isA<MapFailure>().having((e) => e.code, 'typed code', code);
  Future<void> mutate(String sql) async {
    final db = sqlite3.open(source.path);
    db.execute(sql);
    db.close();
  }

  test(
    'native SQLite validation accepts bundled Thika and synthetic unchanged',
    () async {
      final thika = await validator.validate('assets/maps/thika_demo.mbtiles');
      final demo = await validator.validate(
        'assets/maps/synthetic_test.mbtiles',
      );
      expect(thika.name, 'Thika extract demo');
      expect(thika.longitude, 37.054365);
      expect(thika.minZoom, 14);
      expect(demo.maxZoom, 6);
      expect(
        await MapLibrary.digest(File('assets/maps/synthetic_test.mbtiles')),
        DemoPackage.checksum,
      );
    },
  );

  test(
    'successful streamed import, persistent selection, reopen and deletion',
    () async {
      final lib = await library();
      final before = await MapLibrary.digest(source);
      final record = await lib.importMap(
        document(),
        cancel: ImportCancellation(),
      );
      expect(record.info.name, 'Imported orientation fixture');
      expect(record.id, before);
      final opened = await lib.open(record);
      expect(opened.$1.info.west, -22.5);
      expect(opened.$2.mbtiles.getTile(z: 4, x: 7, y: 8), isNotNull);
      opened.$2.dispose();
      opened.$2.dispose(); // idempotent owned connection closure
      await lib.select(record.id);
      final restarted = MapLibrary(lib.root);
      await restarted.initialize(bundles: [bundle]);
      expect(restarted.selected.id, record.id);
      await expectLater(
        restarted.remove(record.id),
        throwsA(failure(MapFailureCode.busy)),
      );
      await restarted.select('thika');
      await restarted.remove(record.id);
      expect(
        await File('${lib.root.path}/${record.id}.mbtiles').exists(),
        isFalse,
      );
      expect(await source.exists(), isTrue);
      expect(
        await MapLibrary.digest(source),
        before,
      ); // original document never written
      expect(restarted.maps.single.bundled, isTrue);
    },
  );

  test('invalid SQLite has typed failure', () async {
    await source.writeAsString('not a database');
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.sqlite)),
    );
  });

  test('JPEG raster packages are decoded and accepted', () async {
    final db = sqlite3.open(source.path);
    db.execute("UPDATE metadata SET value='jpg' WHERE name='format'");
    db.execute('UPDATE tiles SET tile_data=?', [
      await File('test/fixtures/jpeg256.jpg').readAsBytes(),
    ]);
    db.close();
    expect((await validator.validate(source.path)).format, 'jpg');
  });

  test(
    'WAL-mode package rejected without creating database sidecars',
    () async {
      await mutate('PRAGMA journal_mode=WAL');
      await expectLater(
        validator.validate(source.path),
        throwsA(failure(MapFailureCode.unsupported)),
      );
      expect(await File('${source.path}-wal').exists(), isFalse);
      expect(await File('${source.path}-shm').exists(), isFalse);
    },
  );

  test('PBF is rejected distinctly', () async {
    await mutate("UPDATE metadata SET value='pbf' WHERE name='format'");
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.unsupported)),
    );
  });

  test(
    'metadata table absent rejected; optional fields derived without invention',
    () async {
      await mutate(
        "DELETE FROM metadata WHERE name IN ('name','bounds','center','minzoom','maxzoom','format')",
      );
      final info = await validator.validate(source.path);
      expect(info.name, isNull);
      expect(info.derivedBounds, isTrue);
      expect(info.format, 'png');
      expect(info.minZoom, 4);
      expect(info.maxZoom, 6);
      expect(info.attribution, isNull);
      await mutate('DROP TABLE metadata');
      await expectLater(
        validator.validate(source.path),
        throwsA(failure(MapFailureCode.schema)),
      );
    },
  );

  test(
    'invalid, reversed, nonfinite bounds and metadata limits rejected',
    () async {
      for (final bounds in ['1,2,0,3', 'NaN,1,2,3', '1,2,3', '0,-90,2,3']) {
        await mutate("UPDATE metadata SET value='$bounds' WHERE name='bounds'");
        await expectLater(
          validator.validate(source.path),
          throwsA(failure(MapFailureCode.metadata)),
        );
      }
      await mutate(
        "UPDATE metadata SET value='${'x' * 4097}' WHERE name='description'",
      );
      await expectLater(
        validator.validate(source.path),
        throwsA(failure(MapFailureCode.metadata)),
      );
    },
  );

  test(
    'missing optional center uses an existing stored zoom, not a gap',
    () async {
      await mutate(
        "DELETE FROM tiles WHERE zoom_level=5; DELETE FROM metadata WHERE name='center'",
      );
      expect((await validator.validate(source.path)).zoom, 6);
    },
  );

  test('negative coordinates and explicit XYZ scheme rejected', () async {
    await mutate('UPDATE tiles SET tile_column=-1 WHERE rowid=1');
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.coordinates)),
    );
  });

  test('XYZ declarations and bounds inconsistent with TMS fail', () async {
    await mutate("INSERT INTO metadata VALUES ('scheme','xyz')");
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.coordinates)),
    );
    await mutate(
      "DELETE FROM metadata WHERE name='scheme'; UPDATE metadata SET value='90,30,100,40' WHERE name='bounds'",
    );
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.coordinates)),
    );
  });

  test('malformed image bytes and oversized tiles rejected', () async {
    final db = sqlite3.open(source.path);
    db.execute('UPDATE tiles SET tile_data=? WHERE rowid=1', [
      Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0]),
    ]);
    db.close();
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.image)),
    );
    await mutate('UPDATE tiles SET tile_data=zeroblob(2097153) WHERE rowid=1');
    await expectLater(
      validator.validate(source.path),
      throwsA(failure(MapFailureCode.coordinates)),
    );
  });

  test(
    'views, absent unique lookup index and hostile metadata rejected read-only',
    () async {
      await mutate('CREATE VIEW forbidden AS SELECT 1');
      await expectLater(
        validator.validate(source.path),
        throwsA(failure(MapFailureCode.schema)),
      );
      await mutate(
        'DROP VIEW forbidden; ALTER TABLE tiles RENAME TO old_tiles; CREATE TABLE tiles AS SELECT * FROM old_tiles; DROP TABLE old_tiles',
      );
      await expectLater(
        validator.validate(source.path),
        throwsA(failure(MapFailureCode.schema)),
      );
    },
  );

  test(
    'duplicate content rejected; same source filename never collides',
    () async {
      final lib = await library();
      final first = await lib.importMap(
        document(),
        cancel: ImportCancellation(),
      );
      await expectLater(
        lib.importMap(document(), cancel: ImportCancellation()),
        throwsA(failure(MapFailureCode.duplicate)),
      );
      await mutate(
        "UPDATE metadata SET value='Second distinct map with same document filename' WHERE name='name'",
      );
      final second = await lib.importMap(
        document(),
        cancel: ImportCancellation(),
      );
      expect(second.id, isNot(first.id));
      expect(
        await File('${lib.root.path}/${first.id}.mbtiles').exists(),
        isTrue,
      );
      expect(
        await lib.root.list().where((f) => f.path.endsWith('.part')).length,
        0,
      );
    },
  );

  test(
    'interrupted read, early end, cancellation and quota clean stages',
    () async {
      final lib = await library();
      Stream<List<int>> interrupted() async* {
        yield [0, 1, 2];
        throw const FileSystemException('offline provider');
      }

      await expectLater(
        lib.importMap(
          ImportSource(open: interrupted),
          cancel: ImportCancellation(),
        ),
        throwsA(failure(MapFailureCode.io)),
      );
      await expectLater(
        lib.importMap(
          ImportSource(size: 100, open: () => Stream.value([1, 2])),
          cancel: ImportCancellation(),
        ),
        throwsA(failure(MapFailureCode.io)),
      );
      final cancel = ImportCancellation();
      await expectLater(
        lib.importMap(
          document(),
          cancel: cancel,
          progress: (_, _) => cancel.cancel(),
        ),
        throwsA(failure(MapFailureCode.cancelled)),
      );
      await expectLater(
        lib.importMap(
          ImportSource(size: maxMapBytes + 1, open: () => const Stream.empty()),
          cancel: ImportCancellation(),
        ),
        throwsA(failure(MapFailureCode.size)),
      );
      expect(
        await lib.root.list().where((f) => f.path.endsWith('.part')).length,
        0,
      );
      expect(lib.maps.length, 1);
    },
  );

  test('insufficient free space uses test double without writes', () async {
    final lib = await library(space: () async => 1);
    await expectLater(
      lib.importMap(document(), cancel: ImportCancellation()),
      throwsA(failure(MapFailureCode.space)),
    );
    expect(
      await lib.root.list().where((f) => f.path.endsWith('.part')).length,
      0,
    );
  });

  test(
    'permission failure and ENOSPC during copying are typed and cleaned',
    () async {
      for (final code in [13, 28]) {
        final lib = await library(
          write: (_, _) async => throw FileSystemException(
            'test storage failure',
            '',
            OSError('test', code),
          ),
        );
        await expectLater(
          lib.importMap(document(), cancel: ImportCancellation()),
          throwsA(
            failure(code == 28 ? MapFailureCode.space : MapFailureCode.io),
          ),
        );
        expect(
          await lib.root.list().where((f) => f.path.endsWith('.part')).length,
          0,
        );
      }
    },
  );

  test(
    'corrupt index and crash-orphan import recovery preserve data',
    () async {
      final lib = await library();
      final record = await lib.importMap(
        document(),
        cancel: ImportCancellation(),
      );
      await File('${lib.root.path}/library.json').writeAsString('broken JSON');
      await File('${lib.root.path}/import-abc.part')
          .writeAsString('interrupted');
      final restored = MapLibrary(lib.root);
      await restored.initialize(bundles: [bundle]);
      expect(restored.maps.any((m) => m.id == record.id), isTrue);
      expect(restored.selectedId, 'thika');
      expect(restored.warning, isNotNull);
      expect(
        await lib.root
            .list()
            .where((f) => f.path.contains('library.corrupt-'))
            .length,
        1,
      );
      expect(await File('${lib.root.path}/import-abc.part').exists(), isFalse);
    },
  );

  test('missing file and selected identity recover; bundled deletion/path traversal forbidden', () async {
    final lib = await library();
    final record = await lib.importMap(
      document(),
      cancel: ImportCancellation(),
    );
    await lib.select(record.id);
    await File('${lib.root.path}/${record.id}.mbtiles').delete();
    final restored = MapLibrary(lib.root);
    await restored.initialize(bundles: [bundle]);
    expect(restored.selectedId, 'thika');
    await expectLater(
      restored.remove('thika'),
      throwsA(failure(MapFailureCode.protectedMap)),
    );
    await expectLater(
      restored.remove('../document'),
      throwsA(failure(MapFailureCode.protectedMap)),
    );
    expect(await source.exists(), isTrue);
  });
}
