import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/map_storage/map_library.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_repository.dart';

import 'support/map_deletion_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DeletionFixture f;
  late MapRecord victim, other;
  late Map<String, String> preserved;
  setUp(() async {
    f = await DeletionFixture.create();
    victim = await f.import('victim');
    other = await f.import('retained');
    await f.library.select(other.id);
    preserved = {};
    for (final path in [
      '${f.root.path}/unrelated.json',
      '${f.root.path}/unrelated.mbtiles',
      '${f.root.path}/nested/keep.txt',
      '${f.work.path}/synthetic-backup.json',
    ]) {
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString('SYNTHETIC unrelated data; preserve exactly.');
      preserved[path] = await MapLibrary.digest(file);
    }
    for (final file in [
      f.package(other.id),
      f.package('thika'),
      ...f.sources,
    ]) {
      preserved[file.path] = await MapLibrary.digest(file);
    }
  });
  tearDown(() async => f.dispose());

  Matcher failure(MapFailureCode code) =>
      isA<MapFailure>().having((e) => e.code, 'code', code);

  Future<void> expectPreserved(MapLibrary library) async {
    expect(
      library.maps.singleWhere((m) => m.id == other.id).toJson(),
      other.toJson(),
    );
    expect(library.maps.singleWhere((m) => m.id == 'thika').bundled, isTrue);
    for (final entry in preserved.entries) {
      final file = File(entry.key);
      expect(await MapLibrary.digest(file), entry.value, reason: entry.key);
      final prefix = f.root.absolute.uri.path;
      if (file.absolute.uri.path.startsWith(prefix)) {
        final relative = file.absolute.uri.path.substring(prefix.length);
        expect(
          await MapLibrary.digest(File('${library.root.path}/$relative')),
          entry.value,
          reason: 'Restart copy: $relative',
        );
      }
    }
  }

  Future<void> expectRemoved(Directory root, {String? selected}) async {
    for (var restart = 0; restart < 2; restart++) {
      final library = await f.restart(root);
      expect(library.maps.any((m) => m.id == victim.id), isFalse);
      expect(library.selectedId, selected ?? other.id);
      expect(await File('${root.path}/${victim.id}.mbtiles').exists(), isFalse);
      await expectPreserved(library);
    }
  }

  Future<void> pause(
    Future<void> Function() action,
    bool Function(StorageEvent) point,
    Future<void> Function(Directory) inspect,
  ) async {
    final gate = StorageGate(point);
    Object? error;
    final operation = observeStorage<void>(gate.observe, action).catchError((
      Object e,
    ) {
      error = e;
    });
    try {
      await gate.arrived.future.timeout(const Duration(seconds: 15));
      await inspect(await f.snapshot());
    } finally {
      gate.release();
      await operation;
    }
    expect(error, isNull);
  }

  Future<void> failIndexWrite() async {
    await expectLater(
      observeStorage<void>((e) async {
        if (e.operation == 'write' &&
            !e.after &&
            e.name == 'library.json.staged') {
          throw const FileSystemException('SYNTHETIC metadata write failure');
        }
      }, () => f.library.remove(victim.id)),
      throwsA(failure(MapFailureCode.io)),
    );
    expect(await f.pending(victim.id).exists(), isTrue);
    expect(await f.package(victim.id).exists(), isFalse);
    expect((await f.indexedIds()).contains(victim.id), isTrue);
    expect(f.library.maps.any((m) => m.id == victim.id), isFalse);
    expect(f.library.warning, contains('pending'));
  }

  test(
    'normal deletion, successful restart and stale repeated request are safe',
    () async {
      await f.library.remove(victim.id);
      expect(await f.pending(victim.id).exists(), isFalse);
      expect((await f.indexedIds()).contains(victim.id), isFalse);
      await expectLater(
        f.library.remove(victim.id),
        throwsA(failure(MapFailureCode.protectedMap)),
      );
      await expectRemoved(f.root);
      final opened = await (await f.restart()).open(other);
      try {
        expect(opened.$2.mbtiles.getTile(z: 4, x: 7, y: 8), isNotNull);
      } finally {
        opened.$2.dispose();
      }
    },
  );

  test(
    'before request and before active-map fallback there is no durable delete',
    () async {
      await f.library.select(victim.id);
      final copy = await f.snapshot();
      final restarted = await f.restart(copy);
      expect(restarted.selectedId, victim.id);
      expect(restarted.maps.any((m) => m.id == victim.id), isTrue);
      await expectPreserved(restarted);
    },
  );

  test(
    'active-map guard refuses removal without any storage mutation',
    () async {
      await f.library.select(victim.id);
      final bytes = await f.index.readAsBytes();
      var events = 0;
      await expectLater(
        observeStorage<void>((_) async {
          events++;
        }, () => f.library.remove(victim.id)),
        throwsA(failure(MapFailureCode.busy)),
      );
      expect(events, 0);
      expect(await f.index.readAsBytes(), bytes);
      expect(await MapLibrary.digest(f.package(victim.id)), victim.hash);
      expect((await f.restart()).selectedId, victim.id);
    },
  );

  test('fallback persisted before active deletion leaves package intact if interrupted', () async {
    await f.library.select(victim.id);
    final opened = await f.library.open(victim);
    await f.library.select('thika');
    opened.$2.dispose();
    final restarted = await f.restart(await f.snapshot());
    expect(restarted.selectedId, 'thika');
    expect(restarted.maps.any((m) => m.id == victim.id), isTrue);
    await expectPreserved(restarted);
  });

  for (final active in [false, true]) {
    final points = <String, bool Function(StorageEvent)>{
      'before intent rename': (e) =>
          e.operation == 'rename' &&
          !e.after &&
          e.name == '${victim.id}.mbtiles',
      'after intent rename before metadata write': (e) =>
          e.operation == 'rename' &&
          e.after &&
          e.name == '${victim.id}.mbtiles',
      'index stage flushed before replacement': (e) =>
          e.operation == 'write' && e.after && e.name == 'library.json.staged',
      'index persistence before physical unlink': (e) =>
          e.operation == 'delete' && !e.after,
      'physical unlink before return': (e) =>
          e.operation == 'delete' && e.after,
    };
    for (final point in points.entries) {
      test('interrupted ${point.key}, formerly active=$active', () async {
        if (active) {
          await f.library.select(victim.id);
          final opened = await f.library.open(victim);
          await f.library.select('thika');
          opened.$2.dispose(); // Home's existing close-before-remove contract.
        }
        await pause(() => f.library.remove(victim.id), point.value, (
          copy,
        ) async {
          if (point.key == 'before intent rename') {
            final restarted = await f.restart(copy);
            expect(restarted.maps.any((m) => m.id == victim.id), isTrue);
            expect(restarted.selectedId, active ? 'thika' : other.id);
            expect(
              await File('${copy.path}/delete-${victim.id}.pending').exists(),
              isFalse,
            );
            await expectPreserved(restarted);
          } else {
            await expectRemoved(copy, selected: active ? 'thika' : other.id);
            expect(
              await File('${copy.path}/delete-${victim.id}.pending').exists(),
              isFalse,
            );
          }
        });
        await expectRemoved(f.root, selected: active ? 'thika' : other.id);
      });
    }
  }

  test(
    'rename failure precedes intent and leaves bytes, index and memory intact',
    () async {
      final bytes = await f.index.readAsBytes();
      await expectLater(
        observeStorage<void>((e) async {
          if (e.operation == 'rename' &&
              !e.after &&
              e.name == '${victim.id}.mbtiles') {
            throw const FileSystemException('SYNTHETIC rename failure');
          }
        }, () => f.library.remove(victim.id)),
        throwsA(failure(MapFailureCode.io)),
      );
      expect(await f.index.readAsBytes(), bytes);
      expect(await MapLibrary.digest(f.package(victim.id)), victim.hash);
      expect(f.library.maps.any((m) => m.id == victim.id), isTrue);
      expect(await f.pending(victim.id).exists(), isFalse);
      await expectPreserved(await f.restart());
      await f.library.remove(victim.id); // Busy flag released, retry succeeds.
      await expectRemoved(f.root);
    },
  );

  for (final operation in ['write', 'rename']) {
    test(
      'index $operation failure after intent retains bytes without canonical rollback',
      () async {
        var deletes = 0;
        await expectLater(
          observeStorage<void>((e) async {
            if (e.operation == 'delete') deletes++;
            if (e.operation == operation &&
                !e.after &&
                e.name == 'library.json.staged') {
              throw const FileSystemException(
                'SYNTHETIC index persistence failure',
              );
            }
          }, () => f.library.remove(victim.id)),
          throwsA(failure(MapFailureCode.io)),
        );
        expect(deletes, 0);
        expect(await f.package(victim.id).exists(), isFalse);
        expect(await MapLibrary.digest(f.pending(victim.id)), victim.hash);
        expect((await f.indexedIds()).contains(victim.id), isTrue);
        expect(f.library.maps.any((m) => m.id == victim.id), isFalse);
        await expectRemoved(f.root);
        expect(await f.pending(victim.id).exists(), isFalse);
      },
    );
  }

  test('unlink failure keeps intent; repeated cleanup failures never resurrect a map', () async {
    Future<void> denyUnlink(StorageEvent e) async {
      if (e.operation == 'delete' &&
          !e.after &&
          e.name == 'delete-${victim.id}.pending') {
        throw const FileSystemException('SYNTHETIC unlink failure');
      }
    }

    await observeStorage<void>(denyUnlink, () => f.library.remove(victim.id));
    expect(f.library.warning, contains('cleanup is pending'));
    expect((await f.indexedIds()).contains(victim.id), isFalse);
    for (var restart = 0; restart < 2; restart++) {
      final next = await observeStorage<MapLibrary>(
        denyUnlink,
        () => f.restart(),
      );
      expect(next.maps.any((m) => m.id == victim.id), isFalse);
      expect(next.warning, contains('cleanup is pending'));
      expect(await MapLibrary.digest(f.pending(victim.id)), victim.hash);
      await expectPreserved(next);
    }
    await expectRemoved(f.root);
    expect(await f.pending(victim.id).exists(), isFalse);
    expect((await f.restart()).warning, isNull);
  });

  test('startup index failure must not unlink staged bytes; later startup converges', () async {
    await failIndexWrite();
    var deletes = 0;
    await expectLater(
      observeStorage<void>(
        (e) async {
          if (e.operation == 'delete') deletes++;
          if (e.operation == 'write' &&
              !e.after &&
              e.name == 'library.json.staged') {
            throw const FileSystemException('SYNTHETIC recovery index failure');
          }
        },
        () async {
          await f.restart();
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(deletes, 0);
    expect(await MapLibrary.digest(f.pending(victim.id)), victim.hash);
    await expectRemoved(f.root);
  });

  for (final after in [false, true]) {
    test(
      'recovery interrupted ${after ? 'after' : 'before'} unlink is idempotent',
      () async {
        await failIndexWrite();
        await pause(
          () async {
            await f.restart();
          },
          (e) => e.operation == 'delete' && e.after == after,
          (copy) async {
            await expectRemoved(copy);
          },
        );
        await expectRemoved(f.root);
        expect(await f.pending(victim.id).exists(), isFalse);
      },
    );
  }

  test(
    'stage verification read failure retains bytes and retries safely',
    () async {
      await observeStorage<void>((e) async {
        if (e.operation == 'read' &&
            !e.after &&
            e.name == 'delete-${victim.id}.pending') {
          throw const FileSystemException(
            'SYNTHETIC verification read failure',
          );
        }
      }, () => f.library.remove(victim.id));
      expect(f.library.warning, contains('cleanup is pending'));
      expect(await MapLibrary.digest(f.pending(victim.id)), victim.hash);
      expect((await f.indexedIds()).contains(victim.id), isFalse);
      await expectRemoved(f.root);
    },
  );

  test(
    'interruption during recovery verification cannot resurrect staged data',
    () async {
      await failIndexWrite();
      await pause(
        () async {
          await f.restart();
        },
        (e) =>
            e.operation == 'read' &&
            !e.after &&
            e.name == 'delete-${victim.id}.pending',
        (copy) async {
          await expectRemoved(copy);
        },
      );
      await expectRemoved(f.root);
    },
  );

  test(
    'one failed pending cleanup does not block another explicit deletion',
    () async {
      await failIndexWrite();
      final second = await f.import('second requested deletion');
      await observeStorage<void>((e) async {
        if (e.operation == 'delete' && !e.after) {
          throw const FileSystemException('SYNTHETIC pending unlink');
        }
      }, () => f.library.remove(second.id));
      final next = await observeStorage<MapLibrary>((e) async {
        if (e.operation == 'delete' &&
            !e.after &&
            e.name == 'delete-${victim.id}.pending') {
          throw const FileSystemException('SYNTHETIC first stage still locked');
        }
      }, () => f.restart());
      expect(
        next.maps.any((m) => m.id == victim.id || m.id == second.id),
        isFalse,
      );
      expect(await f.pending(victim.id).exists(), isTrue);
      expect(await f.pending(second.id).exists(), isFalse);
      expect(await f.package(second.id).exists(), isFalse);
      await expectPreserved(next);
      await expectRemoved(f.root);
    },
  );

  for (final directory in [false, true]) {
    test(
      'existing stage ${directory ? 'directory' : 'file'} is never overwritten',
      () async {
        final stage = f.pending(victim.id);
        if (directory) {
          await Directory(stage.path).create();
          await File('${stage.path}/keep.txt')
              .writeAsString('SYNTHETIC collision');
        } else {
          await stage.writeAsString('SYNTHETIC unrecognized collision');
        }
        final bytes = await f.index.readAsBytes();
        await expectLater(
          f.library.remove(victim.id),
          throwsA(failure(MapFailureCode.io)),
        );
        expect(await f.index.readAsBytes(), bytes);
        expect(await MapLibrary.digest(f.package(victim.id)), victim.hash);
        for (var i = 0; i < 2; i++) {
          final restarted = await f.restart();
          expect(restarted.maps.any((m) => m.id == victim.id), isTrue);
          expect(
            await (directory ? File('${stage.path}/keep.txt') : stage)
                .readAsString(),
            directory
                ? 'SYNTHETIC collision'
                : 'SYNTHETIC unrecognized collision',
          );
          await expectPreserved(restarted);
        }
      },
    );
  }

  test(
    'unrecognized namespaces and mismatched/empty stages retain all bytes',
    () async {
      final files = <File>[];
      for (final name in [
        'delete-${victim.id}.pending.extra',
        'delete-thika.pending',
        'delete-${'E' * 64}.pending',
        '${victim.id}.pending',
        'delete-${'e' * 64}.pending',
      ]) {
        final file = await f.sources.first.copy('${f.root.path}/$name');
        files.add(file);
      }
      final empty = await File('${f.root.path}/delete-${'d' * 64}.pending')
          .writeAsString('');
      final hashes = {
        for (final file in [...files, empty])
          file.path: await MapLibrary.digest(file),
      };
      for (var i = 0; i < 2; i++) {
        final next = await f.restart();
        expect(next.maps.any((m) => m.id == victim.id), isTrue);
        for (final entry in hashes.entries) {
          expect(await MapLibrary.digest(File(entry.key)), entry.value);
        }
        await expectPreserved(next);
      }
    },
  );

  test(
    'nonregular canonical path is refused, never recursively removed',
    () async {
      final retained = await f
          .package(victim.id)
          .rename('${f.work.path}/retained-copy.mbtiles');
      await Directory(f.package(victim.id).path).create();
      final child = await File('${f.package(victim.id).path}/keep.txt')
          .writeAsString('SYNTHETIC child');
      final bytes = await f.index.readAsBytes();
      await expectLater(
        f.library.remove(victim.id),
        throwsA(failure(MapFailureCode.io)),
      );
      expect(await f.index.readAsBytes(), bytes);
      expect(await child.readAsString(), 'SYNTHETIC child');
      expect(await MapLibrary.digest(retained), victim.hash);
      await expectPreserved(f.library);
    },
  );

  test('bundle deletion and traversal are refused; bundle-identity stage is protected', () async {
    for (final id in ['thika', '../source-0']) {
      await expectLater(
        f.library.remove(id),
        throwsA(failure(MapFailureCode.protectedMap)),
      );
    }
    await f.sources.first.copy(f.pending(victim.id).path);
    final specialBundle = MapRecord(
      id: victim.id,
      info: victim.info,
      bytes: victim.bytes,
      hash: victim.hash,
      bundled: true,
    );
    final next = MapLibrary(f.root);
    await next.initialize(bundles: [deletionBundle, specialBundle]);
    expect(await MapLibrary.digest(f.pending(victim.id)), victim.hash);
    expect(await MapLibrary.digest(f.package(victim.id)), victim.hash);
    expect(next.maps.singleWhere((m) => m.id == victim.id).bundled, isTrue);
    await expectPreserved(next);
  });

  test(
    'already missing canonical package can be removed from metadata safely',
    () async {
      await f.package(victim.id).delete(); // Only the synthetic fixture.
      await f.library.remove(victim.id);
      await expectRemoved(f.root);
    },
  );

  test(
    'explicit identical re-import survives cleanup of an older staged copy',
    () async {
      await observeStorage<void>((e) async {
        if (e.operation == 'delete' && !e.after) {
          throw const FileSystemException('SYNTHETIC delayed cleanup');
        }
      }, () => f.library.remove(victim.id));
      final source = f.sources.first;
      final reimported = await f.library.importMap(
        ImportSource(size: await source.length(), open: source.openRead),
        cancel: ImportCancellation(),
      );
      expect(reimported.id, victim.id);
      expect(await f.pending(victim.id).exists(), isTrue);
      for (var i = 0; i < 2; i++) {
        final next = await f.restart();
        expect(next.maps.any((m) => m.id == victim.id), isTrue);
        expect(await MapLibrary.digest(f.package(victim.id)), victim.hash);
        expect(await f.pending(victim.id).exists(), isFalse);
        await expectPreserved(next);
      }
    },
  );

  for (final pending in [false, true]) {
    test(
      'real interrupted import promotion still recovers, pending deletion=$pending',
      () async {
        if (pending) await failIndexWrite();
        final document = await f.document('interrupted import');
        final id = await MapLibrary.digest(f.sources.last);
        await pause(
          () async {
            await f.library.importMap(document, cancel: ImportCancellation());
          },
          (e) => e.operation == 'rename' && e.after && e.name.endsWith('.part'),
          (copy) async {
            for (var i = 0; i < 2; i++) {
              final next = await f.restart(copy);
              expect(next.maps.any((m) => m.id == id), isTrue);
              expect(next.maps.any((m) => m.id == victim.id), !pending);
              expect(
                await MapLibrary.digest(File('${copy.path}/$id.mbtiles')),
                id,
              );
              await expectPreserved(next);
            }
          },
        );
      },
    );
  }

  for (final contents in [
    'broken JSON',
    '{"version":1,"maps":"not-a-list","selected":"thika"}',
  ]) {
    test(
      'pending deletion plus damaged index recovers non-destructively: $contents',
      () async {
        await failIndexWrite();
        await f.index.writeAsString(contents);
        final bytes = await f.index.readAsBytes();
        final next = await f.restart();
        expect(next.selectedId, 'thika');
        expect(next.maps.any((m) => m.id == victim.id), isFalse);
        final quarantine = await f.root
            .list()
            .where(
              (e) => e.uri.pathSegments.last.startsWith('library.corrupt-'),
            )
            .toList();
        expect(quarantine, hasLength(1));
        expect(await File(quarantine.single.path).readAsBytes(), bytes);
        await expectPreserved(next);
        await expectRemoved(f.root, selected: 'thika');
      },
    );
  }

  test('stale selected deleted identity falls back; stage cleanup does not move another valid selection', () async {
    await failIndexWrite();
    final state =
        jsonDecode(await f.index.readAsString()) as Map<String, dynamic>;
    state['selected'] = victim.id;
    await f.index.writeAsString(jsonEncode(state));
    await expectRemoved(f.root, selected: 'thika');
  });

  test('map deletion and recovery preserve real synthetic waypoint SQLite and JSON bytes', () async {
    final database = File('${f.work.path}/waypoints/waypoints.sqlite');
    final repository = await WaypointRepository.open(database.path);
    late String savedId;
    try {
      final point = await repository.create(
        WaypointInput(
          name: 'SYNTHETIC storage-boundary waypoint',
          latitude: 0,
          longitude: 0,
        ),
      );
      savedId = point.id;
      final backup = await repository.exportBackup(DateTime.utc(2026, 11, 16));
      await File('${f.root.path}/synthetic-waypoints.json')
          .writeAsBytes(backup);
      await File('${f.work.path}/synthetic-export.json').writeAsBytes(backup);
    } finally {
      await repository.close();
    }
    final paths = [
      database,
      File('${f.root.path}/synthetic-waypoints.json'),
      File('${f.work.path}/synthetic-export.json'),
    ];
    final hashes = {
      for (final file in paths) file.path: await MapLibrary.digest(file),
    };
    await failIndexWrite();
    await expectRemoved(f.root);
    for (final entry in hashes.entries) {
      expect(await MapLibrary.digest(File(entry.key)), entry.value);
    }
    final reopened = await WaypointRepository.open(database.path);
    try {
      expect((await reopened.list()).single.id, savedId);
    } finally {
      await reopened.close();
    }
  });
}
