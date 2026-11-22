import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:mbtiles/mbtiles.dart';

import 'map_record.dart';
import 'mbtiles_validator.dart';

/// Closes external MbTiles exactly once; TileLayer calls dispose on unmount.
class LibraryTileProvider extends MbTilesTileProvider {
  LibraryTileProvider(String path)
    : super(mbtiles: MbTiles(path: path, gzip: false));
  bool _closed = false;
  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    mbtiles.close();
    super.dispose();
  }
}

class ImportSource {
  const ImportSource({required this.open, this.size});
  final Stream<List<int>> Function() open;
  final int? size;
}

class MapLibrary {
  MapLibrary(
    this.root, {
    MbtilesValidator? validator,
    this.freeBytes,
    this._writeChunk,
  }) : validator = validator ?? MbtilesValidator();
  final Directory root;
  final MbtilesValidator validator;
  final Future<int?> Function()? freeBytes;
  // Test seam for deterministic ENOSPC/permission errors.
  final Future<void> Function(File, List<int>)? _writeChunk;
  final List<MapRecord> _maps = [];
  List<MapRecord> get maps => List.unmodifiable(_maps);
  String selectedId = 'thika';
  String? warning;
  bool _busy = false;
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static final _deletionStage = RegExp(r'^delete-([a-f0-9]{64})\.pending$');
  File _file(String id) => File('${root.path}/$id.mbtiles');
  File _deletionFile(String id) => File('${root.path}/delete-$id.pending');
  File get _index => File('${root.path}/library.json');
  MapRecord get selected =>
      _maps.firstWhere((m) => m.id == selectedId, orElse: () => _maps.first);

  Future<void> initialize({required List<MapRecord> bundles}) async {
    await root.create(recursive: true);
    _maps.addAll(bundles);
    Map<String, dynamic>? state;
    try {
      if (await _index.exists()) {
        if (await _index.length() > 1024 * 1024) throw const FormatException();
        final decoded =
            jsonDecode(await _index.readAsString()) as Map<String, dynamic>;
        if (decoded['version'] != 1 ||
            decoded['maps'] is! List ||
            (decoded['maps'] as List).length > 100) {
          throw const FormatException();
        }
        // Never consume rejected index content after quarantine.
        state = decoded;
      }
    } catch (_) {
      warning = 'Library metadata was damaged. Recovering app-owned packages; bundled maps are preserved.';
      if (await _index.exists()) {
        await _index.rename(
          '${root.path}/library.corrupt-${DateTime.now().microsecondsSinceEpoch}.json',
        );
      }
    }
    for (final item in (state?['maps'] as List? ?? [])) {
      try {
        final record = MapRecord.fromJson(item as Map<String, dynamic>);
        if (jsonEncode(item).length > 65536 ||
            !_hash.hasMatch(record.id) ||
            record.id != record.hash ||
            record.bytes <= 0 ||
            record.bytes > maxMapBytes) {
          throw const FormatException();
        }
        if (await FileSystemEntity.type(
              _file(record.id).path,
              followLinks: false,
            ) !=
            FileSystemEntityType.file) {
          warning = 'An imported map is missing. It was removed from the index; bundled maps remain available.';
          continue;
        }
        if (!_maps.any((m) => m.id == record.id)) _maps.add(record);
      } catch (_) {
        warning = 'Some library entries were invalid and were skipped.';
      }
    }
    // Only inspect files in our dedicated directory. Recover crash-orphaned imports.
    final pendingDeletions = <String>[];
    await for (final entity in root.list(followLinks: false)) {
      final name = entity.uri.pathSegments.last;
      if (entity is File &&
          RegExp(r'^import-[a-f0-9]+\.part$').hasMatch(name)) {
        await entity.delete();
      } else if (entity is File && _deletionStage.hasMatch(name)) {
        pendingDeletions.add(_deletionStage.firstMatch(name)!.group(1)!);
      } else if (entity is File && name.endsWith('.mbtiles')) {
        final id = name.substring(0, name.length - 8);
        if (!_hash.hasMatch(id) ||
            _maps.any((m) => m.id == id) ||
            _maps.length >= 100) {
          continue;
        }
        try {
          if (await entity.length() > maxMapBytes ||
              await digest(entity) != id) {
            continue;
          }
          final info = await validator.validate(entity.path);
          _maps.add(
            MapRecord(
              id: id,
              info: info,
              bytes: await entity.length(),
              hash: id,
            ),
          );
          warning ??=
              'Recovered an imported map after an interrupted library update.';
        } catch (_) {
          warning ??= 'An invalid orphan package was retained but not listed.';
        }
      }
    }
    final saved = state?['selected'];
    selectedId = _maps.any((m) => m.id == saved) ? saved as String : 'thika';
    await _save();
    // Persist reconciliation before unlinking any deletion-stage bytes.
    for (final id in pendingDeletions) {
      await _finishDeletion(id);
    }
  }

  Future<void> provision(String id, String asset, String expectedHash) async {
    final file = _file(id);
    if (await file.exists() && await digest(file) == expectedHash) return;
    final data = await rootBundle.load(asset);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    if (sha256.convert(bytes).toString() != expectedHash) {
      throw const MapFailure(MapFailureCode.io, 'Bundled map checksum failed.');
    }
    final stage = File('${file.path}.staged');
    await stage.writeAsBytes(bytes, flush: true);
    await stage.rename(file.path);
  }

  static Future<String> digest(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  Future<void> _save() async {
    final stage = File('${root.path}/library.json.staged');
    final encoded = jsonEncode({
      'version': 1,
      'selected': selectedId,
      'maps': _maps.where((m) => !m.bundled).map((m) => m.toJson()).toList(),
    });
    if (utf8.encode(encoded).length > 1024 * 1024) {
      throw const MapFailure(
        MapFailureCode.size,
        'Library metadata would exceed the 1 MiB limit.',
      );
    }
    await stage.writeAsString(encoded, flush: true);
    await stage.rename(
      _index.path,
    ); // atomic replacement on Android, same directory
  }

  Future<MapRecord> importMap(
    ImportSource source, {
    required ImportCancellation cancel,
    void Function(int, int?)? progress,
  }) async {
    if (_busy) {
      throw const MapFailure(
        MapFailureCode.busy,
        'Another library operation is still running.',
      );
    }
    if (_maps.length >= 100) {
      throw const MapFailure(
        MapFailureCode.size,
        'Map library limit reached (100 maps).',
      );
    }
    _busy = true;
    final stage = File(
      '${root.path}/import-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}.part',
    );
    File? promoted;
    RandomAccessFile? output;
    try {
      cancel.check();
      if (source.size != null &&
          (source.size! <= 0 || source.size! > maxMapBytes)) {
        throw const MapFailure(
          MapFailureCode.size,
          'Only non-empty packages up to 1 GiB can be imported.',
        );
      }
      final available = await freeBytes?.call();
      if (available != null &&
          source.size != null &&
          available < source.size! + 16 * 1024 * 1024) {
        throw const MapFailure(
          MapFailureCode.space,
          'Not enough free application storage for this map plus a 16 MiB reserve.',
        );
      }
      output = await stage.open(mode: FileMode.writeOnly);
      int copied = 0;
      await for (final chunk in source.open().timeout(
        const Duration(seconds: 30),
      )) {
        cancel.check();
        copied += chunk.length;
        if (copied > maxMapBytes) {
          throw const MapFailure(
            MapFailureCode.size,
            'Map exceeds the 1 GiB import limit.',
          );
        }
        // Never buffer the complete document; bound individual writes.
        for (int start = 0; start < chunk.length; start += 65536) {
          cancel.check();
          final end = start + 65536 < chunk.length
              ? start + 65536
              : chunk.length;
          final part = chunk.sublist(start, end);
          if (_writeChunk != null) await _writeChunk(stage, part);
          await output.writeFrom(part);
        }
        progress?.call(copied, source.size);
      }
      await output.flush();
      await output.close();
      output = null;
      cancel.check();
      if (copied == 0 || (source.size != null && copied != source.size)) {
        throw const MapFailure(
          MapFailureCode.io,
          'The selected document ended early or changed during import.',
        );
      }
      final hash = await digest(stage);
      final duplicate = _maps.where((m) => m.hash == hash);
      if (duplicate.isNotEmpty) {
        throw MapFailure(
          MapFailureCode.duplicate,
          'This exact package is already in your library: ${duplicate.first.title}',
        );
      }
      progress?.call(copied, copied);
      final info = await validator.validate(stage.path);
      cancel.check();
      final target = _file(hash);
      // A recovered orphan with the same hash can be adopted; never overwrite it.
      if (await target.exists()) {
        throw const MapFailure(
          MapFailureCode.duplicate,
          'An identical package already exists. Reopen the library to recover it.',
        );
      }
      promoted = await stage.rename(target.path);
      final record = MapRecord(id: hash, hash: hash, info: info, bytes: copied);
      _maps.add(record);
      try {
        await _save();
      } catch (_) {
        _maps.remove(record);
        rethrow;
      }
      promoted = null;
      return record;
    } on MapFailure {
      rethrow;
    } on FileSystemException catch (error) {
      if ([28, 112].contains(error.osError?.errorCode)) {
        throw const MapFailure(
          MapFailureCode.space,
          'Storage is full. No existing maps were changed.',
        );
      }
      throw const MapFailure(
        MapFailureCode.io,
        'Cannot read/write the map. Check document access and application storage.',
      );
    } catch (_) {
      throw const MapFailure(
        MapFailureCode.io,
        'Import interrupted or document unavailable. Please select it again.',
      );
    } finally {
      try {
        await output?.close();
      } catch (_) {
        /* preserve original failure */
      }
      for (final file in [stage, ?promoted]) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {
          warning = 'An incomplete import could not be removed yet. Cleanup will be retried next launch.';
        }
      }
      _busy = false;
    }
  }

  Future<(MapRecord, MbTilesTileProvider)> open(MapRecord record) async {
    if (!_maps.any((m) => m.id == record.id && m.hash == record.hash)) {
      throw const MapFailure(MapFailureCode.io, 'Unknown map identity.');
    }
    final file = _file(record.id);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() > maxMapBytes ||
        await digest(file) != record.hash) {
      throw const MapFailure(
        MapFailureCode.io,
        'Map is missing or changed. Choose another map or re-import it.',
      );
    }
    final info = await validator.validate(file.path);
    final current = MapRecord(
      id: record.id,
      hash: record.hash,
      bytes: await file.length(),
      bundled: record.bundled,
      info: info,
    );
    _maps[_maps.indexWhere((m) => m.id == record.id)] = current;
    return (current, LibraryTileProvider(file.path));
  }

  Future<void> select(String id) async {
    if (!_maps.any((m) => m.id == id)) {
      throw const MapFailure(
        MapFailureCode.io,
        'Map is no longer in the library.',
      );
    }
    final previous = selectedId;
    selectedId = id;
    try {
      await _save();
    } catch (_) {
      selectedId = previous;
      rethrow;
    }
  }

  Future<void> remove(String id) async {
    if (_busy) {
      throw const MapFailure(
        MapFailureCode.busy,
        'Wait for the current library operation.',
      );
    }
    final record = _maps.where((m) => m.id == id).firstOrNull;
    if (record == null || record.bundled || !_hash.hasMatch(id)) {
      throw const MapFailure(
        MapFailureCode.protectedMap,
        'Bundled maps cannot be deleted.',
      );
    }
    if (id == selectedId) {
      throw const MapFailure(
        MapFailureCode.busy,
        'Switch to a bundled map before deleting the active map.',
      );
    }
    _busy = true;
    try {
      final file = _file(id);
      final stage = _deletionFile(id);
      if (await FileSystemEntity.type(stage.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const MapFailure(
          MapFailureCode.io,
          'Deletion staging already exists. Restart to retry cleanup; no files were overwritten.',
        );
      }
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        try {
          // Atomic rename records intent BEFORE index omission. Never restore
          // the canonical name afterward: it could be adopted as an import.
          await file.rename(stage.path);
        } on FileSystemException {
          throw const MapFailure(
            MapFailureCode.io,
            'Could not stage map deletion. Restart to check the library; original documents are unchanged.',
          );
        }
      } else if (type != FileSystemEntityType.notFound) {
        throw const MapFailure(
          MapFailureCode.io,
          'Refusing to delete a non-regular map file.',
        );
      }
      _maps.remove(record);
      try {
        await _save();
      } catch (_) {
        warning = 'Map deletion is pending. Restart to finish the library update; staged data was retained.';
        throw const MapFailure(
          MapFailureCode.io,
          'Map deletion started, but library metadata could not be saved. Restart to finish safely; original documents are unchanged.',
        );
      }
      await _finishDeletion(id);
    } finally {
      _busy = false;
    }
  }

  Future<void> _finishDeletion(String id) async {
    final file = _deletionFile(id);
    try {
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;
      final length = type == FileSystemEntityType.file
          ? await file.length()
          : 0;
      if (_maps.any((m) => m.id == id && m.bundled) ||
          type != FileSystemEntityType.file ||
          length == 0 ||
          length > maxMapBytes ||
          await digest(file) != id) {
        warning = 'Unrecognized deletion staging data was retained without removing it.';
        return;
      }
      // Never delete a canonical package based on a stage's identity: it may
      // be a new, explicitly re-imported copy of the same content.
      await file.delete();
    } catch (_) {
      warning = 'Deletion storage cleanup is pending; staged data was retained. Cleanup will be retried at startup.';
    }
  }
}
