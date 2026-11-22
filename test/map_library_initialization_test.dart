import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/map_storage/demo_package.dart';
import 'package:offline_navigator/features/map_storage/map_library.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const info = MapInfo(
    name: 'SYNTHETIC initialization-test bundle, not real geography',
    format: 'png',
    west: -22.5,
    south: -21.94304553,
    east: 22.5,
    north: 21.94304553,
    minZoom: 4,
    maxZoom: 6,
    attribution: 'SYNTHETIC TEST DATA',
  );
  const bundles = [
    MapRecord(
      id: 'thika',
      info: info,
      hash: DemoPackage.checksum,
      bytes: 512000,
      bundled: true,
    ),
    MapRecord(
      id: 'synthetic',
      info: info,
      hash: DemoPackage.checksum,
      bytes: 512000,
      bundled: true,
    ),
  ];
  late Directory work, root;
  late File index;
  late MapRecord imported;
  late Map<String, dynamic> validState;
  late Map<String, String> preservedFiles;

  setUp(() async {
    final parent = await Directory('build/a008/d01/tests')
        .create(recursive: true);
    work = await parent.createTemp('initialization-');
    root = await Directory('${work.path}/library').create();
    index = File('${root.path}/library.json');
    // All map files are copies of the explicitly synthetic fixture. No private
    // app storage, real imported maps or original asset metadata is modified.
    for (final bundle in bundles) {
      await File('assets/maps/synthetic_test.mbtiles')
          .copy('${root.path}/${bundle.id}.mbtiles');
    }
    final source = await File('assets/maps/synthetic_test.mbtiles')
        .copy('${work.path}/document.mbtiles');
    final db = sqlite3.open(source.path);
    try {
      db.execute(
        "UPDATE metadata SET value='Synthetic recovery fixture Café' WHERE name='name'",
      );
    } finally {
      db.close();
    }
    final seeded = MapLibrary(root);
    await seeded.initialize(bundles: bundles);
    imported = await seeded.importMap(
      ImportSource(size: await source.length(), open: source.openRead),
      cancel: ImportCancellation(),
    );
    await seeded.select(imported.id);
    validState = jsonDecode(await index.readAsString()) as Map<String, dynamic>;

    // Preserve unrelated files, an invalid hash-named orphan, and a sibling.
    for (final path in [
      '${root.path}/unrelated.txt',
      '${root.path}/unrelated.mbtiles',
      '${root.path}/${'f' * 64}.mbtiles',
      '${root.path}/unrelated-directory/keep.txt',
      '${work.path}/sibling.txt',
    ]) {
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString('Synthetic unrelated file; retain unchanged.');
    }
    preservedFiles = {
      await for (final entity in work.list(recursive: true))
        if (entity is File && entity.uri != index.uri)
          entity.path: await MapLibrary.digest(entity),
    };
  });
  tearDown(() async => work.delete(recursive: true));

  Future<MapLibrary> initialize() async {
    // Each instance models a normal startup; initialize is not a reload API.
    final library = MapLibrary(root);
    await library.initialize(bundles: bundles);
    return library;
  }

  Future<List<File>> quarantines() async => root
      .list()
      .where(
        (entity) =>
            entity is File &&
            entity.uri.pathSegments.last.startsWith('library.corrupt-'),
      )
      .cast<File>()
      .toList();

  Future<void> expectPreserved(MapLibrary library) async {
    expect(library.maps.map((m) => m.id).toSet(), {
      'thika',
      'synthetic',
      imported.id,
    });
    expect(library.maps.length, 3);
    for (final bundle in bundles) {
      final actual = library.maps.singleWhere((m) => m.id == bundle.id);
      expect(actual.bundled, isTrue);
      expect(actual.toJson(), bundle.toJson());
    }
    expect(
      library.maps.singleWhere((m) => m.id == imported.id).toJson(),
      imported.toJson(),
    );
    for (final entry in preservedFiles.entries) {
      expect(
        await MapLibrary.digest(File(entry.key)),
        entry.value,
        reason: entry.key,
      );
    }
  }

  Future<void> expectRejectedRecovery(String contents) async {
    await index.writeAsString(contents);
    final rejectedBytes = await index.readAsBytes();
    // This FIRST call must succeed, not quarantine and require a second start.
    final first = await initialize();
    expect(first.selectedId, 'thika');
    expect(first.warning, contains('Library metadata was damaged.'));
    await expectPreserved(first);
    final saved = await quarantines();
    expect(saved, hasLength(1));
    expect(await saved.single.readAsBytes(), rejectedBytes);
    expect(jsonDecode(await index.readAsString()), {
      'version': 1,
      'selected': 'thika',
      'maps': [imported.toJson()],
    });

    // The recovered package is usable immediately, with unchanged contents.
    final opened = await first.open(
      first.maps.singleWhere((m) => m.id == imported.id),
    );
    try {
      expect(opened.$2.mbtiles.getTile(z: 4, x: 7, y: 8), isNotNull);
    } finally {
      opened.$2.dispose();
    }
    await first.select(imported.id);
    for (var restart = 0; restart < 2; restart++) {
      final next = await initialize();
      expect(next.selectedId, imported.id);
      expect(next.warning, isNull);
      await expectPreserved(next);
      expect(await quarantines(), hasLength(1));
      expect(await saved.single.readAsBytes(), rejectedBytes);
    }
  }

  test('valid library index preserves imported selection, metadata and functionality', () async {
    final originalIndex = await index.readAsBytes();
    final library = await initialize();
    expect(library.selectedId, imported.id);
    expect(library.warning, isNull);
    expect(await quarantines(), isEmpty);
    expect(await index.readAsBytes(), originalIndex);
    await expectPreserved(library);
    await library.select('synthetic');
    final restarted = await initialize();
    expect(restarted.selectedId, 'synthetic');
    await expectPreserved(restarted);
  });

  test('absent index recovers existing package on first initialization without quarantine', () async {
    await index
        .delete(); // Only this test-created index, never application data.
    final library = await initialize();
    expect(library.selectedId, 'thika');
    expect(await quarantines(), isEmpty);
    await expectPreserved(library);
  });

  test(
    'valid empty maps list retains orphan recovery and valid bundled selection',
    () async {
      await index.writeAsString(
        jsonEncode({...validState, 'maps': [], 'selected': 'synthetic'}),
      );
      final library = await initialize();
      expect(library.selectedId, 'synthetic');
      expect(await quarantines(), isEmpty);
      await expectPreserved(library);
    },
  );

  test(
    'missing optional selected field remains valid and falls back to Thika',
    () async {
      final state = Map<String, dynamic>.of(validState)..remove('selected');
      await index.writeAsString(jsonEncode(state));
      final library = await initialize();
      expect(library.selectedId, 'thika');
      expect(library.warning, isNull);
      expect(await quarantines(), isEmpty);
      await expectPreserved(library);
    },
  );

  for (final selection in <String, Object?>{
    'null': null,
    'unknown identity': 'not-a-map',
    'wrong type': {'invalid': true},
  }.entries) {
    test(
      'invalid optional selection (${selection.key}) keeps existing fallback rules',
      () async {
        await index.writeAsString(
          jsonEncode({...validState, 'selected': selection.value}),
        );
        final library = await initialize();
        expect(library.selectedId, 'thika');
        expect(library.warning, isNull);
        expect(await quarantines(), isEmpty);
        await expectPreserved(library);
      },
    );
  }

  test(
    'unknown envelope fields do not introduce stricter index rejection',
    () async {
      await index.writeAsString(
        jsonEncode({
          ...validState,
          'extra': {'ignored': true},
        }),
      );
      final library = await initialize();
      expect(library.selectedId, imported.id);
      expect(library.warning, isNull);
      expect(await quarantines(), isEmpty);
      await expectPreserved(library);
    },
  );

  test('invalid individual entries retain skip-and-recover policy without whole-index quarantine', () async {
    await index.writeAsString(
      jsonEncode({
        ...validState,
        'maps': [
          null,
          42,
          'bad',
          {'invalid': true},
          imported.toJson(),
        ],
      }),
    );
    final library = await initialize();
    expect(library.selectedId, imported.id);
    expect(library.warning, contains('Some library entries were invalid'));
    expect(await quarantines(), isEmpty);
    await expectPreserved(library);
  });

  final rejected = <String, String Function()>{
    'malformed JSON': () => '{',
    'D01 string maps': () => jsonEncode({...validState, 'maps': 'not-a-list'}),
    'object maps': () => jsonEncode({
      ...validState,
      'maps': {'invalid': true},
    }),
    'null maps': () => jsonEncode({...validState, 'maps': null}),
    'numeric maps': () => jsonEncode({...validState, 'maps': 42}),
    'boolean maps': () => jsonEncode({...validState, 'maps': false}),
    'missing required maps': () =>
        jsonEncode(Map<String, dynamic>.of(validState)..remove('maps')),
    'missing required version': () =>
        jsonEncode(Map<String, dynamic>.of(validState)..remove('version')),
    'unsupported version': () => jsonEncode({...validState, 'version': 2}),
    'string version': () => jsonEncode({...validState, 'version': '1'}),
    'empty object': () => '{}',
    'root list': () => '[]',
    'root scalar': () => '42',
    'root null': () => 'null',
    'over-limit maps list': () => jsonEncode({
      ...validState,
      'maps': List.filled(101, imported.toJson()),
    }),
    'oversized index': () =>
        jsonEncode({...validState, 'extra': 'x' * (1024 * 1024)}),
  };
  for (final entry in rejected.entries) {
    test(
      'rejected ${entry.key}: first-start recovery, quarantine and repeated restart preserve files',
      () async {
        await expectRejectedRecovery(entry.value());
      },
    );
  }
}
