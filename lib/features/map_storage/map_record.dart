/// Validated, deliberately narrow raster profile. Bounds may be tile-derived.
class MapInfo {
  const MapInfo({
    this.name,
    required this.format,
    required this.west,
    required this.south,
    required this.east,
    required this.north,
    required this.minZoom,
    required this.maxZoom,
    this.attribution,
    this.derivedBounds = false,
    double? longitude,
    double? latitude,
    double? zoom,
  }) : longitude = longitude ?? (west + east) / 2,
       latitude = latitude ?? (south + north) / 2,
       zoom = zoom ?? (minZoom + maxZoom) / 2;

  final String? name, attribution;
  final String format;
  final double west, south, east, north, longitude, latitude, zoom;
  final int minZoom, maxZoom;
  final bool derivedBounds;

  Map<String, Object?> toJson() => {
    'name': name,
    'format': format,
    'west': west,
    'south': south,
    'east': east,
    'north': north,
    'minZoom': minZoom,
    'maxZoom': maxZoom,
    'attribution': attribution,
    'derivedBounds': derivedBounds,
    'longitude': longitude,
    'latitude': latitude,
    'zoom': zoom,
  };

  factory MapInfo.fromJson(Map<String, dynamic> j) => MapInfo(
    name: j['name'] as String?,
    format: j['format'] as String,
    west: (j['west'] as num).toDouble(),
    south: (j['south'] as num).toDouble(),
    east: (j['east'] as num).toDouble(),
    north: (j['north'] as num).toDouble(),
    minZoom: j['minZoom'] as int,
    maxZoom: j['maxZoom'] as int,
    attribution: j['attribution'] as String?,
    derivedBounds: j['derivedBounds'] as bool,
    longitude: (j['longitude'] as num).toDouble(),
    latitude: (j['latitude'] as num).toDouble(),
    zoom: (j['zoom'] as num).toDouble(),
  );
}

class MapRecord {
  const MapRecord({
    required this.id,
    required this.info,
    required this.bytes,
    required this.hash,
    this.bundled = false,
  });
  final String id, hash;
  final MapInfo info;
  final int bytes;
  final bool bundled;
  String get title => info.name?.trim().isNotEmpty == true
      ? info.name!
      : 'Unnamed raster package';
  Map<String, Object?> toJson() => {
    'id': id,
    'info': info.toJson(),
    'bytes': bytes,
    'hash': hash,
  };
  factory MapRecord.fromJson(Map<String, dynamic> j) => MapRecord(
    id: j['id'] as String,
    hash: j['hash'] as String,
    bytes: j['bytes'] as int,
    info: MapInfo.fromJson(j['info'] as Map<String, dynamic>),
  );
}

enum MapFailureCode {
  cancelled,
  size,
  space,
  io,
  sqlite,
  schema,
  metadata,
  unsupported,
  coordinates,
  image,
  duplicate,
  busy,
  protectedMap,
}

class MapFailure implements Exception {
  const MapFailure(this.code, this.message);
  final MapFailureCode code;
  final String message;
  @override
  String toString() => message;
}

class ImportCancellation {
  bool cancelled = false;
  void cancel() => cancelled = true;
  void check() {
    if (cancelled) {
      throw const MapFailure(
        MapFailureCode.cancelled,
        'Import cancelled. No existing map was changed.',
      );
    }
  }
}
