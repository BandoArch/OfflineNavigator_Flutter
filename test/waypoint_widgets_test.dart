import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:offline_navigator/features/map_viewing/library_home.dart';
import 'package:offline_navigator/features/map_viewing/map_screen.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint_repository.dart';
import 'package:offline_navigator/features/waypoints/waypoint_screens.dart';

import 'map_switching_test.dart' show TrackingProvider, WidgetLibrary;

class MemoryWaypoints implements WaypointRepository {
  final records = <String, Waypoint>{};
  int sequence = 0, deletions = 0;
  bool failWrite = false, failRead = false;
  @override
  Future<List<Waypoint>> list() async {
    if (failRead) throw const WaypointException('Test database unavailable');
    return records.values.toList();
  }

  Waypoint _record(String id, WaypointInput input, {Waypoint? previous}) =>
      Waypoint.fromRow({
        'id': id,
        'name': input.name,
        'latitude': input.latitude,
        'longitude': input.longitude,
        'notes': input.notes,
        'created_at':
            previous?.createdAt.millisecondsSinceEpoch ?? 1700000000000,
        'modified_at':
            (previous?.modifiedAt.millisecondsSinceEpoch ?? 1699999999999) + 1,
      });
  @override
  Future<Waypoint> create(WaypointInput input) async {
    if (failWrite) {
      throw const WaypointException('Test save failed; data preserved');
    }
    final value = _record(
      (++sequence).toRadixString(16).padLeft(32, '0'),
      input,
    );
    records[value.id] = value;
    return value;
  }

  @override
  Future<Waypoint> update(String id, WaypointInput input) async {
    if (failWrite) {
      throw const WaypointException('Test save failed; data preserved');
    }
    return records[id] = _record(id, input, previous: records[id]!);
  }

  @override
  Future<void> delete(String id) async {
    deletions++;
    records.remove(id);
  }

  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late MemoryWaypoints repository;
  late WaypointController controller;
  void testWidgets(
    String description,
    Future<void> Function(WidgetTester) body,
  ) {
    ft.testWidgets(description, (tester) async {
      // Construct queued futures in the widget test's fake-async zone, not the
      // outer setUp zone. No native I/O or real-clock delays in these UI tests.
      repository = MemoryWaypoints();
      controller = WaypointController(open: () async => repository);
      await controller.load();
      await body(tester);
    });
  }

  // MapScreen does not own the session; LibraryHome does. These tests own it.
  Future<void> showMap(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(
          waypoints: controller,
          loadProvider: () async => TrackingProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> cleanup(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    controller.dispose();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Save waypoint'));
    await tester.tap(find.text('Save waypoint'));
    await tester.pumpAndSettle();
  }

  MapController camera(WidgetTester tester) =>
      MapController.of(tester.element(find.byType(TileLayer)));
  Future<Waypoint> add(
    String name, {
    double latitude = -1.044,
    double longitude = 37.055,
  }) => controller.save(
    WaypointInput(name: name, latitude: latitude, longitude: longitude),
  );

  testWidgets(
    'new uses actual panned/rotated map center, saves numeric coordinates and geographic marker',
    (tester) async {
      await showMap(tester);
      final map = camera(tester);
      map.move(const LatLng(-1.045, 37.056), 16.5);
      map.rotate(31);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Waypoints'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('New waypoint'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('waypoint-latitude')))
            .controller!
            .text,
        '-1.045',
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('waypoint-longitude')))
            .controller!
            .text,
        '37.056',
      );
      await tester.enterText(
        find.byKey(const Key('waypoint-name')),
        '  Meeting   tree  ',
      );
      await tester.enterText(
        find.byKey(const Key('waypoint-latitude')),
        '-1.044',
      );
      await tester.enterText(
        find.byKey(const Key('waypoint-longitude')),
        '37.055',
      );
      await tester.enterText(
        find.byKey(const Key('waypoint-notes')),
        'North side',
      );
      await save(tester);
      expect(
        find.byType(WaypointEditorScreen),
        findsNothing,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join(' | '),
      );
      final waypoint = repository.records.values.single;
      expect(waypoint.name, 'Meeting tree');
      expect(waypoint.notes, 'North side');
      expect(map.camera.center.latitude, -1.044);
      expect(map.camera.center.longitude, 37.055);
      expect(map.camera.rotation, 31);
      final layer = tester.widget<MarkerLayer>(find.byType(MarkerLayer));
      expect(layer.rotate, isTrue);
      expect(layer.markers.single.point, const LatLng(-1.044, 37.055));
      expect(layer.markers.single.width, 48);
      expect(layer.markers.single.alignment, Alignment.center);
      final marker = find.byTooltip('Waypoint: Meeting tree');
      final centeredPixel = tester.getCenter(marker);
      map.move(const LatLng(-1.045, 37.056), 16.25);
      map.rotate(70);
      await tester.pumpAndSettle();
      expect(
        (tester.getCenter(marker) - centeredPixel).distance,
        greaterThan(1),
      );
      expect(
        tester
            .widget<MarkerLayer>(find.byType(MarkerLayer))
            .markers
            .single
            .point,
        const LatLng(-1.044, 37.055),
      );
      map.move(const LatLng(-1.044, 37.055), 16.5);
      await tester.pumpAndSettle();
      expect((tester.getCenter(marker) - centeredPixel).distance, lessThan(1));
      await tester.tap(find.byTooltip('Waypoint: Meeting tree'));
      await tester.pumpAndSettle();
      expect(find.text('Waypoint details'), findsOneWidget);
      expect(find.text('North side'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await cleanup(tester);
    },
  );

  testWidgets(
    'case-insensitive FIND recenters within bounds; outside coverage stays honest',
    (tester) async {
      final inside = await add('Thika Meeting');
      await add('Elsewhere', latitude: 2, longitude: 3);
      await showMap(tester);
      final map = camera(tester);
      final before = map.camera.center;
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.length,
        1,
      );
      await tester.tap(find.byTooltip('Waypoints'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('waypoint-search')),
        'ELSEwhere',
      );
      await tester.pump();
      expect(find.text('Thika Meeting'), findsNothing);
      await tester.tap(find.byTooltip('Find Elsewhere'));
      await tester.pumpAndSettle();
      expect(find.text(outsideWaypointCoverage), findsOneWidget);
      expect(map.camera.center, before);
      await tester.enterText(find.byKey(const Key('waypoint-search')), 'tHIKA');
      await tester.pump();
      expect(find.text('Elsewhere'), findsNothing);
      await tester.tap(find.byTooltip('Find Thika Meeting'));
      await tester.pumpAndSettle();
      expect(map.camera.center, LatLng(inside.latitude, inside.longitude));
      expect(map.camera.zoom, inInclusiveRange(14, 17));
      await cleanup(tester);
    },
  );

  testWidgets(
    'edit keeps identity; cancel and confirm deletion target only selected duplicate ID',
    (tester) async {
      final first = await add('Duplicate');
      final second = await add(
        'Duplicate',
        latitude: -1.045,
        longitude: 37.056,
      );
      await showMap(tester);
      await tester.tap(find.byTooltip('Waypoints'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('waypoint-row-${first.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit waypoint'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('waypoint-name')),
        'Discarded edit',
      );
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.records[first.id]!.name, first.name);
      expect(repository.records[first.id]!.modifiedAt, first.modifiedAt);
      await tester.tap(find.text('Edit waypoint'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('waypoint-name')), 'Edited');
      await tester.enterText(
        find.byKey(const Key('waypoint-longitude')),
        '37.057',
      );
      await tester.enterText(
        find.byKey(const Key('waypoint-notes')),
        'Edited note',
      );
      await save(tester);
      expect(repository.records[first.id]!.createdAt, first.createdAt);
      expect(repository.records[first.id]!.name, 'Edited');
      expect(repository.records[first.id]!.longitude, 37.057);
      expect(repository.records[second.id]!.name, 'Duplicate');
      await tester.tap(find.text('Delete waypoint'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(repository.deletions, 0);
      expect(repository.records.length, 2);
      await tester.tap(find.text('Delete waypoint'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(repository.deletions, 1);
      expect(repository.records.keys, [second.id]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.single.key,
        ValueKey('waypoint-marker-${second.id}'),
      );
      await cleanup(tester);
    },
  );

  testWidgets(
    'cancelled creation changes nothing; validation and failed-save retry retain form/map',
    (tester) async {
      await showMap(tester);
      await tester.tap(find.byTooltip('Waypoints'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('New waypoint'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('waypoint-name')),
        'Not saved',
      );
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.records, isEmpty);
      await tester.tap(find.byTooltip('New waypoint'));
      await tester.pumpAndSettle();
      await save(tester);
      expect(find.text('Enter a waypoint name.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('waypoint-name')),
        'Retry point',
      );
      await tester.enterText(find.byKey(const Key('waypoint-latitude')), 'NaN');
      await save(tester);
      expect(repository.records, isEmpty);
      expect(find.textContaining('Enter a finite number'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('waypoint-latitude')),
        '-1.044',
      );
      repository.failWrite = true;
      await save(tester);
      expect(find.text('Test save failed; data preserved'), findsOneWidget);
      expect(repository.records, isEmpty);
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('waypoint-name')))
            .controller!
            .text,
        'Retry point',
      );
      repository.failWrite = false;
      await save(tester);
      expect(repository.records.values.single.name, 'Retry point');
      expect(find.byType(FlutterMap), findsOneWidget);
      await cleanup(tester);
    },
  );

  testWidgets(
    'creation outside map is saved without fabricated coverage or visible marker',
    (tester) async {
      await showMap(tester);
      await tester.tap(find.byTooltip('Waypoints'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('New waypoint'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('waypoint-name')),
        'Outside point',
      );
      await tester.enterText(
        find.byKey(const Key('waypoint-longitude')),
        '100',
      );
      await save(tester);
      expect(repository.records.values.single.longitude, 100);
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers,
        isEmpty,
      );
      expect(find.text(outsideWaypointCoverage), findsOneWidget);
      await cleanup(tester);
    },
  );

  testWidgets(
    'loading failure is recoverable while the current map stays available',
    (tester) async {
      repository.failRead = true;
      await controller.load();
      await showMap(tester);
      expect(find.byType(FlutterMap), findsOneWidget);
      await tester.tap(find.byTooltip('Waypoints'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Test database unavailable'), findsOneWidget);
      repository.failRead = false;
      await tester.tap(find.text('Retry waypoints'));
      await tester.pumpAndSettle();
      expect(controller.error, isNull);
      expect(find.textContaining('Test database unavailable'), findsNothing);
      await cleanup(tester);
    },
  );

  testWidgets(
    'same waypoint session survives keyed map switches and active import deletion',
    (tester) async {
      final saved = await add('Persistent across maps');
      const thika = MapRecord(
        id: 'thika',
        hash: 'one',
        bytes: 1,
        bundled: true,
        info: MapInfo(
          format: 'png',
          west: 37.04403,
          south: -1.05126,
          east: 37.06470,
          north: -1.03553,
          minZoom: 14,
          maxZoom: 17,
          name: 'Thika test',
          zoom: 16,
        ),
      );
      final imported = MapRecord(
        id: 'a' * 64,
        hash: 'a' * 64,
        bytes: 1,
        info: thika.info,
      );
      final library = WidgetLibrary([thika, imported])
        ..selectedId = imported.id;
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryHome(
            createLibrary: () async => library,
            createWaypoints: () => controller,
            openMap: (_, record) async => (record, TrackingProvider()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Map library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View map'));
      await tester.pumpAndSettle(); // imported -> Thika
      expect(controller.byId(saved.id), isNotNull);
      await tester.tap(find.byTooltip('Map library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View map'));
      await tester.pumpAndSettle(); // Thika -> imported
      await tester.tap(find.byTooltip('Map library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(library.selectedId, 'thika');
      expect(controller.byId(saved.id), isNotNull);
      expect(repository.records.keys, [saved.id]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MarkerLayer>(find.byType(MarkerLayer))
            .markers
            .single
            .point,
        LatLng(saved.latitude, saved.longitude),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle(); // Home owns disposal.
    },
  );
}
