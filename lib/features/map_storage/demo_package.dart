import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:path_provider/path_provider.dart';

/// Provisions the bundled synthetic fixture in private application storage.
class DemoPackage {
  static const asset = 'assets/maps/synthetic_test.mbtiles';
  static const checksum =
      '7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761';

  static Future<MbTilesTileProvider> open() async {
    final directory = await getApplicationSupportDirectory();
    final file = File('${directory.path}/synthetic_test.mbtiles');
    if (!await file.exists() ||
        sha256.convert(await file.readAsBytes()).toString() != checksum) {
      final bytes = (await rootBundle.load(asset)).buffer.asUint8List();
      if (sha256.convert(bytes).toString() != checksum) {
        throw const FormatException('Bundled test MBTiles checksum mismatch');
      }
      final staged = File('${file.path}.staged');
      await staged.writeAsBytes(bytes, flush: true);
      // Only app-owned files are replaced, after the staged copy is complete.
      if (await file.exists()) await file.delete();
      await staged.rename(file.path);
    }
    return MbTilesTileProvider.fromPath(path: file.path);
  }
}
