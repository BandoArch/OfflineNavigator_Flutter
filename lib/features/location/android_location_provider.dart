import 'package:geolocator/geolocator.dart' as geo;

import 'location_model.dart';

/// Android-only release adapter. No last-known request, persistence, logging,
/// heading, foreground notification configuration, wake lock or background mode.
class AndroidLocationProvider implements LocationProvider {
  static geo.AndroidSettings get settings => geo.AndroidSettings(
    accuracy: geo.LocationAccuracy.high,
    distanceFilter: 0,
    intervalDuration: const Duration(seconds: 5),
    maxUpdateAge: Duration.zero,
  );

  Future<T> _call<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (error) {
      throw _safeError(error);
    }
  }

  // Never surface platform exception payloads, which may contain private data.
  static LocationException _safeError(Object error) => LocationException(
    error is geo.PermissionDeniedException
        ? LocationFailure.permission
        : error is geo.LocationServiceDisabledException
        ? LocationFailure.serviceDisabled
        : LocationFailure.unavailable,
  );
  static LocationPermission _permission(geo.LocationPermission permission) =>
      switch (permission) {
        geo.LocationPermission.whileInUse ||
        geo.LocationPermission.always => LocationPermission.granted,
        geo.LocationPermission.deniedForever =>
          LocationPermission.deniedForever,
        geo.LocationPermission.denied => LocationPermission.denied,
        _ => LocationPermission.unknown,
      };

  @override
  Future<bool> serviceEnabled() =>
      _call(geo.Geolocator.isLocationServiceEnabled);
  @override
  Future<LocationPermission> checkPermission() async =>
      _permission(await _call(geo.Geolocator.checkPermission));
  @override
  Future<LocationPermission> requestPermission() async =>
      _permission(await _call(geo.Geolocator.requestPermission));
  @override
  Future<LocationPrecision> precision() async =>
      switch (await _call(geo.Geolocator.getLocationAccuracy)) {
        geo.LocationAccuracyStatus.reduced => LocationPrecision.approximate,
        geo.LocationAccuracyStatus.precise => LocationPrecision.precise,
        _ => LocationPrecision.unknown,
      };
  @override
  Stream<bool> serviceChanges() => geo.Geolocator.getServiceStatusStream()
      .map((value) => value == geo.ServiceStatus.enabled)
      .handleError((Object error) => throw _safeError(error));
  @override
  Stream<LocationFix> positions() =>
      geo.Geolocator.getPositionStream(locationSettings: settings)
          .map(
            (position) => LocationFix(
              latitude: position.latitude,
              longitude: position.longitude,
              accuracy: position.accuracy,
              timestamp: position.timestamp.toUtc(),
              hasAccuracy: position.hasAccuracy,
              isMocked: position.isMocked,
            ),
          )
          .handleError((Object error) => throw _safeError(error));
  @override
  Future<bool> openAppSettings() => _call(geo.Geolocator.openAppSettings);
  @override
  Future<bool> openLocationSettings() =>
      _call(geo.Geolocator.openLocationSettings);
}
