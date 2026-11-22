import 'dart:async';

import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:offline_navigator/features/location/android_location_provider.dart';
import 'package:offline_navigator/features/location/location_controller.dart';
import 'package:offline_navigator/features/location/location_model.dart';

import 'location_fakes.dart';

void main() {
  late FakeLocationProvider fake;
  late LocationController session;
  void testLocation(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    ft.testWidgets(description, (tester) async {
      fake = FakeLocationProvider();
      session = LocationController(provider: fake, now: () => fake.now);
      try {
        await body(tester);
      } finally {
        session.dispose();
        fake.close();
        await tester.pump();
      }
    });
  }

  Future<void> advance(WidgetTester tester, int seconds) async {
    fake.now = fake.now.add(Duration(seconds: seconds));
    await tester.pump(Duration(seconds: seconds));
  }

  test(
    'Android settings never enable notification, wake lock or stream timeouts',
    () {
      final settings = AndroidLocationProvider.settings;
      expect(settings.foregroundNotificationConfig, isNull);
      expect(
        settings.timeLimit,
        isNull,
      ); // controller bounds only the FIRST fix
      expect(settings.maxUpdateAge, Duration.zero);
      expect(settings.intervalDuration, const Duration(seconds: 5));
      expect(settings.distanceFilter, 0);
    },
  );

  test('global WGS84 validity is separate from Mercator renderability', () {
    final source = FakeLocationProvider();
    for (final latitude in [-90.0, -85.05112879, 85.05112879, 90.0]) {
      final fix = source.point(latitude: latitude, longitude: 180);
      expect(fix.validate(source.now), isNull);
      expect(fix.renderable, isFalse);
    }
    expect(
      source.point(latitude: 85.05112878, longitude: -180).renderable,
      isTrue,
    );
    expect(
      source.point(latitude: 0, longitude: 0).validate(source.now),
      isNull,
    );
  });

  test('rejects malformed coordinates, accuracy, timestamps and mock reports without zero fallback', () {
    final source = FakeLocationProvider();
    final bad = [
      source.point(latitude: double.nan),
      source.point(latitude: double.infinity),
      source.point(latitude: -90.01),
      source.point(latitude: 90.01),
      source.point(longitude: double.negativeInfinity),
      source.point(longitude: double.nan),
      source.point(longitude: -180.01),
      source.point(longitude: 180.01),
      source.point(accuracy: -1),
      source.point(accuracy: double.nan),
      source.point(accuracy: double.infinity),
      source.point(accuracy: 20100001),
      source.point(hasAccuracy: false),
      source.point(timestamp: DateTime.fromMillisecondsSinceEpoch(0)),
      source.point(timestamp: DateTime.fromMillisecondsSinceEpoch(-1)),
      source.point(timestamp: source.now.add(const Duration(seconds: 11))),
    ];
    for (final fix in bad) {
      expect(fix.validate(source.now), LocationFailure.invalid);
    }
    expect(
      source.point(mocked: true).validate(source.now),
      LocationFailure.mocked,
    );
    expect(source.point(accuracy: 0).validate(source.now), isNull);
    expect(
      source
          .point(timestamp: source.now.add(const Duration(seconds: 10)))
          .age(source.now),
      Duration.zero,
    );
    expect(
      source
          .point(timestamp: source.now.subtract(const Duration(seconds: 30)))
          .fresh(source.now),
      isTrue,
    );
    expect(
      source
          .point(timestamp: source.now.subtract(const Duration(seconds: 31)))
          .fresh(source.now),
      isFalse,
    );
  });

  testLocation(
    'launch is opt-out: no permissions, services, stream or settings calls',
    (tester) async {
      await advance(tester, 120);
      expect(session.phase, LocationPhase.off);
      expect(session.fix, isNull);
      expect(
        fake.checks + fake.requests + fake.serviceChecks + fake.positionStarts,
        0,
      );
      session.setForeground(false);
      session.setForeground(true);
      session.setMapActive(false);
      session.setMapActive(true);
      await tester.pump();
      expect(fake.requests + fake.checks, 0);
    },
  );

  testLocation(
    'explicit enable requests once; approximate grants remain usable and accurately labeled',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.access = LocationPrecision.approximate;
      await session.enable();
      expect(fake.requests, 1);
      expect(session.precision, LocationPrecision.approximate);
      expect(session.phase, LocationPhase.acquiring);
      fake.emit(fake.point(accuracy: 1200));
      expect(session.current, isTrue);
      expect(session.fix!.accuracy, 1200);
      expect(session.recenterRevision, 1);
      expect(fake.activePositions, 1);
      expect(fake.maxActivePositions, 1);
    },
  );

  testLocation(
    'denial preserves offline app use and never starts a position subscription',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.requested = LocationPermission.denied;
      await session.enable();
      expect(session.phase, LocationPhase.denied);
      expect(fake.positionStarts, 0);
      session.setForeground(false);
      session.setForeground(true);
      await tester.pump();
      expect(fake.requests, 1, reason: 'resume must not reprompt');
      expect(fake.positionStarts, 0);
      fake.requested = LocationPermission.granted;
      await session.enable();
      expect(fake.requests, 2);
      fake.emit(fake.point());
      expect(session.current, isTrue);
    },
  );

  testLocation(
    'permanent denial offers settings; no automatic prompts; settings failure is typed boolean',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.requested = LocationPermission.deniedForever;
      await session.enable();
      expect(session.phase, LocationPhase.deniedForever);
      fake.permission =
          LocationPermission.denied; // Android check cannot infer forever
      session.setMapActive(false);
      session.setMapActive(true);
      await tester.pump();
      expect(session.phase, LocationPhase.deniedForever);
      await advance(tester, 10);
      expect(
        session.phase,
        LocationPhase.deniedForever,
        reason: 'metadata audit retains explicit permanent denial',
      );
      expect(fake.requests, 1);
      expect(await session.openSettings(app: true), isTrue);
      fake.settingsResult = false;
      expect(await session.openSettings(app: false), isFalse);
      expect(fake.appSettings, 1);
      expect(fake.locationSettings, 1);
      fake.permission = LocationPermission.granted;
      session.setForeground(false);
      session.setForeground(true);
      await tester.pump();
      expect(session.phase, LocationPhase.acquiring);
      expect(fake.requests, 1);
    },
  );

  testLocation(
    'services disabled prevents acquisition; service re-enable recovers without permission prompt',
    (tester) async {
      fake.servicesOn = false;
      fake.permission = LocationPermission.denied;
      await session.enable();
      expect(session.phase, LocationPhase.serviceDisabled);
      expect(fake.requests, 0);
      expect(fake.positionStarts, 0);
      fake.permission = LocationPermission.granted;
      fake.service(true);
      await tester.pump();
      expect(fake.activeServices, 1);
      expect(fake.activePositions, 1);
      fake.emit(fake.point());
      fake.service(false);
      await tester.pump();
      expect(session.current, isFalse);
      expect(session.phase, LocationPhase.serviceDisabled);
      expect(session.fix, isNotNull);
      expect(fake.activePositions, 0);
      fake.service(true);
      await tester.pump();
      expect(fake.activePositions, 1);
      expect(fake.maxActivePositions, 1);
      expect(fake.requests, 0);
    },
  );

  testLocation(
    'first-fix timeout cancels acquisition; retry recovers; late cancelled input cannot replace fix',
    (tester) async {
      await session.enable();
      await advance(tester, 25);
      expect(session.phase, LocationPhase.timedOut);
      expect(fake.activePositions, 0);
      final old = fake.positionStreams.last;
      await session.enable();
      fake.emit(fake.point());
      final fix = session.fix;
      old.add(fake.point(latitude: 10));
      await tester.pump();
      expect(session.fix, same(fix));
      expect(session.current, isTrue);
      expect(fake.maxActivePositions, 1);
    },
  );

  testLocation(
    'stale cached fixes do not satisfy current acquisition or reset timeout',
    (tester) async {
      await session.enable();
      fake.emit(
        fake.point(timestamp: fake.now.subtract(const Duration(minutes: 3))),
      );
      expect(session.current, isFalse);
      expect(session.phase, LocationPhase.acquiring);
      expect(session.recenterRevision, 0);
      await advance(tester, 25);
      expect(session.phase, LocationPhase.timedOut);
      expect(session.fix, isNotNull);
      expect(fake.activePositions, 0);
    },
  );

  testLocation(
    'invalid, mock and out-of-order input cannot overwrite a valid fix or move camera',
    (tester) async {
      await session.enable();
      fake.emit(fake.point(longitude: double.nan));
      expect(session.fix, isNull);
      fake.emit(fake.point(mocked: true));
      expect(session.problem, contains('mock'));
      expect(session.recenterRevision, 0);
      fake.emit(fake.point());
      final accepted = session.fix;
      fake.emit(fake.point(latitude: double.infinity));
      fake.emit(
        fake.point(timestamp: fake.now.subtract(const Duration(seconds: 1))),
      );
      expect(session.fix, same(accepted));
      expect(session.recenterRevision, 1);
    },
  );

  testLocation(
    'fresh fix ages stale; follow stops; a new update recovers without another subscription',
    (tester) async {
      await session.enable();
      fake.emit(fake.point());
      session.setFollow(true);
      expect(session.follow, isTrue);
      await advance(tester, 31);
      expect(session.phase, LocationPhase.stale);
      expect(session.current, isFalse);
      expect(session.follow, isFalse);
      expect(fake.activePositions, 1);
      fake.emit(fake.point());
      expect(session.current, isTrue);
      expect(session.follow, isFalse);
      expect(fake.positionStarts, 1);
    },
  );

  testLocation(
    'pause during acquisition cancels every subscription; resume rechecks and does not recenter',
    (tester) async {
      await session.enable();
      session.setForeground(false);
      await tester.pump();
      expect(session.phase, LocationPhase.paused);
      expect(fake.activePositions + fake.activeServices, 0);
      final checks = fake.checks;
      await advance(tester, 120);
      expect(fake.checks, checks, reason: 'no polling in background');
      session.setForeground(true);
      await tester.pump();
      expect(fake.checks, greaterThan(checks));
      expect(fake.activePositions, 1);
      fake.emit(fake.point());
      expect(
        session.recenterRevision,
        0,
        reason: 'resume is not an explicit recenter',
      );
      expect(fake.requests, 0);
    },
  );

  testLocation(
    'map covered by another screen stops all updates; return uses same in-memory session',
    (tester) async {
      await session.enable();
      fake.emit(fake.point());
      session.setFollow(true);
      final fix = session.fix;
      session.setMapActive(false);
      await tester.pump();
      expect(session.phase, LocationPhase.paused);
      expect(session.fix, same(fix));
      expect(fake.activePositions + fake.activeServices, 0);
      expect(session.follow, isFalse);
      session.setMapActive(true);
      await tester.pump();
      expect(
        session.current,
        isFalse,
        reason: 'retained fix is last-known until new input',
      );
      fake.emit(fake.point());
      expect(session.current, isTrue);
      expect(fake.maxActivePositions, 1);
    },
  );

  testLocation(
    'revoke permission while active stops updates within audit interval; retry does not use old fix as live',
    (tester) async {
      await session.enable();
      fake.emit(fake.point());
      session.setFollow(true);
      fake.permission = LocationPermission.denied;
      await advance(tester, 10);
      expect(session.phase, LocationPhase.denied);
      expect(session.precision, LocationPrecision.unknown);
      expect(session.current, isFalse);
      expect(session.follow, isFalse);
      expect(fake.activePositions, 0);
      expect(fake.requests, 0);
      fake.requested = LocationPermission.granted;
      await session.enable();
      expect(fake.requests, 1);
      expect(session.current, isFalse);
    },
  );

  testLocation(
    'permission changes while backgrounded are rechecked before resubscribing',
    (tester) async {
      await session.enable();
      fake.emit(fake.point());
      session.setForeground(false);
      await tester.pump();
      fake.permission = LocationPermission.denied;
      session.setForeground(true);
      await tester.pump();
      expect(fake.activePositions, 0);
      expect(session.phase, LocationPhase.denied);
      expect(fake.requests, 0);
    },
  );

  testLocation(
    'stream errors and unexpected completion cancel updates and support retry',
    (tester) async {
      await session.enable();
      fake.positionStreams.last.addError(
        const LocationException(LocationFailure.permission),
      );
      await tester.pump();
      expect(session.phase, LocationPhase.denied);
      expect(fake.activePositions, 0);
      await session.enable();
      unawaited(fake.positionStreams.last.close());
      await tester.pump();
      expect(session.phase, LocationPhase.error);
      await session.enable();
      fake.emit(fake.point());
      expect(session.current, isTrue);
      fake.serviceStreams.last.addError(
        StateError('Test service stream failure'),
      );
      await tester.pump();
      expect(session.phase, LocationPhase.error);
      expect(fake.activePositions, 0);
    },
  );

  testLocation(
    'repeated enable coalesces and permission-dialog pause/resume never duplicates subscriptions',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.permissionGate = Completer<LocationPermission>();
      final first = session.enable();
      await tester.pump();
      final second = session.enable();
      await tester.pump();
      expect(fake.requests, 1);
      session.setForeground(false);
      session.setForeground(true);
      fake.permissionGate!.complete(LocationPermission.granted);
      await first;
      await second;
      await tester.pump();
      expect(fake.requests, 1);
      expect(fake.positionStarts, 1);
      expect(fake.activePositions, 1);
      expect(fake.activeServices, 1);
      expect(fake.maxActivePositions, 1);
    },
  );

  testLocation(
    'resume waits for provider cancellation before creating replacement stream',
    (tester) async {
      fake.cancelGate = Completer<void>();
      await session.enable();
      session.setForeground(false);
      session.setForeground(true);
      await tester.pump();
      expect(fake.positionStarts, 1);
      expect(
        fake.activePositions,
        1,
        reason: 'fake provider cancellation has not acknowledged',
      );
      fake.cancelGate!.complete();
      await tester.pump();
      expect(fake.positionStarts, 2);
      expect(fake.maxActivePositions, 1);
      expect(fake.activePositions, 1);
    },
  );

  testLocation(
    'metadata timeout and service change during setup cannot start an obsolete request',
    (tester) async {
      fake.serviceGate = Completer<bool>();
      final start = session.enable();
      await tester.pump();
      fake.service(false);
      fake.serviceGate!.complete(true);
      await start;
      expect(session.phase, LocationPhase.serviceDisabled);
      expect(fake.positionStarts, 0);
      fake.serviceGate = Completer<bool>();
      final retry = session.enable();
      await tester.pump();
      await advance(tester, 5);
      await retry;
      expect(session.phase, LocationPhase.timedOut);
      expect(fake.positionStarts, 0);
      fake.serviceGate!.complete(true);
    },
  );

  testLocation(
    'unknown accuracy authorization does not fabricate a precise grant',
    (tester) async {
      fake.failPrecision = true;
      await session.enable();
      fake.emit(fake.point());
      expect(session.precision, LocationPrecision.unknown);
      expect(session.current, isTrue);
    },
  );

  testLocation(
    'Stop cancels a pending permission wait and its watchdog without requiring an OS callback',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.permissionGate = Completer<LocationPermission>();
      final start = session.enable();
      await tester.pump();
      expect(fake.requests, 1);
      session.stop();
      await start;
      await tester.pump();
      expect(session.phase, LocationPhase.off);
      expect(fake.activePositions + fake.activeServices, 0);
      // Intentionally never complete the synthetic OS decision. Widget-test
      // teardown also asserts there are no pending timers after disposal.
    },
  );

  testLocation(
    'unanswered platform permission callback is bounded and explicit retry can recover',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.permissionGate = Completer<LocationPermission>();
      final start = session.enable();
      await tester.pump();
      await advance(tester, 60);
      await start;
      expect(session.phase, LocationPhase.timedOut);
      expect(fake.positionStarts, 0);
      fake.permissionGate!.complete(LocationPermission.granted);
      await tester.pump();
      await session.enable();
      fake.emit(fake.point());
      expect(session.current, isTrue);
      expect(fake.requests, 1);
    },
  );

  testLocation(
    'failed cancellation latches a safe error instead of creating another stream',
    (tester) async {
      fake.cancelGate = Completer<void>();
      await session.enable();
      fake.emit(fake.point());
      session.setForeground(false);
      session.setForeground(true);
      await tester.pump();
      await advance(tester, 5);
      expect(session.enabled, isFalse);
      expect(session.phase, LocationPhase.error);
      expect(session.problem, contains('Restart the app'));
      expect(fake.positionStarts, 1);
      expect(fake.activeServices, 0);
      fake.cancelGate!.complete();
      await tester.pump();
      await session.enable();
      expect(session.enabled, isFalse);
      expect(fake.positionStarts, 1);
    },
  );

  testLocation(
    'stop/dispose during pending permission ignores late results and starts no updates',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.permissionGate = Completer<LocationPermission>();
      final start = session.enable();
      await tester.pump();
      session.stop();
      await tester.pump();
      fake.permissionGate!.complete(LocationPermission.granted);
      await start;
      await tester.pump();
      expect(session.phase, LocationPhase.off);
      expect(fake.positionStarts, 0);
      expect(session.fix, isNull);
      fake.permission = LocationPermission.denied;
      fake.permissionGate = Completer<LocationPermission>();
      final next = session.enable();
      await tester.pump();
      session.dispose(); // wrapper also disposes: avoid double-dispose below
      fake.permissionGate!.complete(LocationPermission.granted);
      await next;
      await tester.pump();
      expect(fake.activePositions + fake.activeServices, 0);
      session = LocationController(provider: fake, now: () => fake.now);
    },
  );
}
