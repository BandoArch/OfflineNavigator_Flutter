/// Device positioning is transient session state, never a waypoint/history row.
enum LocationPermission { unknown, denied, deniedForever, granted }

enum LocationPrecision { unknown, approximate, precise }

enum LocationPhase {
  off,
  checking,
  acquiring,
  current,
  stale,
  paused,
  serviceDisabled,
  denied,
  deniedForever,
  timedOut,
  error,
}

enum LocationFailure {
  permission,
  serviceDisabled,
  unavailable,
  invalid,
  mocked,
}

class LocationException implements Exception {
  const LocationException(this.failure);
  final LocationFailure failure;
}

class LocationFix {
  const LocationFix({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.timestamp,
    this.hasAccuracy = true,
    this.isMocked = false,
  });
  final double latitude, longitude, accuracy;
  final DateTime timestamp;
  final bool hasAccuracy, isMocked;
  static const mercatorLimit = 85.05112878;
  static const staleAfter = Duration(seconds: 30);

  LocationFailure? validate(DateTime now) {
    if (isMocked) return LocationFailure.mocked;
    if (!latitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        !longitude.isFinite ||
        longitude < -180 ||
        longitude > 180 ||
        !hasAccuracy ||
        !accuracy.isFinite ||
        accuracy < 0 ||
        accuracy > 20100000 ||
        timestamp.millisecondsSinceEpoch <= 0 ||
        timestamp.isAfter(now.add(const Duration(seconds: 10)))) {
      return LocationFailure.invalid;
    }
    return null;
  }

  bool get renderable => latitude.abs() <= mercatorLimit;
  Duration age(DateTime now) =>
      now.isBefore(timestamp) ? Duration.zero : now.difference(timestamp);
  bool fresh(DateTime now) => validate(now) == null && age(now) <= staleAfter;
}

/// No plugin types leak into the controller, UI or deterministic fake provider.
abstract interface class LocationProvider {
  Future<bool> serviceEnabled();
  Future<LocationPermission> checkPermission();
  Future<LocationPermission> requestPermission();
  Future<LocationPrecision> precision();
  Stream<bool> serviceChanges();
  Stream<LocationFix> positions();
  Future<bool> openAppSettings();
  Future<bool> openLocationSettings();
}
