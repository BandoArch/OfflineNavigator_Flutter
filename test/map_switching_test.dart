import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/map_storage/map_library.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';
import 'package:offline_navigator/features/map_viewing/library_home.dart';
import 'package:offline_navigator/features/map_viewing/map_screen.dart';

class TrackingProvider extends TileProvider implements MbTilesTileProvider {
  int disposals = 0;
  @override
  void dispose() {
    disposals++;
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      MemoryImage(TileProvider.transparentImage);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// No platform/native I/O in widget tests. Real persistence is tested separately.
class WidgetLibrary extends MapLibrary {
  WidgetLibrary(List<MapRecord> records)
    : catalog = List.of(records),
      super(Directory('build/unused-widget-library'));
  final List<MapRecord> catalog;
  bool failPersistence = false;
  void Function(String)? beforeRemove;
  @override
  List<MapRecord> get maps => List.unmodifiable(catalog);
  @override
  MapRecord get selected => catalog.firstWhere((m) => m.id == selectedId);
  @override
  Future<void> select(String id) async {
    if (failPersistence) {
      throw const MapFailure(MapFailureCode.io, 'Cannot persist selection');
    }
    selectedId = id;
  }

  @override
  Future<void> remove(String id) async {
    beforeRemove?.call(id);
    if (selectedId == id) throw StateError('active map not released');
    catalog.removeWhere((m) => m.id == id);
  }
}

void main() {
  const info = MapInfo(
    name: 'Protected local map',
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
  );
  const secondInfo = MapInfo(
    name: 'Other local map',
    format: 'png',
    west: -22.5,
    south: -21.94304553,
    east: 22.5,
    north: 21.94304553,
    minZoom: 4,
    maxZoom: 6,
    longitude: 2,
    latitude: 1,
    zoom: 6,
  );
  const first = MapRecord(
    id: 'thika',
    info: info,
    bytes: 1,
    hash: 'one',
    bundled: true,
  );
  const second = MapRecord(
    id: 'synthetic',
    info: secondInfo,
    bytes: 1,
    hash: 'two',
    bundled: true,
  );
  final imported = MapRecord(
    id: 'a' * 64,
    info: secondInfo,
    bytes: 1,
    hash: 'a' * 64,
  );

  testWidgets(
    'keyed switch resets camera and disposes once; open/save failures retain working map',
    (tester) async {
      final library = WidgetLibrary([first, second]);
      final providers = <TrackingProvider>[];
      bool fail = false;
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryHome(
            createLibrary: () async => library,
            openMap: (_, record) async {
              if (fail) {
                throw const MapFailure(
                  MapFailureCode.io,
                  'Cannot open candidate',
                );
              }
              final provider = TrackingProvider();
              providers.add(provider);
              return (record, provider);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final oldKey = tester.widget<MapScreen>(find.byType(MapScreen)).key;
      await tester.tap(find.byTooltip('Map library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View map'));
      await tester.pumpAndSettle();
      expect(library.selectedId, 'synthetic');
      expect(
        tester.widget<MapScreen>(find.byType(MapScreen)).key,
        isNot(oldKey),
      );
      expect(providers.first.disposals, 1);
      expect(providers.last.disposals, 0);
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.initialZoom, 6);
      expect(map.options.initialCenter.latitude, 1);
      expect(map.options.initialCenter.longitude, 2);
      final activeProvider = providers.last;
      fail = true;
      await tester.tap(find.byTooltip('Map library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View map'));
      await tester.pumpAndSettle();
      expect(find.text('Cannot open candidate'), findsOneWidget);
      expect(library.selectedId, 'synthetic');
      expect(activeProvider.disposals, 0);
      fail = false;
      library.failPersistence = true;
      await tester.tap(find.text('View map'));
      await tester.pumpAndSettle();
      expect(find.text('Cannot persist selection'), findsOneWidget);
      expect(library.selectedId, 'synthetic');
      expect(activeProvider.disposals, 0);
      expect(providers.last.disposals, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(activeProvider.disposals, 1);
    },
  );

  testWidgets(
    'active import is switched away and provider closed before confirmed deletion',
    (tester) async {
      final library = WidgetLibrary([first, imported])
        ..selectedId = imported.id;
      final providers = <TrackingProvider>[];
      library.beforeRemove = (id) {
        expect(id, imported.id);
        expect(library.selectedId, 'thika');
        expect(providers.first.disposals, 1);
      };
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryHome(
            createLibrary: () async => library,
            openMap: (_, record) async {
              final provider = TrackingProvider();
              providers.add(provider);
              return (record, provider);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Map library'));
      await tester.pumpAndSettle();
      expect(
        find.text('Delete'),
        findsOneWidget,
      ); // protected bundle has no delete action
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(library.maps.single.id, 'thika');
      expect(providers.first.disposals, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(providers.last.disposals, 1);
    },
  );

  testWidgets('unavailable saved import restores bundled Thika with notice', (
    tester,
  ) async {
    final library = WidgetLibrary([first, imported])..selectedId = imported.id;
    final provider = TrackingProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryHome(
          createLibrary: () async => library,
          openMap: (_, record) async {
            if (record.id == imported.id) {
              throw const MapFailure(MapFailureCode.io, 'Missing imported map');
            }
            return (record, provider);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(library.selectedId, 'thika');
    expect(find.textContaining('Restored bundled Thika'), findsOneWidget);
    expect(
      tester.widget<MapScreen>(find.byType(MapScreen)).record!.id,
      'thika',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(provider.disposals, 1);
  });
}
