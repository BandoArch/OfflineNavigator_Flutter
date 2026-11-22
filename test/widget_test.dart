import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/map_viewing/map_screen.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';

class FakeProvider implements MbTilesTileProvider {
  bool closed = false;
  @override
  void dispose() => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('failed local initialization is visible and retryable', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(
          loadProvider: () async {
            attempts++;
            throw const FormatException('damaged fixture');
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Could not open the local map'), findsOneWidget);
    expect(find.textContaining('damaged fixture'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(attempts, 2);
  });

  testWidgets('loaded state identifies synthetic tiles and no GPS', (
    tester,
  ) async {
    final provider = FakeProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(
          syntheticDemo: true,
          loadProvider: () async => provider,
          mapBuilder: (_) => const Center(child: Text('map test surface')),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Offline Navigator'), findsOneWidget);
    expect(find.text('Local MBTiles loaded'), findsOneWidget);
    expect(
      find.textContaining('not a real map or GPS position'),
      findsOneWidget,
    );
    expect(find.text('map test surface'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(provider.closed, isTrue);
  });

  testWidgets(
    'real map has permanent attribution and limited coverage notice',
    (tester) async {
      final provider = FakeProvider();
      await tester.pumpWidget(
        MaterialApp(
          home: MapScreen(
            loadProvider: () async => provider,
            mapBuilder: (_) => const SizedBox(),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('© OpenStreetMap contributors'),
        findsOneWidget,
      );
      expect(
        find.textContaining('https://www.openstreetmap.org/copyright'),
        findsOneWidget,
      );
      expect(find.textContaining('Thika extract only'), findsOneWidget);
      expect(find.textContaining('SYNTHETIC TEST DATA'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(provider.closed, isTrue);
    },
  );

  testWidgets('long imported names cannot hide active attribution', (
    tester,
  ) async {
    final provider = FakeProvider();
    await tester.pumpWidget(
      MaterialApp(
        home: MapScreen(
          record: MapRecord(
            id: 'test',
            hash: 'test',
            bytes: 1,
            info: MapInfo(
              name: 'x' * 4096,
              format: 'png',
              west: 0,
              south: 0,
              east: 1,
              north: 1,
              minZoom: 4,
              maxZoom: 6,
              attribution: 'Visible package attribution',
            ),
          ),
          loadProvider: () async => provider,
          mapBuilder: (_) => const SizedBox(),
        ),
      ),
    );
    await tester.pump();
    final attribution = find.text('Visible package attribution');
    expect(attribution, findsOneWidget);
    expect(tester.getTopLeft(attribution).dy, lessThan(600));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(provider.closed, isTrue);
  });

  test('Thika camera agrees with real package metadata', () {
    expect(ThikaCoverage.bounds.contains(ThikaCoverage.center), isTrue);
    expect(ThikaCoverage.center.latitude, -1.043395);
    expect(ThikaCoverage.center.longitude, 37.054365);
    expect(ThikaCoverage.bounds.west, 37.04403);
    expect(ThikaCoverage.bounds.north, -1.03553);
    expect(ThikaCoverage.minZoom, 14);
    expect(ThikaCoverage.initialZoom, 16);
    expect(ThikaCoverage.maxZoom, 17);
  });

  test('initial camera and metadata coverage agree', () {
    expect(DemoCoverage.center.latitude, 0);
    expect(DemoCoverage.center.longitude, 0);
    expect(DemoCoverage.bounds.contains(DemoCoverage.center), isTrue);
    expect(DemoCoverage.minZoom, 4);
    expect(DemoCoverage.initialZoom, 5);
    expect(DemoCoverage.maxZoom, 6);
  });
}
