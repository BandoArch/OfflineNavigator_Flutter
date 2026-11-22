/// All coordinates are WGS84 decimal degrees, latitude then longitude.
/// Latitude is limited to Web Mercator's renderable range; no GPS is implied.
const waypointLatitudeLimit = 85.05112878;
const waypointNameLimit = 120;
const waypointNotesLimit = 4000;

class WaypointException implements Exception {
  const WaypointException(this.message);
  final String message;
  @override
  String toString() => message;
}

String normalizeWaypointName(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ');

class WaypointInput {
  factory WaypointInput({
    required String name,
    required double latitude,
    required double longitude,
    String? notes,
  }) {
    final cleanName = normalizeWaypointName(name);
    final cleanNotes = notes
        ?.replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[^\S\n]+'), ' ').trim())
        .join('\n')
        .trim();
    if (cleanName.isEmpty || cleanName.runes.length > waypointNameLimit) {
      throw const WaypointException('Name must contain 1–120 characters.');
    }
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(cleanName) ||
        (cleanNotes != null &&
            RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(cleanNotes))) {
      throw const WaypointException(
        'Text contains unsupported control characters.',
      );
    }
    if (cleanNotes != null && cleanNotes.runes.length > waypointNotesLimit) {
      throw const WaypointException(
        'Notes must contain at most 4000 characters.',
      );
    }
    if (!latitude.isFinite || latitude.abs() > waypointLatitudeLimit) {
      throw const WaypointException(
        'Latitude must be finite and between −85.05112878 and +85.05112878 degrees.',
      );
    }
    if (!longitude.isFinite || longitude.abs() > 180) {
      throw const WaypointException(
        'Longitude must be finite and between −180 and +180 degrees.',
      );
    }
    return WaypointInput._(
      cleanName,
      latitude,
      longitude,
      cleanNotes == null || cleanNotes.isEmpty ? null : cleanNotes,
    );
  }
  const WaypointInput._(this.name, this.latitude, this.longitude, this.notes);
  final String name;
  final double latitude, longitude;
  final String? notes;
}

class Waypoint {
  const Waypoint._(this.id, this.input, this.createdAt, this.modifiedAt);
  final String id;
  final WaypointInput input;
  final DateTime createdAt, modifiedAt;
  String get name => input.name;
  String? get notes => input.notes;
  double get latitude => input.latitude;
  double get longitude => input.longitude;

  factory Waypoint.fromRow(Map<String, Object?> row) {
    final id = row['id'] as String;
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id)) {
      throw const WaypointException(
        'A stored waypoint has an invalid identifier. Database preserved.',
      );
    }
    final input = WaypointInput(
      name: row['name'] as String,
      latitude: (row['latitude'] as num).toDouble(),
      longitude: (row['longitude'] as num).toDouble(),
      notes: row['notes'] as String?,
    );
    final created = DateTime.fromMillisecondsSinceEpoch(
      row['created_at'] as int,
      isUtc: true,
    );
    final modified = DateTime.fromMillisecondsSinceEpoch(
      row['modified_at'] as int,
      isUtc: true,
    );
    if (modified.isBefore(created)) {
      throw const WaypointException(
        'Stored waypoint timestamps are invalid. Database preserved.',
      );
    }
    return Waypoint._(id, input, created, modified);
  }
}
