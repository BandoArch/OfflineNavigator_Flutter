import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/location/location_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_repository.dart';

import 'location_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('foreground fixes never alter real waypoint SQLite bytes or bundled MBTiles; no history sidecar', () async {
    final root = Directory('build/a006-tests')..createSync(recursive: true);
    final directory = root.createTempSync('location-isolation-');
    final database = File('${directory.path}/waypoints.sqlite');
    final repository = await WaypointRepository.open(database.path);
    final fake = FakeLocationProvider();
    final session = LocationController(provider: fake, now: () => fake.now);
    Future<String> hash(File file) async =>
        (await sha256.bind(file.openRead()).first).toString();
    final thika = File('assets/maps/thika_demo.mbtiles');
    final synthetic = File('assets/maps/synthetic_test.mbtiles');
    try {
      final original = await repository.create(
        WaypointInput(
          name: 'Independent stored point',
          latitude: -1.045,
          longitude: 37.056,
          notes: 'Not device history',
        ),
      );
      final before = await hash(database);
      final mapHashes = [await hash(thika), await hash(synthetic)];
      await session.enable();
      for (var index = 0; index < 50; index++) {
        fake.now = fake.now.add(const Duration(seconds: 5));
        fake.emit(fake.point(latitude: -1.044 + index * .000001));
      }
      session.setForeground(false);
      session.setForeground(true);
      await session.enable(recenter: false);
      fake.emit(fake.point());
      session.stop();
      expect(await hash(database), before);
      final saved = (await repository.list()).single;
      expect(saved.id, original.id);
      expect(saved.modifiedAt, original.modifiedAt);
      expect(saved.latitude, original.latitude);
      expect(await hash(thika), mapHashes[0]);
      expect(await hash(synthetic), mapHashes[1]);
      expect(
        directory.listSync().map(
          (file) => file.path.split(Platform.pathSeparator).last,
        ),
        ['waypoints.sqlite'],
      );
    } finally {
      session.dispose();
      fake.close();
      await repository.close();
      directory.deleteSync(recursive: true);
    }
  });
}
