import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup.dart';

final backupTime = DateTime.utc(2026, 1, 2, 3, 4, 5, 678);
Waypoint backupPoint(
  int number, {
  String name = 'Synthetic Café 地点 😀',
  String? notes,
  double latitude = -1.043395123456789,
  double longitude = 37.05436598765432,
}) => Waypoint.fromRow({
  'id': number.toRadixString(16).padLeft(32, '0'),
  'name': name,
  'latitude': latitude,
  'longitude': longitude,
  'notes': notes,
  'created_at': 1700000000123,
  'modified_at': 1700000000456,
});
Map<String, dynamic> backupJson([List<Waypoint>? points]) => jsonDecode(
  utf8.decode(WaypointBackup.encode(points ?? [backupPoint(1)], backupTime)),
) as Map<String, dynamic>;
WaypointBackup decodeJson(Map<String, dynamic> map) =>
    WaypointBackup.decode(utf8.encode(jsonEncode(map)));
final invalidBackup = throwsA(isA<WaypointException>());

void main() {
  test('empty export is a valid explicit versioned UTF-8 backup', () {
    final bytes = WaypointBackup.encode([], backupTime);
    final backup = WaypointBackup.decode(bytes);
    expect(backup.waypoints, isEmpty);
    expect(backup.exportedAt, backupTime);
    expect(backupJson([]).keys, [
      'format',
      'version',
      'exported_at',
      'waypoints',
    ]);
  });
  test('one/multiple round trips preserve Unicode, optional notes and double precision', () {
    for (final points in [
      [backupPoint(1)],
      [backupPoint(1, notes: 'Café 😀\n第二行'), backupPoint(2)],
    ]) {
      final bytes = WaypointBackup.encode(points, backupTime);
      final restored = WaypointBackup.decode(bytes);
      expect(
        restored.waypoints.map(WaypointBackup.record).toList(),
        points.map(WaypointBackup.record).toList(),
      );
      expect(restored.waypoints.first.latitude, -1.043395123456789);
      expect(restored.waypoints.first.longitude, 37.05436598765432);
      expect(utf8.decode(bytes), contains('地点 😀'));
    }
  });
  test('stable IDs/timestamps and deterministic bytes; export timestamp truncates sub-ms only', () {
    final points = [backupPoint(1), backupPoint(2)];
    final bytes = WaypointBackup.encode(points, backupTime);
    expect(WaypointBackup.encode(points, backupTime), bytes);
    expect(
      WaypointBackup.encode(
        points,
        backupTime.add(const Duration(microseconds: 42)),
      ),
      bytes,
    );
    final restored = WaypointBackup.decode(bytes).waypoints.first;
    expect(restored.id, points.first.id);
    expect(restored.createdAt.millisecondsSinceEpoch, 1700000000123);
    expect(restored.modifiedAt.millisecondsSinceEpoch, 1700000000456);
    expect(restored.createdAt.isUtc, isTrue);
  });
  test('notes may be omitted or null, never silently normalized', () {
    final data = backupJson();
    (data['waypoints'] as List).first.remove('notes');
    expect(decodeJson(data).waypoints.single.notes, isNull);
    (data['waypoints'] as List).first['notes'] = ' ';
    expect(() => decodeJson(data), invalidBackup);
  });
  test('malformed/truncated JSON, trailing data, bad UTF-8 and non-object root rejected', () {
    for (final text in [
      '',
      '{',
      '[1]',
      'null',
      '${jsonEncode(backupJson())}garbage',
      '{"x":"unterminated',
    ]) {
      expect(() => WaypointBackup.decode(utf8.encode(text)), invalidBackup);
    }
    expect(() => WaypointBackup.decode([0xc3, 0x28]), invalidBackup);
  });
  test('wrong app, unsupported future/noninteger version and missing/unknown fields rejected', () {
    for (final change in <void Function(Map<String, dynamic>)>[
      (d) => d['format'] = 'foreign',
      (d) => d['version'] = 2,
      (d) => d['version'] = 1.0,
      (d) => d.remove('exported_at'),
      (d) => d['private_path'] = 'forbidden',
      (d) => d['waypoints'] = {},
    ]) {
      final d = backupJson();
      change(d);
      expect(() => decodeJson(d), invalidBackup);
    }
  });
  for (final field in ['latitude', 'longitude']) {
    test(
      'reject invalid $field type/range/nonfinite without substitutions',
      () {
        for (final value in [null, '0', true, field == 'latitude' ? 90 : 181]) {
          final d = backupJson();
          d['waypoints'][0][field] = value;
          expect(() => decodeJson(d), invalidBackup);
        }
        final text = jsonEncode(backupJson()).replaceFirst(
          field == 'latitude' ? '-1.043395123456789' : '37.05436598765432',
          '1e400',
        );
        expect(() => WaypointBackup.decode(utf8.encode(text)), invalidBackup);
      },
    );
  }
  test('invalid names, notes, identifiers, lone surrogates and unknown record fields rejected', () {
    for (final entry in <(String, Object?)>[
      ('name', ''),
      ('name', '  not normalized '),
      ('name', 'x' * 121),
      ('name', 'bad\x00name'),
      ('name', '\ud800'),
      ('name', 42),
      ('notes', 'x' * 4001),
      ('notes', 'bad\x01note'),
      ('notes', '\udc00'),
      ('id', 'A' * 32),
      ('id', 'short'),
      ('unexpected', true),
    ]) {
      final d = backupJson();
      d['waypoints'][0][entry.$1] = entry.$2;
      expect(() => decodeJson(d), invalidBackup);
    }
  });
  test(
    'reject missing, impossible, non-UTC, sub-ms and inverted timestamps',
    () {
      for (final field in ['created_at', 'modified_at']) {
        for (final value in [
          null,
          1700000000000,
          '2026-02-30T00:00:00.000Z',
          '2026-01-01T00:00:00+03:00',
          '2026-01-01T00:00:00.000001Z',
          '1970-01-01T00:00:00.000Z',
          '2026-13-01T00:00:00.000Z',
        ]) {
          final d = backupJson();
          d['waypoints'][0][field] = value;
          expect(() => decodeJson(d), invalidBackup);
        }
      }
      final d = backupJson();
      d['waypoints'][0]['modified_at'] = '2020-01-01T00:00:00.000Z';
      expect(() => decodeJson(d), invalidBackup);
      d['exported_at'] = 'bad';
      expect(() => decodeJson(d), invalidBackup);
    },
  );
  test('duplicate waypoint IDs and duplicate JSON object keys rejected including escaped key', () {
    expect(
      () => WaypointBackup.encode([backupPoint(1), backupPoint(1)], backupTime),
      invalidBackup,
    );
    final d = backupJson();
    d['waypoints'].add(d['waypoints'].first);
    expect(() => decodeJson(d), invalidBackup);
    final text = jsonEncode(backupJson());
    for (final prefix in [
      '{"format":"foreign",',
      r'{"\u0066ormat":"foreign",',
    ]) {
      expect(
        () => WaypointBackup.decode(utf8.encode(prefix + text.substring(1))),
        invalidBackup,
      );
    }
  });
  test('byte, record, nesting and parser-shape limits enforced before excessive decoding', () {
    expect(
      () => WaypointBackup.decode(Uint8List(WaypointBackup.maxBytes + 1)),
      invalidBackup,
    );
    expect(
      () => WaypointBackup.encode(
        Iterable.generate(10001, (i) => backupPoint(i)),
        backupTime,
      ),
      invalidBackup,
    );
    final d = backupJson([]);
    d['waypoints'] = List.filled(10001, {});
    expect(() => decodeJson(d), invalidBackup);
    expect(
      () => WaypointBackup.decode(utf8.encode('${'[' * 13}0${']' * 13}')),
      invalidBackup,
    );
  });
  test(
    'bounded encoder refuses oversized valid notes without changing text',
    () {
      expect(
        () => WaypointBackup.encode(
          Iterable.generate(1200, (i) => backupPoint(i, notes: '😀' * 4000)),
          backupTime,
        ),
        invalidBackup,
      );
    },
  );
  test(
    'exactly 10,000 small records fit and decode at the supported boundary',
    () {
      final bytes = WaypointBackup.encode(
        Iterable.generate(10000, (i) => backupPoint(i)),
        backupTime,
      );
      expect(WaypointBackup.decode(bytes).waypoints.length, 10000);
    },
  );
  test('all legal coordinate edges and zero preserve values', () {
    final points = [
      backupPoint(1, latitude: waypointLatitudeLimit, longitude: 180),
      backupPoint(2, latitude: -waypointLatitudeLimit, longitude: -180),
      backupPoint(3, latitude: 0, longitude: 0),
    ];
    final result = WaypointBackup.decode(
      WaypointBackup.encode(points, backupTime),
    );
    expect(
      result.waypoints.map((w) => (w.latitude, w.longitude)),
      points.map((w) => (w.latitude, w.longitude)),
    );
  });
}
