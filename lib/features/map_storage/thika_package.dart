import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:path_provider/path_provider.dart';

/// Only the validated local Thika extract is provisioned. No online fallback.
class ThikaPackage {
  static const asset = 'assets/maps/thika_demo.mbtiles';
  static const checksum =
      '0f19402dece1b41545e72795aa89ad3c0edd80d085a40d1033f9e038fcc52b2e';

  static Future<MbTilesTileProvider> open() async {
    final directory = await getApplicationSupportDirectory();
    // Content-versioned identity avoids overwriting an open previous package.
    final file = File(
      '${directory.path}/thika-${checksum.substring(0, 12)}.mbtiles',
    );
    if (!await file.exists() ||
        sha256.convert(await file.readAsBytes()).toString() != checksum) {
      final data = await rootBundle.load(asset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (sha256.convert(bytes).toString() != checksum) {
        throw const FormatException('Thika map asset checksum mismatch');
      }
      final staged = File('${file.path}.staged');
      await staged.writeAsBytes(bytes, flush: true);
      if (await file.exists()) await file.delete();
      await staged.rename(file.path);
    }
    // Provider owns its read-only SQLite connection; TileLayer disposes it.
    return MbTilesTileProvider.fromPath(path: file.path);
  }
}
