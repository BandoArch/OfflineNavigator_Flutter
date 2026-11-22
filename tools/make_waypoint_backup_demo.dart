// Local synthetic manual-test files only. Never opens the waypoint database.
// Run: dart run tools/make_waypoint_backup_demo.dart
import 'dart:io';

import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup.dart';

void main() {
  final root = File.fromUri(Platform.script).parent.parent;
  final parent = Directory('${root.path}/build/a007/manual')
    ..createSync(recursive: true);
  final directory = parent.createTempSync('synthetic-');
  final time = DateTime.utc(2026, 1, 2, 3, 4, 5, 678);
  final points = [
    for (var i = 1; i <= 2; i++)
      Waypoint.fromRow({
        'id': 'a007${i.toRadixString(16).padLeft(28, '0')}',
        'name': 'A007 Synthetic Kenol $i',
        // Public town reference plus a deliberate test offset. NOT device fixes.
        'latitude': -0.9393 + (i - 1) * 0.0002,
        'longitude': 37.12277 + (i - 1) * 0.0002,
        'notes': 'Synthetic restore test; not a measured or device position.',
        'created_at': 1700000000123,
        'modified_at': 1700000000456,
      }),
  ];
  final bytes = WaypointBackup.encode(points, time);
  if (WaypointBackup.decode(bytes).waypoints.length != 2) {
    throw StateError('Synthetic fixture validation failed.');
  }
  File('${directory.path}/a007_synthetic_waypoints.json')
      .writeAsBytesSync(bytes, flush: true);
  final empty = WaypointBackup.encode([], time);
  if (WaypointBackup.decode(empty).waypoints.isNotEmpty) {
    throw StateError('Empty fixture validation failed.');
  }
  File('${directory.path}/a007_empty_waypoints.json')
      .writeAsBytesSync(empty, flush: true);
  File('${directory.path}/a007_malformed_waypoints.json')
      .writeAsStringSync('{"format":', flush: true);
  stdout.writeln(
    'PASS: two valid synthetic/empty backups and one deliberately malformed JSON.',
  );
  stdout.writeln('New directory: ${directory.path}');
  stdout.writeln(
    'Only synthetic public-map test points; no actual saved data read.',
  );
}
