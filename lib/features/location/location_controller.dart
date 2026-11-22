import 'dart:async';

import 'package:flutter/foundation.dart';

import 'location_model.dart';

/// Home-owned, opt-in, in-memory session. One cancellable stream acquires a fresh
/// current fix within [firstFixTimeout], then supplies foreground updates. Using
/// the stream avoids an uncancellable getCurrentPosition future on pause.
class LocationController extends ChangeNotifier {
  LocationController({
    required this.provider,
    DateTime Function()? now,
    this.firstFixTimeout = const Duration(seconds: 25),
    this.metadataTimeout = const Duration(seconds: 5),
  }) : _now = now ?? DateTime.now;

  final LocationProvider provider;
  final DateTime Function() _now;
  final Duration firstFixTimeout, metadataTimeout;
  LocationPhase phase = LocationPhase.off;
  LocationPermission permission = LocationPermission.unknown;
  LocationPrecision precision = LocationPrecision.unknown;
  LocationFix? fix;
  String? problem;
  bool enabled = false, foreground = true, mapActive = true, follow = false;
  bool _disposed = false, _restartNeeded = false, _checking = false;
  bool _pendingRecenter = false, _cleanupFailed = false;
  int _epoch = 0, _ticks = 0, _startEpoch = 0, _positionEpoch = 0;
  bool _setupBlocked = false;
  int recenterRevision = 0;
  StreamSubscription<LocationFix>? _positions;
  StreamSubscription<bool>? _services;
  Timer? _deadline, _clock;
  Future<void> _cancellations = Future.value();
  Future<void>? _starting;
  final _pendingChecks = <VoidCallback>{};
  Future<LocationPermission>? _permissionRequest;

  bool get active => !_disposed && enabled && foreground && mapActive;
  DateTime get now => _now().toUtc();
  bool get current =>
      active && phase == LocationPhase.current && fix?.fresh(now) == true;
  bool get busy =>
      phase == LocationPhase.checking || phase == LocationPhase.acquiring;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _valid(int epoch) => active && _epoch == epoch;

  /// Only UI opt-in/retry calls this with requestPermission=true. Lifecycle and
  /// service recovery NEVER request permission or recenter automatically.
  Future<void> enable({bool requestPermission = true, bool recenter = true}) {
    if (_disposed) return Future.value();
    enabled = true;
    _pendingRecenter = recenter;
    return _start(requestPermission: requestPermission);
  }

  void stop() {
    enabled = false;
    fix = null; // explicit Stop also discards the one transient fix
    problem = null;
    _suspend(LocationPhase.off);
  }

  void setForeground(bool value) {
    if (_disposed || foreground == value) return;
    foreground = value;
    _contextChanged();
  }

  void setMapActive(bool value) {
    if (_disposed || mapActive == value) return;
    mapActive = value;
    _contextChanged();
  }

  void _contextChanged() {
    if (!enabled) return;
    if (!active) {
      _suspend(LocationPhase.paused);
    } else {
      unawaited(_start());
    }
  }

  void cancelFollow() {
    if (!follow && !_pendingRecenter) return;
    follow = false;
    _pendingRecenter = false;
    _notify();
  }

  void setFollow(bool value) {
    follow = value && current && fix!.renderable;
    _notify();
  }

  void requestRecenter() {
    if (current) {
      recenterRevision++;
    } else {
      _pendingRecenter = true;
    }
    _notify();
  }

  void _suspend(LocationPhase next) {
    _epoch++;
    follow = false;
    _pendingRecenter = false;
    _restartNeeded = false;
    _cancelAll();
    phase = next;
    _notify();
  }

  void _cancelPosition() {
    _positionEpoch++;
    _deadline?.cancel();
    _deadline = null;
    final subscription = _positions;
    _positions = null;
    if (subscription != null) _queueCancel(subscription);
  }

  void _cancelAll() {
    for (final cancel in _pendingChecks.toList()) {
      cancel();
    }
    _cancelPosition();
    _clock?.cancel();
    _clock = null;
    final subscription = _services;
    _services = null;
    if (subscription != null) _queueCancel(subscription);
  }

  void _queueCancel(StreamSubscription<Object?> subscription) {
    // Invoke cancel immediately and await provider-supplied cancellation futures
    // before replacement. Plugin futures need not acknowledge completion of OS
    // callback removal; late Dart callbacks are independently epoch-guarded.
    final cancelled =
        Future<void>.sync(subscription.cancel)
            .timeout(metadataTimeout)
            .catchError((Object _) {
              _cleanupFailed = true;
              enabled = false;
              problem = 'Positioning cleanup failed. Restart the app before trying again.';
              _suspend(LocationPhase.error);
            });
    _cancellations = Future.wait([_cancellations, cancelled]).then((_) {});
  }

  Future<void> _start({bool requestPermission = false}) {
    if (!active) return Future.value();
    if (_starting != null) {
      // A system permission dialog can inactivate/resume the app mid-request.
      // Coalesce that resume; never launch a second request/subscription.
      if (_startEpoch != _epoch) _restartNeeded = true;
      return _starting!;
    }
    final work = _runStart(requestPermission);
    _starting = work;
    _startEpoch = _epoch;
    return work.whenComplete(() {
      _starting = null;
      if (_restartNeeded && active) {
        _restartNeeded = false;
        unawaited(_start());
      }
    });
  }

  Future<void> _runStart(bool requestPermission) async {
    final epoch = ++_epoch;
    follow = false;
    _cancelAll();
    phase = LocationPhase.checking;
    precision = LocationPrecision.unknown;
    _setupBlocked = false;
    problem = null;
    _notify();
    try {
      await _cancellations;
      if (!_valid(epoch)) return;
      if (_cleanupFailed) {
        enabled = false;
        phase = LocationPhase.error;
        problem =
            'Positioning cleanup failed. Restart the app before trying again.';
        _notify();
        return;
      }
      _services = provider.serviceChanges().listen(
        (on) {
          if (!_valid(epoch)) return;
          if (!on) {
            _block(LocationPhase.serviceDisabled);
          } else if (phase == LocationPhase.serviceDisabled) {
            if (_starting != null) _restartNeeded = true;
            unawaited(_start());
          }
        },
        onError: (Object _) {
          if (_valid(epoch)) {
            _block(
              LocationPhase.error,
              'Location service monitoring failed. Retry positioning.',
            );
          }
        },
        onDone: () {
          if (_valid(epoch)) {
            _services = null;
            _block(
              LocationPhase.error,
              'Location service monitoring stopped. Retry positioning.',
            );
          }
        },
      );
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick(epoch));
      final on = await _bounded(provider.serviceEnabled(), metadataTimeout);
      if (!_valid(epoch) || _setupBlocked) return;
      if (!on) {
        _block(LocationPhase.serviceDisabled);
        return;
      }
      var allowed = await _bounded(provider.checkPermission(), metadataTimeout);
      if (!_valid(epoch) || _setupBlocked) return;
      if (allowed == LocationPermission.denied &&
          (requestPermission || _permissionRequest != null)) {
        // The OS dialog itself cannot be cancelled. Pause cancels only our wait
        // and its timer; resume may await that same decision, never reprompt.
        final decision = _permissionRequest ?? _beginPermissionRequest();
        try {
          allowed = await _bounded(decision, const Duration(seconds: 60));
        } on TimeoutException {
          // A platform callback may be lost after a dismissed dialog. Only a
          // later explicit user Retry may create another permission request.
          if (_permissionRequest == decision) _permissionRequest = null;
          rethrow;
        }
        if (!_valid(epoch) || _setupBlocked) return;
        permission = allowed;
      }
      // Android checkPermission alone cannot identify deniedForever. Preserve
      // that explicit request result until the OS actually reports a grant.
      if (allowed == LocationPermission.denied &&
          permission == LocationPermission.deniedForever) {
        allowed = permission;
      }
      permission = allowed;
      if (allowed != LocationPermission.granted) {
        _block(
          allowed == LocationPermission.deniedForever
              ? LocationPhase.deniedForever
              : LocationPhase.denied,
        );
        return;
      }
      precision = await _readPrecision();
      if (!_valid(epoch) || _setupBlocked) return;
      phase = LocationPhase.acquiring;
      _notify();
      _deadline = Timer(firstFixTimeout, () {
        if (_valid(epoch)) _block(LocationPhase.timedOut);
      });
      final positionEpoch = _positionEpoch;
      bool accepting() => _valid(epoch) && positionEpoch == _positionEpoch;
      _positions = provider.positions().listen(
        (value) {
          if (accepting()) _accept(value);
        },
        onError: (Object error) {
          if (accepting()) _error(error);
        },
        onDone: () {
          if (accepting()) {
            _positions = null;
            _block(
              LocationPhase.error,
              'Location updates stopped. Retry positioning.',
            );
          }
        },
      );
    } catch (error) {
      if (_valid(epoch)) _error(error);
    }
  }

  Future<T> _bounded<T>(Future<T> operation, Duration limit) {
    final result = Completer<T>();
    late Timer timer;
    late VoidCallback cancel;
    void cleanup() {
      timer.cancel();
      _pendingChecks.remove(cancel);
    }

    void fail(Object error) {
      if (result.isCompleted) return;
      cleanup();
      result.completeError(error);
    }

    cancel = () => fail(const _LocationInterrupted());
    _pendingChecks.add(cancel);
    timer = Timer(
      limit,
      () => fail(TimeoutException('Location operation timed out', limit)),
    );
    operation.then(
      (value) {
        if (result.isCompleted) return;
        cleanup();
        result.complete(value);
      },
      onError: (Object error) {
        fail(error);
      },
    );
    if (!active) cancel();
    return result.future;
  }

  Future<LocationPermission> _beginPermissionRequest() {
    final decision = provider.requestPermission();
    _permissionRequest = decision;
    unawaited(
      decision.then(
        (value) {
          if (_permissionRequest != decision) return;
          _permissionRequest = null;
          if (!_disposed) permission = value;
        },
        onError: (Object _) {
          if (_permissionRequest == decision) _permissionRequest = null;
        },
      ),
    );
    return decision;
  }

  Future<LocationPrecision> _readPrecision() async {
    try {
      return await _bounded(provider.precision(), metadataTimeout);
    } catch (_) {
      return LocationPrecision.unknown;
    }
  }

  void _block(LocationPhase next, [String? message]) {
    _setupBlocked = true;
    for (final cancel in _pendingChecks.toList()) {
      cancel();
    }
    if (next == LocationPhase.denied || next == LocationPhase.deniedForever) {
      precision = LocationPrecision.unknown;
    }
    _cancelPosition();
    follow = false;
    _pendingRecenter = false;
    phase = next;
    problem = message;
    _notify();
  }

  void _error(Object error) {
    if (error is _LocationInterrupted) return;
    if (error is TimeoutException) {
      _block(LocationPhase.timedOut);
    } else if (error is LocationException &&
        error.failure == LocationFailure.permission) {
      permission = LocationPermission.denied;
      _block(LocationPhase.denied);
    } else if (error is LocationException &&
        error.failure == LocationFailure.serviceDisabled) {
      _block(LocationPhase.serviceDisabled);
    } else {
      _block(
        LocationPhase.error,
        'Could not obtain device location. Retry positioning.',
      );
    }
  }

  void _accept(LocationFix value) {
    final invalid = value.validate(now);
    if (invalid != null) {
      problem = invalid == LocationFailure.mocked
          ? 'Android reported a mock position; not used as real location.'
          : 'Rejected invalid location coordinates, accuracy or timestamp.';
      // Keep acquiring (within the original deadline), or keep the prior fix
      // until it ages stale. Invalid updates never move the map or replace it.
      _notify();
      return;
    }
    if (fix != null && value.timestamp.isBefore(fix!.timestamp)) return;
    fix = value;
    problem = null;
    if (value.fresh(now)) {
      phase = LocationPhase.current;
      _deadline?.cancel();
      _deadline = null;
      if (_pendingRecenter) {
        _pendingRecenter = false;
        recenterRevision++;
      }
    } else {
      // Cached/old input is explicitly last-known, never a successful first fix.
      if (phase != LocationPhase.acquiring) phase = LocationPhase.stale;
      follow = false;
    }
    _notify();
  }

  void _tick(int epoch) {
    if (!_valid(epoch)) return;
    if (phase == LocationPhase.current && !current) {
      phase = LocationPhase.stale;
      follow = false;
    }
    _notify(); // age display; no history/coordinate logging
    if (++_ticks % 10 == 0 && !_checking && _starting == null) {
      unawaited(_audit(epoch));
    }
  }

  Future<void> _audit(int epoch) async {
    _checking = true;
    try {
      final on = await _bounded(provider.serviceEnabled(), metadataTimeout);
      if (!_valid(epoch)) return;
      if (!on) {
        _block(LocationPhase.serviceDisabled);
        return;
      }
      var allowed = await _bounded(provider.checkPermission(), metadataTimeout);
      if (!_valid(epoch)) return;
      if (allowed == LocationPermission.denied &&
          permission == LocationPermission.deniedForever) {
        allowed = permission;
      }
      if (allowed != LocationPermission.granted) {
        permission = allowed;
        _block(
          allowed == LocationPermission.deniedForever
              ? LocationPhase.deniedForever
              : LocationPhase.denied,
        );
      } else {
        final value = await _readPrecision();
        if (!_valid(epoch)) return;
        precision = value;
        _notify();
      }
    } catch (error) {
      if (_valid(epoch)) _error(error);
    } finally {
      _checking = false;
    }
  }

  Future<bool> openSettings({required bool app}) async {
    try {
      return await (app
              ? provider.openAppSettings()
              : provider.openLocationSettings())
          .timeout(metadataTimeout);
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    enabled = false;
    follow = false;
    fix = null;
    _permissionRequest = null;
    _epoch++;
    _cancelAll();
    super.dispose();
  }
}

class _LocationInterrupted implements Exception {
  const _LocationInterrupted();
}
