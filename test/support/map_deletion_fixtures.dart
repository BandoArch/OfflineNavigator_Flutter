// Synthetic-only storage fixtures and primitive I/O gates, never app-private data.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:offline_navigator/features/map_storage/demo_package.dart';
import 'package:offline_navigator/features/map_storage/map_library.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:sqlite3/sqlite3.dart';

const deletionBundle = MapRecord(
  id: 'thika',
  hash: DemoPackage.checksum,
  bytes: 512000,
  bundled: true,
  info: MapInfo(
    name: 'SYNTHETIC deletion-test bundle, not geographic evidence',
    format: 'png',
    west: -22.5,
    south: -21.94304553,
    east: 22.5,
    north: 21.94304553,
    minZoom: 4,
    maxZoom: 6,
  ),
);

class DeletionFixture {
  DeletionFixture._(this.work, this.root, this.library);
  final Directory work, root;
  final MapLibrary library;
  final List<File> sources = [];
  int _snapshots = 0;

  static Future<DeletionFixture> create() async {
    final parent = await Directory('build/a008/deletion-recovery/cases')
        .create(recursive: true);
    final work = await parent.createTemp('synthetic-');
    final root = await Directory('${work.path}/library').create();
    await File('assets/maps/synthetic_test.mbtiles')
        .copy('${root.path}/thika.mbtiles');
    final library = MapLibrary(root);
    await library.initialize(bundles: [deletionBundle]);
    return DeletionFixture._(work, root, library);
  }

  File package(String id) => File('${root.path}/$id.mbtiles');
  File pending(String id) => File('${root.path}/delete-$id.pending');
  File get index => File('${root.path}/library.json');

  Future<MapRecord> import(String label) async =>
      library.importMap(await document(label), cancel: ImportCancellation());

  Future<ImportSource> document(String label) async {
    final source = await File('assets/maps/synthetic_test.mbtiles')
        .copy('${work.path}/source-${sources.length}.mbtiles');
    sources.add(source);
    final db = sqlite3.open(source.path);
    try {
      db.execute("UPDATE metadata SET value=? WHERE name='name'", [
        'SYNTHETIC deletion fixture $label',
      ]);
    } finally {
      db.close();
    }
    return ImportSource(size: await source.length(), open: source.openRead);
  }

  Future<MapLibrary> restart([Directory? directory]) async {
    final next = MapLibrary(directory ?? root);
    await next.initialize(bundles: [deletionBundle]);
    return next;
  }

  // Copy persisted bytes while one real I/O operation is gated. Restart uses
  // the copy, never a concurrently running writer's directory. Not a process kill
  // or a power-loss/storage-cache simulation; each copy is a bounded fixture.
  Future<Directory> snapshot() async {
    final copy = await Directory('${work.path}/restart-${_snapshots++}')
        .create();
    final prefix = root.absolute.uri.path;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      final relative = entity.absolute.uri.path.substring(prefix.length);
      final path = '${copy.path}/$relative';
      if (entity is Directory) {
        await Directory(path).create(recursive: true);
      } else if (entity is File) {
        await File(path).parent.create(recursive: true);
        await entity.copy(path);
      } else {
        throw StateError('Snapshot fixtures must not contain links.');
      }
    }
    return copy;
  }

  Future<Set<String>> indexedIds() async {
    final state =
        jsonDecode(await index.readAsString()) as Map<String, dynamic>;
    return (state['maps'] as List)
        .map((entry) => (entry as Map<String, dynamic>)['id'] as String)
        .toSet();
  }

  Future<void> dispose() async => work.delete(recursive: true);
}

class StorageEvent {
  const StorageEvent(this.operation, this.path, this.after, [this.target]);
  final String operation, path;
  final String? target;
  final bool after;
  String get name => path.replaceAll('\\', '/').split('/').last;
}

typedef StorageObserver = Future<void> Function(StorageEvent event);

Future<T> observeStorage<T>(
  StorageObserver observer,
  Future<T> Function() body,
) => IOOverrides.runZoned(
  body,
  createFile: (path) => _ObservedFile(
    // Native files are constructed outside the observer's zone to avoid
    // recursion. All real operations still execute against isolated disk files.
    Zone.root.run(() => File(path)),
    observer,
  ),
);

class StorageGate {
  StorageGate(this.matches);
  final bool Function(StorageEvent) matches;
  final arrived = Completer<void>();
  final _release = Completer<void>();
  Future<void> observe(StorageEvent event) async {
    if (!arrived.isCompleted && matches(event)) {
      arrived.complete();
      await _release.future;
    }
  }

  void release() => _release.complete();
}

class _ObservedFile implements File {
  _ObservedFile(this.file, this.observer);
  final File file;
  final StorageObserver observer;
  Future<void> event(String operation, bool after, [String? target]) =>
      observer(StorageEvent(operation, path, after, target));
  @override
  String get path => file.path;
  @override
  Uri get uri => file.uri;
  @override
  Directory get parent => file.parent;
  @override
  Future<bool> exists() => file.exists();
  @override
  Future<int> length() => file.length();
  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      file.readAsString(encoding: encoding);
  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    await event('read', false);
    yield* file.openRead(start, end);
    await event('read', true);
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) =>
      file.open(mode: mode);
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    await event('write', false);
    final result = await file.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
    await event('write', true);
    return result;
  }

  @override
  Future<File> rename(String newPath) async {
    await event('rename', false, newPath);
    final result = await file.rename(newPath);
    await event('rename', true, newPath);
    return result;
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    await event('delete', false);
    final result = await file.delete(recursive: recursive);
    await event('delete', true);
    return result;
  }

  // Unused File APIs deliberately fail rather than silently faking I/O.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
