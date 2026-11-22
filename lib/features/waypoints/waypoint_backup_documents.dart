import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'waypoint.dart';
import 'waypoint_backup.dart';
import 'waypoint_controller.dart';

Future<WaypointBackup> _decodeBackup(Uint8List bytes) =>
    Isolate.run(() => WaypointBackup.decode(bytes));

class WaypointBackupSource {
  const WaypointBackupSource({required this.open, this.size});
  final int? size;
  final Stream<List<int>> Function() open;
}

/// save completes only after the provider's write/flush/close acknowledgement.
/// false/null means cancellation. Never exposes a destination path to the UI.
abstract interface class WaypointBackupDocuments {
  Future<bool> save(String suggestedName, Uint8List bytes);
  Future<WaypointBackupSource?> pick();
  Future<void> cleanup();
}

class AndroidWaypointBackupDocuments implements WaypointBackupDocuments {
  @override
  Future<bool> save(String suggestedName, Uint8List bytes) async {
    if (bytes.length > WaypointBackup.maxBytes) {
      throw const WaypointException('Backup exceeds the 16 MiB limit.');
    }
    final result = await FilePicker.saveFile(
      fileName: suggestedName,
      bytes: bytes,
      mimeType: 'application/json',
    );
    // Native 2.1.6 currently returns Uri.path, not a recoverable SAF URI.
    // Treat it ONLY as completion acknowledgement; never File(result.path).
    return result != null && result.toString().isNotEmpty;
  }

  @override
  Future<WaypointBackupSource?> pick() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (file == null) return null;
    // Android's plugin copies content through ContentResolver into private
    // cache in 64 KiB chunks. Its XFile stream requires that cache, not content:.
    if (file.uri.scheme != 'file' || file.path == null) {
      throw const WaypointException(
        'The document provider did not supply a readable cache copy. Choose the backup again.',
      );
    }
    return WaypointBackupSource(
      size: await file.length(),
      open: file.readAsByteStream,
    );
  }

  @override
  Future<void> cleanup() async {
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {
      // Best effort plugin-cache cleanup only; never delete the source document.
    }
  }
}

class WaypointBackupExport {
  const WaypointBackupExport(this.count, this.bytes);
  final int count, bytes;
}

/// No logging, file paths, location provider, map storage or database copying.
class WaypointBackupTransfer {
  const WaypointBackupTransfer(
    this.controller,
    this.documents, {
    this.idleTimeout = const Duration(seconds: 15),
    this.readBudget = const Duration(seconds: 60),
  });
  final WaypointController controller;
  final WaypointBackupDocuments documents;
  final Duration idleTimeout, readBudget;

  Future<WaypointBackupExport?> export({DateTime? now}) async {
    final time = (now ?? DateTime.now()).toUtc();
    final bytes = await controller.exportBackup(time);
    final backup = await _decodeBackup(bytes); // validate before any save
    final stamp = backup.exportedAt.toIso8601String().replaceAll(
      RegExp('[-:.]'),
      '',
    );
    bool saved;
    try {
      saved = await documents.save(
        'offline-navigator-waypoints-$stamp.json',
        bytes,
      );
    } catch (_) {
      throw const WaypointException(
        'Could not finish saving the backup. Check destination access and free space. A partial document may remain; saved waypoints are unchanged.',
      );
    }
    return saved
        ? WaypointBackupExport(backup.waypoints.length, bytes.length)
        : null;
  }

  Future<WaypointRestorePlan?> preview() async {
    try {
      final source = await documents.pick();
      if (source == null) return null;
      if (source.size != null &&
          (source.size! < 0 || source.size! > WaypointBackup.maxBytes)) {
        throw const WaypointException(
          'Backup exceeds the 16 MiB limit. No saved data was changed.',
        );
      }
      final bytes = BytesBuilder();
      final watch = Stopwatch()..start();
      await for (final chunk in source.open().timeout(idleTimeout)) {
        if (watch.elapsed > readBudget) {
          throw const WaypointException(
            'Backup reading timed out. No saved data was changed.',
          );
        }
        if (bytes.length + chunk.length > WaypointBackup.maxBytes) {
          throw const WaypointException(
            'Backup exceeds the 16 MiB limit. No saved data was changed.',
          );
        }
        bytes.add(chunk);
      }
      final backup = await _decodeBackup(bytes.takeBytes());
      return await controller.previewRestore(backup);
    } on WaypointException {
      rethrow;
    } catch (_) {
      throw const WaypointException(
        'Could not read the backup. Check document access and try again. No saved data was changed.',
      );
    } finally {
      try {
        await documents.cleanup();
      } catch (_) {
        /* optional cache cleanup */
      }
    }
  }
}
