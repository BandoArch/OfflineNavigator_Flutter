import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:sqlite3/sqlite3.dart';

import 'map_record.dart';

const maxMapBytes = 1024 * 1024 * 1024;
const maxTileBytes = 2 * 1024 * 1024;

class MbtilesValidator {
  Future<MapInfo> validate(String path) async {
    try {
      final length = await File(path).length();
      if (length == 0 || length > maxMapBytes) {
        throw const MapFailure(
          MapFailureCode.size,
          'Only non-empty packages up to 1 GiB are supported.',
        );
      }
      final result = await _inspectIsolated(path);
      for (final bytes in result.$2) {
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        ui.ImageDescriptor? descriptor;
        ui.Codec? codec;
        try {
          descriptor = await ui.ImageDescriptor.encoded(buffer);
          if (descriptor.width != descriptor.height ||
              ![256, 512].contains(descriptor.width)) {
            throw const MapFailure(
              MapFailureCode.image,
              'Only square 256 or 512 pixel raster tiles are supported.',
            );
          }
          codec = await descriptor.instantiateCodec(
            targetWidth: 256,
            targetHeight: 256,
          );
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec?.dispose();
          descriptor?.dispose();
          buffer.dispose();
        }
      }
      return result.$1;
    } on MapFailure {
      rethrow;
    } on FileSystemException {
      throw const MapFailure(
        MapFailureCode.io,
        'Cannot read this local map file.',
      );
    } on TimeoutException {
      throw const MapFailure(
        MapFailureCode.size,
        'Validation exceeded the 30-second processing budget. Package not imported.',
      );
    } catch (_) {
      throw const MapFailure(
        MapFailureCode.image,
        'A representative map tile could not be decoded.',
      );
    }
  }
}

Future<(MapInfo, List<Uint8List>)> _inspectIsolated(String path) async {
  final output = ReceivePort();
  final exited = ReceivePort();
  final worker = await Isolate.spawn<(String, SendPort)>(_validationWorker, (
    path,
    output.sendPort,
  ), onExit: exited.sendPort);
  try {
    final result = await output.first.timeout(const Duration(seconds: 30));
    if (result is MapFailure) throw result;
    return result as (MapInfo, List<Uint8List>);
  } finally {
    worker.kill(priority: Isolate.immediate);
    // Native finalizers run when this isolated SQLite worker terminates.
    await exited.first;
    output.close();
    exited.close();
  }
}

void _validationWorker((String, SendPort) input) {
  try {
    input.$2.send(_inspect(input.$1));
  } catch (error) {
    input.$2.send(
      error is MapFailure
          ? error
          : const MapFailure(
              MapFailureCode.sqlite,
              'SQLite validation failed.',
            ),
    );
  }
}

(MapInfo, List<Uint8List>) _inspect(String path) {
  Database? db;
  try {
    final file = File(path).openSync();
    late Uint8List header;
    try {
      header = file.readSync(20);
    } finally {
      file.closeSync();
    }
    if (header.length != 20 ||
        ascii.decode(header.sublist(0, 16), allowInvalid: true) !=
            'SQLite format 3\u0000') {
      throw const MapFailure(
        MapFailureCode.sqlite,
        'The document is not a SQLite database.',
      );
    }
    if (header[18] != 1 || header[19] != 1) {
      throw const MapFailure(
        MapFailureCode.unsupported,
        'Export/checkpoint this database as a standalone rollback-journal MBTiles file. WAL-mode packages are not supported.',
      );
    }
    final uri = Uri.file(File(path).absolute.path)
        .replace(queryParameters: {'immutable': '1'});
    db = sqlite3.open(uri.toString(), uri: true, mode: OpenMode.readOnly);
    db.execute(
      'PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA cache_size=-2048; PRAGMA mmap_size=0;',
    );
    final schema = db.select(
      "SELECT type,substr(name,1,128) AS name,substr(sql,1,4096) AS sql,length(sql) AS sl FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' LIMIT 100",
    );
    if (schema.length >= 100 ||
        schema.any(
          (r) =>
              (r['sl'] as int? ?? 0) > 4096 ||
              r['type'] == 'view' ||
              r['type'] == 'trigger' ||
              (r['sql'] as String? ?? '').toUpperCase().contains(
                'VIRTUAL TABLE',
              ),
        )) {
      throw const MapFailure(
        MapFailureCode.schema,
        'This importer supports ordinary MBTiles tables only, not views, triggers or virtual tables.',
      );
    }
    if (![
      'metadata',
      'tiles',
    ].every((n) => schema.any((r) => r['name'] == n && r['type'] == 'table'))) {
      throw const MapFailure(
        MapFailureCode.schema,
        'Required metadata and tiles tables are missing.',
      );
    }
    bool indexed = false;
    for (final index in db.select(
      "SELECT name FROM pragma_index_list('tiles') WHERE \"unique\"=1 AND partial=0",
    )) {
      final names = db
          .select('SELECT name FROM pragma_index_info(?) ORDER BY seqno', [
            index['name'],
          ])
          .map((r) => r['name'])
          .toList();
      if (names.length == 3 &&
          names[0] == 'zoom_level' &&
          names[1] == 'tile_column' &&
          names[2] == 'tile_row') {
        indexed = true;
      }
    }
    if (!indexed) {
      throw const MapFailure(
        MapFailureCode.schema,
        'A unique tile index (zoom_level, tile_column, tile_row) is required for safe map lookup.',
      );
    }
    final lengths = db.select(
      'SELECT typeof(name) AS nt,typeof(value) AS vt,length(CAST(name AS BLOB)) AS nl,length(CAST(value AS BLOB)) AS vl FROM metadata LIMIT 257',
    );
    if (lengths.length > 256 ||
        lengths.any(
          (r) =>
              r['nt'] != 'text' ||
              r['vt'] != 'text' ||
              (r['nl'] as int) > 128 ||
              (r['vl'] as int) > 4096,
        ) ||
        lengths.fold<int>(0, (n, r) => n + (r['vl'] as int)) > 65536) {
      throw const MapFailure(
        MapFailureCode.metadata,
        'Metadata exceeds text/size limits.',
      );
    }
    final metaRows = db.select(
      'SELECT name,value,length(CAST(name AS BLOB)) AS nl,length(CAST(value AS BLOB)) AS vl FROM metadata LIMIT 257',
    );
    final meta = <String, String>{};
    int total = 0;
    for (final row in metaRows) {
      if (row['name'] is! String ||
          row['value'] is! String ||
          (row['nl'] as int) > 128 ||
          (row['vl'] as int) > 4096 ||
          meta.containsKey(row['name'])) {
        throw const MapFailure(
          MapFailureCode.metadata,
          'Metadata has duplicate, oversized or non-text values.',
        );
      }
      total += utf8.encode(row['value'] as String).length;
      meta[row['name'] as String] = row['value'] as String;
    }
    if (metaRows.length > 256 || total > 65536) {
      throw const MapFailure(
        MapFailureCode.metadata,
        'Map metadata exceeds supported limits.',
      );
    }
    final format = meta['format']?.trim().toLowerCase();
    if (format != null && !['png', 'jpg', 'jpeg'].contains(format)) {
      throw const MapFailure(
        MapFailureCode.unsupported,
        'Only PNG/JPEG raster MBTiles are supported. Vector PBF/WebP packages cannot be imported.',
      );
    }
    if (meta['scheme'] != null && meta['scheme']!.toLowerCase() != 'tms') {
      throw const MapFailure(
        MapFailureCode.coordinates,
        'MBTiles must store tile_row in TMS (south-origin) order, not XYZ.',
      );
    }
    final invalid = db.select(
      '''SELECT 1 FROM tiles WHERE
      typeof(zoom_level)!='integer' OR zoom_level<0 OR zoom_level>22 OR
      typeof(tile_column)!='integer' OR typeof(tile_row)!='integer' OR
      tile_column<0 OR tile_row<0 OR tile_column>=(1<<zoom_level) OR tile_row>=(1<<zoom_level) OR
      typeof(tile_data)!='blob' OR length(tile_data)<8 OR length(tile_data)>$maxTileBytes LIMIT 1''',
    );
    if (invalid.isNotEmpty) {
      throw const MapFailure(
        MapFailureCode.coordinates,
        'Invalid tile coordinates, data type or tile size (maximum 2 MiB). Zooms 0–22 only.',
      );
    }
    final stats = db.select(
      'SELECT zoom_level AS z,count(*) AS n,min(tile_column) AS x0,max(tile_column) AS x1,min(tile_row) AS r0,max(tile_row) AS r1 FROM tiles GROUP BY zoom_level ORDER BY zoom_level',
    );
    if (stats.isEmpty) {
      throw const MapFailure(
        MapFailureCode.image,
        'The database contains no usable map tiles.',
      );
    }
    if (stats.fold<int>(0, (n, r) => n + (r['n'] as int)) > 2000000) {
      throw const MapFailure(
        MapFailureCode.size,
        'Package exceeds the two-million tile import limit.',
      );
    }
    if (db.select('PRAGMA quick_check(1)').first.values.first != 'ok') {
      throw const MapFailure(
        MapFailureCode.sqlite,
        'SQLite integrity check failed.',
      );
    }
    final min = stats.first['z'] as int, max = stats.last['z'] as int;
    int zoomValue(String key, int fallback) {
      if (!meta.containsKey(key)) return fallback;
      final value = int.tryParse(meta[key]!);
      if (value == null || value < 0 || value > 22) {
        throw const MapFailure(
          MapFailureCode.metadata,
          'Invalid minimum/maximum zoom metadata.',
        );
      }
      return value;
    }

    final minZoom = zoomValue('minzoom', min),
        maxZoom = zoomValue('maxzoom', max);
    if (minZoom > maxZoom || min < minZoom || max > maxZoom) {
      throw const MapFailure(
        MapFailureCode.metadata,
        'Zoom metadata conflicts with stored tiles.',
      );
    }
    // The viewer is constrained to actual stored zooms, not empty declared levels.
    double latitude(double xyzY, int z) =>
        math.atan(_sinh(math.pi * (1 - 2 * xyzY / (1 << z)))) * 180 / math.pi;
    List<double> extent(Map<String, Object?> row) {
      final z = row['z'] as int, n = 1 << z;
      return [
        (row['x0'] as int) / n * 360 - 180,
        latitude((n - (row['r0'] as int)).toDouble(), z),
        ((row['x1'] as int) + 1) / n * 360 - 180,
        latitude((n - 1 - (row['r1'] as int)).toDouble(), z),
      ];
    }

    final derived = extent(stats.last);
    final bounds = meta['bounds']
        ?.split(',')
        .map((s) => double.tryParse(s.trim()))
        .toList();
    if (bounds != null &&
        (bounds.length != 4 || bounds.any((v) => v == null || !v.isFinite))) {
      throw const MapFailure(
        MapFailureCode.metadata,
        'Bounds must be four finite WGS84 numbers.',
      );
    }
    final b = bounds?.cast<double>() ?? derived;
    if (b[0] < -180 ||
        b[2] > 180 ||
        b[0] >= b[2] ||
        b[1] < -85.05112878 ||
        b[3] > 85.05112878 ||
        b[1] >= b[3]) {
      throw const MapFailure(
        MapFailureCode.metadata,
        'Invalid bounds; antimeridian-crossing or polar coverage is not supported.',
      );
    }
    for (final row in stats) {
      final e = extent(row);
      if (e[0] >= b[2] || e[2] <= b[0] || e[1] >= b[3] || e[3] <= b[1]) {
        throw const MapFailure(
          MapFailureCode.coordinates,
          'Bounds do not intersect TMS tile coverage. Check XYZ/TMS row orientation.',
        );
      }
    }
    final samples = <Uint8List>[];
    String? detected;
    for (final row in stats.where(
      (r) => r['z'] == min || r['z'] == max || r['z'] == (min + max) ~/ 2,
    )) {
      // Two opposite indexed corners at low/middle/high zooms: at most six images.
      for (final order in ['ASC', 'DESC']) {
        final data =
            db.select(
                  'SELECT tile_data FROM tiles WHERE zoom_level=? ORDER BY tile_column $order,tile_row $order LIMIT 1',
                  [row['z']],
                ).first['tile_data']
                as Uint8List;
        final type = _format(data);
        if (type == null ||
            (format != null && type != (format == 'jpeg' ? 'jpg' : format)) ||
            (detected != null && detected != type)) {
          throw const MapFailure(
            MapFailureCode.image,
            'Tile encoding does not match supported PNG/JPEG metadata.',
          );
        }
        detected = type;
        samples.add(data);
      }
    }
    // Stream bounded image headers from every tile. Reject pixel bombs before
    // any image reaches Flutter's decoder; never materialize the full table.
    final headers = db.prepare(
      'SELECT substr(tile_data,1,65536) AS header FROM tiles',
    );
    try {
      final cursor = headers.selectCursor();
      while (cursor.moveNext()) {
        final bytes = cursor.current['header'] as Uint8List;
        final size = _dimensions(bytes);
        if (_format(bytes) != detected ||
            size == null ||
            size.$1 != size.$2 ||
            ![256, 512].contains(size.$1)) {
          throw const MapFailure(
            MapFailureCode.image,
            'A tile has an invalid PNG/JPEG header or unsupported dimensions. Only square 256/512 pixel tiles are accepted.',
          );
        }
      }
    } finally {
      headers.close();
    }
    double? lon, lat, initialZoom;
    if (meta['center'] != null) {
      final center = meta['center']!
          .split(',')
          .map((s) => double.tryParse(s.trim()))
          .toList();
      if (center.length != 3 || center.any((v) => v == null || !v.isFinite)) {
        throw const MapFailure(
          MapFailureCode.metadata,
          'Invalid center metadata.',
        );
      }
      lon = center[0]!;
      lat = center[1]!;
      initialZoom = center[2]!;
      if (lon < b[0] ||
          lon > b[2] ||
          lat < b[1] ||
          lat > b[3] ||
          initialZoom < min ||
          initialZoom > max) {
        throw const MapFailure(
          MapFailureCode.metadata,
          'Map center or default zoom lies outside stored coverage.',
        );
      }
    }
    return (
      MapInfo(
        name: meta['name'],
        format: detected!,
        west: b[0],
        south: b[1],
        east: b[2],
        north: b[3],
        minZoom: min,
        maxZoom: max,
        attribution: meta['attribution'],
        derivedBounds: bounds == null,
        longitude: lon,
        latitude: lat,
        // Never choose a missing intermediate zoom when center is optional.
        zoom: initialZoom ?? (stats[stats.length ~/ 2]['z'] as int).toDouble(),
      ),
      samples,
    );
  } on MapFailure {
    rethrow;
  } catch (_) {
    throw const MapFailure(
      MapFailureCode.sqlite,
      'Not a readable supported SQLite MBTiles database (or its table columns are invalid).',
    );
  } finally {
    db?.close();
  }
}

// Small header probe, not an image decoder. JPEG SOF must occur within 64 KiB.
(int, int)? _dimensions(Uint8List bytes) {
  if (_format(bytes) == 'png') {
    if (bytes.length < 33 ||
        bytes[12] != 73 ||
        bytes[13] != 72 ||
        bytes[14] != 68 ||
        bytes[15] != 82) {
      return null;
    }
    final data = ByteData.sublistView(bytes);
    return (data.getUint32(16), data.getUint32(20));
  }
  if (_format(bytes) != 'jpg') return null;
  int offset = 2;
  while (offset + 4 < bytes.length) {
    if (bytes[offset++] != 255) return null;
    while (offset < bytes.length && bytes[offset] == 255) {
      offset++;
    }
    if (offset >= bytes.length) return null;
    final marker = bytes[offset++];
    if (marker == 0xD9 || marker == 0xDA) return null;
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
    if (offset + 2 > bytes.length) return null;
    final length = (bytes[offset] << 8) | bytes[offset + 1];
    if (length < 2 || offset + length > bytes.length) return null;
    if ([
      0xC0,
      0xC1,
      0xC2,
      0xC3,
      0xC5,
      0xC6,
      0xC7,
      0xC9,
      0xCA,
      0xCB,
      0xCD,
      0xCE,
      0xCF,
    ].contains(marker)) {
      if (length < 8) return null;
      return (
        (bytes[offset + 5] << 8) | bytes[offset + 6],
        (bytes[offset + 3] << 8) | bytes[offset + 4],
      );
    }
    offset += length;
  }
  return null;
}

double _sinh(double v) => (math.exp(v) - math.exp(-v)) / 2;
String? _format(Uint8List b) {
  if (b.length >= 8 &&
      b[0] == 137 &&
      b[1] == 80 &&
      b[2] == 78 &&
      b[3] == 71 &&
      b[4] == 13 &&
      b[5] == 10 &&
      b[6] == 26 &&
      b[7] == 10) {
    return 'png';
  }
  if (b.length >= 3 && b[0] == 255 && b[1] == 216 && b[2] == 255) return 'jpg';
  return null;
}
