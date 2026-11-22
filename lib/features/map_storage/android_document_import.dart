import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'map_library.dart';
import 'map_record.dart';

/// file_picker 13 uses pickFile(), not FilePickerResult/withData.
/// Android implementation resolves SAF via ContentResolver and caches with
/// 64 KiB native copies. Never reinterpret content:// as a filesystem path.
class AndroidDocumentImport {
  static Future<int?> freeBytes() async {
    try {
      return await const MethodChannel('offline_navigator/storage')
          .invokeMethod<int>('freeBytes');
    } catch (_) {
      return null;
    }
  }

  static Future<ImportSource?> pick({void Function(String)? status}) async {
    status?.call(
      'Choose one .mbtiles document. Android may cache it before import; use Back in the picker to cancel.',
    );
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['mbtiles'],
      onFileLoading: (_) => status?.call(
        'Android document picker/cache working… Cancellation during native caching is not supported.',
      ),
    );
    if (file == null) return null;
    if (file.path == null || file.uri.scheme != 'file') {
      throw const MapFailure(
        MapFailureCode.io,
        'Document provider did not supply a readable private cache copy. Select the document again.',
      );
    }
    // Provider names are only an advisory extension check, never internal paths.
    if (file.extension?.toLowerCase() != 'mbtiles') {
      throw const MapFailure(
        MapFailureCode.unsupported,
        'Please choose a .mbtiles document. Its contents will also be validated.',
      );
    }
    return ImportSource(size: await file.length(), open: file.readAsByteStream);
  }

  static Future<void> clearPickerCache() async {
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {
      /* retry next time */
    }
  }
}
