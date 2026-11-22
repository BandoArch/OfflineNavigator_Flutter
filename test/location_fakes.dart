import 'dart:async';

import 'package:offline_navigator/features/location/location_model.dart';

/// Deterministic synthetic test coordinates only; never a device provider.
class FakeLocationProvider implements LocationProvider {
  DateTime now = DateTime.utc(2026, 1, 1, 12);
  bool servicesOn = true, settingsResult = true, failPrecision = false;
  LocationPermission permission = LocationPermission.granted;
  LocationPermission requested = LocationPermission.granted;
  LocationPrecision access = LocationPrecision.precise;
  int checks = 0,
      requests = 0,
      serviceChecks = 0,
      appSettings = 0,
      locationSettings = 0;
  int positionStarts = 0,
      positionCancels = 0,
      activePositions = 0,
      maxActivePositions = 0;
  int activeServices = 0;
  Completer<LocationPermission>? permissionGate;
  Completer<bool>? serviceGate;
  Completer<void>? cancelGate;
  final positionStreams = <StreamController<LocationFix>>[];
  final serviceStreams = <StreamController<bool>>[];

  LocationFix point({
    double latitude = -1.044,
    double longitude = 37.055,
    double accuracy = 8,
    DateTime? timestamp,
    bool mocked = false,
    bool hasAccuracy = true,
  }) => LocationFix(
    latitude: latitude,
    longitude: longitude,
    accuracy: accuracy,
    timestamp: timestamp ?? now,
    isMocked: mocked,
    hasAccuracy: hasAccuracy,
  );
  void emit(LocationFix fix) => positionStreams.last.add(fix);
  void service(bool enabled) {
    servicesOn = enabled;
    serviceStreams.last.add(enabled);
  }

  @override
  Future<bool> serviceEnabled() async {
    serviceChecks++;
    return serviceGate?.future ?? servicesOn;
  }

  @override
  Future<LocationPermission> checkPermission() async {
    checks++;
    return permission;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission =
        await (permissionGate?.future ?? Future.value(requested));
  }

  @override
  Future<LocationPrecision> precision() async {
    if (failPrecision) throw StateError('Test metadata failure');
    return access;
  }

  @override
  Stream<LocationFix> positions() {
    final gate = cancelGate;
    final stream = StreamController<LocationFix>(
      sync: true,
      onListen: () {
        positionStarts++;
        activePositions++;
        if (activePositions > maxActivePositions) {
          maxActivePositions = activePositions;
        }
      },
      onCancel: () async {
        positionCancels++;
        if (gate != null) await gate.future;
        activePositions--;
      },
    );
    positionStreams.add(stream);
    return stream.stream;
  }

  @override
  Stream<bool> serviceChanges() {
    final stream = StreamController<bool>(
      sync: true,
      onListen: () => activeServices++,
      onCancel: () => activeServices--,
    );
    serviceStreams.add(stream);
    return stream.stream;
  }

  @override
  Future<bool> openAppSettings() async {
    appSettings++;
    return settingsResult;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettings++;
    return settingsResult;
  }

  void close() {
    if (cancelGate != null && !cancelGate!.isCompleted) cancelGate!.complete();
    for (final stream in positionStreams) {
      unawaited(stream.close());
    }
    for (final stream in serviceStreams) {
      unawaited(stream.close());
    }
  }
}
