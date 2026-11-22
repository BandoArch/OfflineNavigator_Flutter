import 'dart:convert';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/location/location_controller.dart';
import 'package:offline_navigator/features/location/location_model.dart';
import 'package:offline_navigator/features/location/location_widgets.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:offline_navigator/features/map_viewing/library_home.dart';
import 'package:offline_navigator/features/map_viewing/map_screen.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint_markers.dart';

import 'location_fakes.dart';
import 'map_switching_test.dart' show TrackingProvider, WidgetLibrary;
import 'waypoint_widgets_test.dart' show MemoryWaypoints;

void main() {
  late FakeLocationProvider fake;
  late LocationController location;
  late WaypointController waypoints;
  late MemoryWaypoints repository;
  bool homeOwnsSessions = false;
  void testWidgets(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    ft.testWidgets(description, (tester) async {
      homeOwnsSessions = false;
      fake = FakeLocationProvider();
      location = LocationController(provider: fake, now: () => fake.now);
      repository = MemoryWaypoints();
      waypoints = WaypointController(open: () async => repository);
      await waypoints.load();
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox());
        // Home disposes its injected sessions; standalone MapScreen does not.
        if (!homeOwnsSessions) {
          location.dispose();
          waypoints.dispose();
        }
        fake.close();
        await tester.pump();
      }
    });
  }

  Future<void> showMap(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(
          location: location,
          waypoints: waypoints,
          loadProvider: () async => TrackingProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  MapController camera(WidgetTester tester) =>
      MapController.of(tester.element(find.byType(TileLayer)));
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enable(WidgetTester tester) async {
    await tap(tester, find.byTooltip('My location'));
    await tap(tester, find.text('Enable location'));
    fake.emit(fake.point());
    await tester.pumpAndSettle();
  }

  Marker marker(WidgetTester tester) => tester
      .widgetList<MarkerLayer>(find.byType(MarkerLayer))
      .expand((layer) => layer.markers)
      .singleWhere(
        (marker) => marker.key == const Key('device-position-marker'),
      );

  testWidgets(
    'launch and cancelled opt-in make no provider calls and preserve camera',
    (tester) async {
      await showMap(tester);
      final before = camera(tester).camera.center;
      expect(find.byType(LocationPanel), findsOneWidget);
      expect(find.byKey(const Key('location-status')), findsNothing);
      expect(fake.checks + fake.requests + fake.positionStarts, 0);
      await tap(tester, find.byTooltip('My location'));
      expect(find.textContaining('No location history'), findsOneWidget);
      await tap(tester, find.text('Not now'));
      expect(fake.checks + fake.requests + fake.positionStarts, 0);
      expect(camera(tester).camera.center, before);
    },
  );

  testWidgets(
    'real fix marker and metre accuracy circle are independent of waypoints; explicit recenter preserves zoom and rotation',
    (tester) async {
      final waypoint = await waypoints.save(
        WaypointInput(
          name: 'Unchanged point',
          latitude: -1.045,
          longitude: 37.056,
        ),
      );
      final rows = jsonEncode(
        repository.records.values
            .map(
              (value) => [
                value.id,
                value.name,
                value.latitude,
                value.longitude,
                value.createdAt.toIso8601String(),
                value.modifiedAt.toIso8601String(),
              ],
            )
            .toList(),
      );
      await showMap(tester);
      final map = camera(tester);
      map.move(const LatLng(-1.046, 37.056), 16.5);
      map.rotate(37);
      await tester.pumpAndSettle();
      await enable(tester);
      expect(map.camera.center, const LatLng(-1.044, 37.055));
      expect(map.camera.zoom, 16.5);
      expect(map.camera.rotation, 37);
      expect(marker(tester).point, const LatLng(-1.044, 37.055));
      expect(marker(tester).alignment, Alignment.center);
      final circle = tester
          .widget<CircleLayer>(find.byType(CircleLayer))
          .circles
          .single;
      expect(circle.radius, 8);
      expect(circle.useRadiusInMeter, isTrue);
      expect(circle.point, marker(tester).point);
      final waypointLayer = tester.widget<WaypointMarkers>(
        find.byType(WaypointMarkers),
      );
      expect(waypointLayer.waypoints.single.id, waypoint.id);
      final beforePixel = tester.getCenter(
        find.byKey(const Key('device-position-dot')),
      );
      map.move(const LatLng(-1.045, 37.056), 16.25);
      map.rotate(70);
      await tester.pumpAndSettle();
      expect(
        (tester.getCenter(find.byKey(const Key('device-position-dot'))) -
                beforePixel)
            .distance,
        greaterThan(1),
      );
      expect(marker(tester).point, const LatLng(-1.044, 37.055));
      fake.now = fake.now.add(const Duration(seconds: 5));
      fake.emit(fake.point(latitude: -1.043, longitude: 37.054));
      await tester.pumpAndSettle();
      expect(
        map.camera.center,
        const LatLng(-1.045, 37.056),
        reason: 'updates do not implicitly follow',
      );
      await tap(tester, find.text('Recenter me'));
      expect(map.camera.center, const LatLng(-1.043, 37.054));
      expect(map.camera.zoom, 16.25);
      expect(map.camera.rotation, 70);
      expect(
        jsonEncode(
          repository.records.values
              .map(
                (value) => [
                  value.id,
                  value.name,
                  value.latitude,
                  value.longitude,
                  value.createdAt.toIso8601String(),
                  value.modifiedAt.toIso8601String(),
                ],
              )
              .toList(),
        ),
        rows,
        reason: 'location events and recentering never create/edit/history-write waypoints',
      );
      expect(repository.sequence, 1);
      expect(repository.deletions, 0);
    },
  );

  testWidgets(
    'coincident device marker stays visible without stealing waypoint taps',
    (tester) async {
      await waypoints.save(
        WaypointInput(
          name: 'Coincident waypoint',
          latitude: -1.044,
          longitude: 37.055,
        ),
      );
      await showMap(tester);
      await enable(tester);
      expect(find.byKey(const Key('device-position-dot')), findsOneWidget);
      expect(find.byTooltip('Waypoint: Coincident waypoint'), findsOneWidget);
      // The non-interactive device overlay deliberately passes this physical tap
      // through to the waypoint beneath, rather than intercepting its hit region.
      await tester.tapAt(
        tester.getCenter(find.byKey(const Key('device-position-dot'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Waypoint details'), findsOneWidget);
      expect(find.text('Coincident waypoint'), findsOneWidget);
      expect(fake.activePositions + fake.activeServices, 0);
      expect(repository.sequence, 1);
    },
  );

  testWidgets(
    'follow tracks new fixes but a real drag cancels it; local recenter remains distinct',
    (tester) async {
      await showMap(tester);
      await enable(tester);
      final map = camera(tester);
      await tap(tester, find.byTooltip('Follow device position'));
      expect(location.follow, isTrue);
      fake.now = fake.now.add(const Duration(seconds: 5));
      fake.emit(fake.point(latitude: -1.043, longitude: 37.054));
      await tester.pumpAndSettle();
      expect(map.camera.center, const LatLng(-1.043, 37.054));
      await tester.dragFrom(const Offset(400, 390), const Offset(50, -25));
      await tester.pumpAndSettle();
      expect(location.follow, isFalse);
      final panned = map.camera.center;
      fake.now = fake.now.add(const Duration(seconds: 5));
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(map.camera.center, panned);
      await tap(tester, find.byTooltip('Recenter local map (not GPS)'));
      expect(map.camera.center, ThikaCoverage.center);
      expect(location.fix!.latitude, -1.044);
    },
  );

  testWidgets(
    'manual interaction while acquiring cancels the pending first-fix camera jump',
    (tester) async {
      await showMap(tester);
      await tap(tester, find.byTooltip('My location'));
      await tap(tester, find.text('Enable location'));
      await tester.dragFrom(const Offset(400, 390), const Offset(40, 20));
      await tester.pumpAndSettle();
      final panned = camera(tester).camera.center;
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(location.current, isTrue);
      expect(location.recenterRevision, 0);
      expect(camera(tester).camera.center, panned);
    },
  );

  testWidgets(
    'outside package coverage is reported without camera jump, fake marker, auto-switch or follow',
    (tester) async {
      await showMap(tester);
      final before = camera(tester).camera.center;
      await tap(tester, find.byTooltip('My location'));
      await tap(tester, find.text('Enable location'));
      fake.emit(fake.point(latitude: -1.3, longitude: 36.8, accuracy: 2000));
      await tester.pumpAndSettle();
      expect(location.current, isTrue);
      expect(find.text(outsideLocationCoverage), findsWidgets);
      expect(find.byKey(const Key('device-position-dot')), findsNothing);
      expect(find.byType(CircleLayer), findsNothing);
      expect(camera(tester).camera.center, before);
      await tap(tester, find.byTooltip('Follow device position'));
      expect(location.follow, isFalse);
      expect(camera(tester).camera.center, before);
      expect(find.textContaining('Lat -1.300000'), findsOneWidget);
    },
  );

  testWidgets(
    'valid polar fix is not rejected as invalid WGS84 or clamped onto Mercator map',
    (tester) async {
      await showMap(tester);
      await location.enable();
      fake.emit(fake.point(latitude: 89, longitude: 12));
      await tester.pumpAndSettle();
      expect(location.current, isTrue);
      expect(find.text(polarLocation), findsWidgets);
      expect(find.byKey(const Key('device-position-dot')), findsNothing);
      expect(camera(tester).camera.center, ThikaCoverage.center);
    },
  );

  testWidgets(
    'stale fix is explicitly last-known with gray marker; fresh input recovers; Stop forgets it',
    (tester) async {
      await showMap(tester);
      await enable(tester);
      fake.now = fake.now.add(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(location.phase, LocationPhase.stale);
      expect(
        find.byTooltip('Last-known device position (not live)'),
        findsOneWidget,
      );
      final dot = tester.widget<Container>(
        find.byKey(const Key('device-position-dot')),
      );
      expect((dot.decoration! as BoxDecoration).color, Colors.grey);
      expect(find.textContaining('age 31s'), findsOneWidget);
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Current device position'), findsOneWidget);
      await tap(tester, find.byTooltip('Stop device location'));
      expect(location.enabled, isFalse);
      expect(location.fix, isNull);
      expect(fake.activePositions + fake.activeServices, 0);
      expect(find.byKey(const Key('device-position-dot')), findsNothing);
    },
  );

  testWidgets(
    'opening waypoint routes pauses positioning; FIND remains independent and cancels follow',
    (tester) async {
      await waypoints.save(
        WaypointInput(name: 'Meeting', latitude: -1.046, longitude: 37.057),
      );
      await showMap(tester);
      await enable(tester);
      await tap(tester, find.byTooltip('Follow device position'));
      await tap(tester, find.byTooltip('Waypoints'));
      expect(fake.activePositions + fake.activeServices, 0);
      expect(location.phase, LocationPhase.paused);
      await tap(tester, find.byTooltip('Find Meeting'));
      expect(camera(tester).camera.center, const LatLng(-1.046, 37.057));
      expect(fake.activePositions, 1);
      expect(location.follow, isFalse);
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(camera(tester).camera.center, const LatLng(-1.046, 37.057));
      expect(repository.sequence, 1);
      expect(repository.deletions, 0);
    },
  );

  testWidgets(
    'denied access leaves offline map and waypoints available; settings and retry are explicit',
    (tester) async {
      fake.permission = LocationPermission.denied;
      fake.requested = LocationPermission.deniedForever;
      await showMap(tester);
      await tap(tester, find.byTooltip('My location'));
      await tap(tester, find.text('Enable location'));
      expect(location.phase, LocationPhase.deniedForever);
      expect(find.text('Local MBTiles loaded'), findsOneWidget);
      expect(fake.appSettings + fake.locationSettings, 0);
      await tap(tester, find.byTooltip('Location settings'));
      await tap(tester, find.text('App permissions'));
      expect(fake.appSettings, 1);
      await tap(tester, find.byTooltip('Waypoints'));
      expect(find.textContaining('No saved waypoints.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(fake.requests, 1);
    },
  );

  testWidgets(
    'compact Android-sized UI retains attribution, separate controls and readable approximate status',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(411, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fake.access = LocationPrecision.approximate;
      await showMap(tester);
      await enable(tester);
      expect(find.textContaining('Approximate access'), findsOneWidget);
      final attribution = find.textContaining('© OpenStreetMap contributors');
      expect(tester.getBottomLeft(attribution).dy, lessThanOrEqualTo(700));
      expect(find.byTooltip('My location'), findsOneWidget);
      expect(find.byTooltip('Recenter local map (not GPS)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home lifecycle and keyed map switching/deleting preserve waypoints, stop off-screen updates and re-evaluate coverage',
    (tester) async {
      const thika = MapRecord(
        id: 'thika',
        hash: 'one',
        bytes: 1,
        bundled: true,
        info: MapInfo(
          name: 'Thika',
          format: 'png',
          west: 37.04403,
          south: -1.05126,
          east: 37.06470,
          north: -1.03553,
          minZoom: 14,
          maxZoom: 17,
          longitude: 37.054365,
          latitude: -1.043395,
          zoom: 16,
        ),
      );
      const other = MapRecord(
        id: 'synthetic',
        hash: 'two',
        bytes: 1,
        bundled: true,
        info: MapInfo(
          name: 'Synthetic',
          format: 'png',
          west: -22.5,
          south: -21.94304553,
          east: 22.5,
          north: 21.94304553,
          minZoom: 4,
          maxZoom: 6,
          longitude: 0,
          latitude: 0,
          zoom: 5,
        ),
      );
      final imported = MapRecord(
        id: 'a' * 64,
        hash: 'a' * 64,
        bytes: 1,
        info: thika.info,
      );
      final library = WidgetLibrary([thika, other, imported]);
      await waypoints.save(
        WaypointInput(name: 'Kept', latitude: -1.044, longitude: 37.055),
      );
      final ownedLocation = location, ownedWaypoints = waypoints;
      homeOwnsSessions = true;
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryHome(
            createLibrary: () async => library,
            createLocation: () => ownedLocation,
            createWaypoints: () => ownedWaypoints,
            openMap: (_, record) async => (record, TrackingProvider()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await enable(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(fake.activePositions + fake.activeServices, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(fake.activePositions, 1);
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('Map library'));
      expect(fake.activePositions + fake.activeServices, 0);
      await tap(tester, find.text('View map').first);
      expect(library.selectedId, 'synthetic');
      expect(
        identical(
          tester.widget<MapScreen>(find.byType(MapScreen)).location,
          ownedLocation,
        ),
        isTrue,
      );
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(find.text(outsideLocationCoverage), findsOneWidget);
      expect(find.byKey(const Key('device-position-dot')), findsNothing);
      expect(camera(tester).camera.center, DemoCoverage.center);
      await tap(tester, find.byTooltip('Map library'));
      // The remaining inactive Thika/import rows have View map actions.
      await tap(tester, find.text('View map').last);
      expect(library.selectedId, imported.id);
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('device-position-dot')), findsOneWidget);
      await tap(tester, find.byTooltip('Map library'));
      await tap(tester, find.text('Delete'));
      await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(library.selectedId, 'thika');
      fake.emit(fake.point());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('device-position-dot')), findsOneWidget);
      expect(repository.records.values.single.name, 'Kept');
      expect(repository.sequence, 1);
      expect(repository.deletions, 0);
      expect(fake.maxActivePositions, 1);
      expect(fake.requests, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(fake.activePositions + fake.activeServices, 0);
    },
  );
}
