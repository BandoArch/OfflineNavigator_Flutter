import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'waypoint.dart';

/// Public, independent JSON format. No paths, maps, permissions or GPS state.
class WaypointBackup {
  WaypointBackup._(this.exportedAt, List<Waypoint> records)
    : waypoints = List.unmodifiable(records);
  static const format = 'offline-navigator-waypoints';
  static const version = 1;
  static const maxBytes = 16 * 1024 * 1024;
  static const maxRecords = 10000;
  final DateTime exportedAt;
  final List<Waypoint> waypoints;

  static Never _invalid([String detail = 'Invalid waypoint backup.']) =>
      throw WaypointException('$detail No saved data was changed.');

  static bool _unicode(String text) {
    final units = text.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (++i == units.length || units[i] < 0xdc00 || units[i] > 0xdfff) {
          return false;
        }
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        return false;
      }
    }
    return true;
  }

  static DateTime _timestamp(Object? value) {
    if (value is! String ||
        !RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$').hasMatch(value)) {
      _invalid('Timestamps must be UTC ISO 8601 with milliseconds.');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null ||
        parsed.millisecondsSinceEpoch <= 0 ||
        parsed.toUtc().toIso8601String() != value) {
      _invalid('Invalid backup timestamp.');
    }
    return parsed.toUtc();
  }

  static void _keys(
    Map<String, dynamic> map,
    Set<String> required, [
    Set<String> optional = const {},
  ]) {
    if (!required.every(map.containsKey) ||
        map.keys.any(
          (key) => !required.contains(key) && !optional.contains(key),
        )) {
      _invalid('Missing or unknown fields in backup version 1.');
    }
  }

  static Map<String, Object?> record(Waypoint point) => {
    'id': point.id,
    'name': point.name,
    'latitude': point.latitude,
    'longitude': point.longitude,
    'notes': point.notes,
    'created_at': point.createdAt.toUtc().toIso8601String(),
    'modified_at': point.modifiedAt.toUtc().toIso8601String(),
  };

  static Waypoint _point(Object? value) {
    if (value is! Map<String, dynamic>) _invalid('Invalid waypoint record.');
    _keys(
      value,
      {'id', 'name', 'latitude', 'longitude', 'created_at', 'modified_at'},
      {'notes'},
    );
    final id = value['id'], name = value['name'], notes = value['notes'];
    final lat = value['latitude'], lon = value['longitude'];
    if (id is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        name is! String ||
        !_unicode(name) ||
        (notes != null && (notes is! String || !_unicode(notes))) ||
        lat is! num ||
        lon is! num) {
      _invalid('Invalid waypoint identifier, text or coordinates.');
    }
    final input = WaypointInput(
      name: name,
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
      notes: notes as String?,
    );
    // Never silently normalize a hand-edited backup into different content.
    if (input.name != name || input.notes != notes) {
      _invalid('Backup text must follow the saved waypoint whitespace rules.');
    }
    final created = _timestamp(value['created_at']);
    final modified = _timestamp(value['modified_at']);
    if (modified.isBefore(created)) _invalid('Modification precedes creation.');
    return Waypoint.fromRow({
      'id': id,
      'name': input.name,
      'latitude': input.latitude,
      'longitude': input.longitude,
      'notes': input.notes,
      'created_at': created.millisecondsSinceEpoch,
      'modified_at': modified.millisecondsSinceEpoch,
    });
  }

  /// Bound nesting and reject duplicate JSON object keys before jsonDecode can
  /// discard them. Strings/escapes are scanned without interpreting contents.
  static void _structure(String text) {
    final stack = <Set<String>?>[];
    var containers = 0, separators = 0;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == '"') {
        final start = i;
        while (++i < text.length) {
          if (text[i] == r'\') {
            i++;
            continue;
          }
          if (text[i] == '"') break;
        }
        var next = i + 1;
        while (next < text.length && ' \r\n\t'.contains(text[next])) {
          next++;
        }
        if (next < text.length &&
            text[next] == ':' &&
            stack.isNotEmpty &&
            stack.last != null) {
          final key = jsonDecode(text.substring(start, i + 1));
          if (key is! String || !stack.last!.add(key)) {
            _invalid('Duplicate JSON field.');
          }
        }
      } else if (char == '{' || char == '[') {
        if (++containers > maxRecords + 2) {
          _invalid('Too many JSON containers.');
        }
        stack.add(char == '{' ? <String>{} : null);
        if (stack.length > 12) _invalid('Backup JSON nesting is too deep.');
      } else if (char == ',') {
        if (++separators > maxRecords * 8 + 8) {
          _invalid('Too many JSON fields.');
        }
      } else if (char == '}' || char == ']') {
        if (stack.isEmpty) _invalid();
        stack.removeLast();
      }
    }
  }

  static WaypointBackup decode(List<int> bytes) {
    if (bytes.length > maxBytes) _invalid('Backup exceeds the 16 MiB limit.');
    try {
      final text = utf8.decode(bytes, allowMalformed: false);
      _structure(text);
      final data = jsonDecode(text);
      if (data is! Map<String, dynamic>) _invalid();
      _keys(data, {'format', 'version', 'exported_at', 'waypoints'});
      if (data['format'] != format) {
        _invalid('Not an Offline Navigator waypoint backup.');
      }
      if (data['version'] is! int || data['version'] != version) {
        _invalid('Unsupported waypoint backup version.');
      }
      final exported = _timestamp(data['exported_at']);
      final rows = data['waypoints'];
      if (rows is! List || rows.length > maxRecords) {
        _invalid('Backup must contain at most 10,000 waypoints.');
      }
      final ids = <String>{};
      final records = <Waypoint>[];
      for (final row in rows) {
        final point = _point(row);
        if (!ids.add(point.id)) _invalid('Duplicate waypoint IDs in backup.');
        records.add(point);
      }
      return WaypointBackup._(exported, records);
    } on WaypointException {
      rethrow;
    } catch (_) {
      _invalid('Malformed JSON or invalid UTF-8 backup.');
    }
  }

  /// Incremental bounded encoding; repository supplies a snapshot in ID order.
  /// The saveFile API still receives the complete, bounded in-memory payload.
  static Uint8List encode(Iterable<Waypoint> points, DateTime exportedAt) {
    final time = DateTime.fromMillisecondsSinceEpoch(
      exportedAt.millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();
    _timestamp(time);
    final output = BytesBuilder();
    void add(String text) {
      final bytes = utf8.encode(text);
      if (output.length + bytes.length > maxBytes) {
        _invalid('Backup exceeds the 16 MiB limit.');
      }
      output.add(bytes);
    }

    add(
      '{"format":"$format","version":$version,"exported_at":"$time","waypoints":[',
    );
    final ids = <String>{};
    for (final point in points) {
      if (ids.length >= maxRecords) {
        _invalid('Backup exceeds 10,000 waypoints.');
      }
      final row = record(point);
      _point(row);
      if (!ids.add(point.id)) _invalid('Duplicate waypoint IDs in backup.');
      add('${ids.length == 1 ? '' : ','}${jsonEncode(row)}');
    }
    add(']}\n');
    return output.takeBytes();
  }
}

class WaypointConflict {
  const WaypointConflict(this.savedName, this.backupName);
  final String savedName, backupName;
}

/// Immutable preview. Signature covers current count and every affected ID's
/// complete saved content, not unrelated edits. Rechecked under the write lock.
class WaypointRestorePlan {
  WaypointRestorePlan._(
    this.backup,
    this.signature,
    this.savedCount,
    List<Waypoint> additions,
    this.identical,
    List<WaypointConflict> conflicts,
  ) : additions = List.unmodifiable(additions),
      conflicts = List.unmodifiable(conflicts);
  final WaypointBackup backup;
  final String signature;
  final int savedCount, identical;
  final List<Waypoint> additions;
  final List<WaypointConflict> conflicts;
  bool get fits => savedCount + additions.length <= WaypointBackup.maxRecords;

  factory WaypointRestorePlan.compare(
    WaypointBackup backup, {
    required int savedCount,
    required Waypoint? Function(String id) lookup,
  }) {
    final signature = StringBuffer('$savedCount\n');
    final additions = <Waypoint>[];
    final conflicts = <WaypointConflict>[];
    var identical = 0;
    for (final incoming in backup.waypoints) {
      final saved = lookup(incoming.id);
      final contents = saved == null ? null : WaypointBackup.record(saved);
      signature.writeln(
        '${incoming.id}:${contents == null ? '-' : sha256.convert(utf8.encode(jsonEncode(contents)))}',
      );
      if (saved == null) {
        additions.add(incoming);
      } else if (saved.name == incoming.name &&
          saved.notes == incoming.notes &&
          saved.latitude == incoming.latitude &&
          saved.longitude == incoming.longitude &&
          saved.createdAt == incoming.createdAt &&
          saved.modifiedAt == incoming.modifiedAt) {
        identical++;
      } else {
        conflicts.add(WaypointConflict(saved.name, incoming.name));
      }
    }
    return WaypointRestorePlan._(
      backup,
      sha256.convert(utf8.encode(signature.toString())).toString(),
      savedCount,
      additions,
      identical,
      conflicts,
    );
  }
}

class WaypointRestoreResult {
  WaypointRestoreResult(
    this.imported,
    this.skipped,
    this.conflicts,
    List<Waypoint> items,
  ) : items = List.unmodifiable(items);
  final int imported, skipped, conflicts;
  final List<Waypoint> items;
}
