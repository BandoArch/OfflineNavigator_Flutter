import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/map_viewing/map_screen.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup_screen.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup_documents.dart';
import 'package:offline_navigator/features/waypoints/waypoint_controller.dart';
import 'package:offline_navigator/features/waypoints/waypoint_screens.dart';

import 'map_switching_test.dart' show TrackingProvider;
import 'waypoint_backup_documents_test.dart'
    show BackupMemoryRepository, FakeBackupDocuments;
import 'waypoint_backup_test.dart' show backupPoint, backupTime;

/// UI uses a synchronous-data transfer fake. Real bounded stream/worker codec
/// paths are covered by ordinary async tests, not the widget fake-async clock.
class WidgetBackupTransfer extends WaypointBackupTransfer {
  WidgetBackupTransfer(WaypointController controller, this.fake)
    : super(controller, fake);
  final FakeBackupDocuments fake;
  @override
  Future<WaypointRestorePlan?> preview() async {
    try {
      if (await fake.pick() == null) return null;
      return await controller.previewRestore(
        WaypointBackup.decode(fake.inputBytes!),
      );
    } finally {
      await fake.cleanup();
    }
  }

  @override
  Future<WaypointBackupExport?> export({DateTime? now}) async {
    final bytes = await controller.exportBackup(now ?? backupTime);
    final backup = WaypointBackup.decode(bytes);
    return await fake.save('synthetic-backup.json', bytes)
        ? WaypointBackupExport(backup.waypoints.length, bytes.length)
        : null;
  }
}

void main() {
  Future<(BackupMemoryRepository, WaypointController, FakeBackupDocuments)>
  show(WidgetTester tester, {bool list = false}) async {
    tester.view.physicalSize = const Size(411, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = BackupMemoryRepository();
    final controller = WaypointController(open: () async => repository);
    final documents = FakeBackupDocuments();
    final transfer = WidgetBackupTransfer(controller, documents);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: list
            ? WaypointListScreen(
                controller: controller,
                center: const LatLng(-1.044, 37.055),
                covers: (_) => true,
                backupTransfer: transfer,
              )
            : WaypointBackupScreen(controller: controller, transfer: transfer),
      ),
    );
    await tester.pumpAndSettle();
    return (repository, controller, documents);
  }

  Future<void> dispose(
    WidgetTester tester,
    WaypointController controller,
  ) async {
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    await tester.pumpAndSettle();
  }

  Future<void> preview(
    WidgetTester tester,
    FakeBackupDocuments documents,
  ) async {
    final cleanups = documents.cleanups;
    documents.use(WaypointBackup.encode([backupPoint(1)], backupTime));
    await tester.tap(find.text('Import waypoint backup'));
    await tester.pumpAndSettle();
    expect(documents.cleanups, cleanups + 1);
  }

  testWidgets(
    'waypoint list exposes backups; preview/cancel then confirmed restore refreshes list',
    (tester) async {
      final (repository, controller, documents) = await show(
        tester,
        list: true,
      );
      await tester.tap(find.byTooltip('Waypoint backups'));
      await tester.pumpAndSettle();
      expect(find.text('Waypoint backups'), findsOneWidget);
      await preview(tester, documents);
      expect(find.textContaining('New: 1'), findsOneWidget);
      expect(repository.restores, 0);
      expect(controller.items, isEmpty);
      await tester.tap(find.text('Review and restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.restores, 0);
      await tester.tap(find.text('Review and restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore now'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Restored 1; skipped 0'), findsOneWidget);
      expect(controller.items.single.id, backupPoint(1).id);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(backupPoint(1).name), findsOneWidget);
      await dispose(tester, controller);
    },
  );
  testWidgets(
    'restore conflicts visible and kept; repeated preview shows identical skip counts',
    (tester) async {
      final (repository, controller, documents) = await show(tester);
      repository.records[backupPoint(1).id] = backupPoint(
        1,
        name: 'Saved version',
      );
      await controller.load();
      await preview(tester, documents);
      expect(find.textContaining('Conflicts (keep saved): 1'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Saved: Saved version'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Saved: Saved version'), findsOneWidget);
      await tester.tap(find.text('Review and restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore now'));
      await tester.pumpAndSettle();
      expect(controller.items.single.name, 'Saved version');
      expect(repository.records.length, 1);
      await tester.ensureVisible(find.text('Import waypoint backup'));
      await tester.pumpAndSettle();
      repository.records[backupPoint(1).id] = backupPoint(1);
      await preview(tester, documents);
      expect(find.textContaining('Identical (skip): 1'), findsOneWidget);
      await dispose(tester, controller);
    },
  );
  testWidgets(
    'privacy consent cancellation does not retrieve or write saved data',
    (tester) async {
      final (repository, controller, documents) = await show(tester);
      await tester.tap(find.text('Export waypoints'));
      await tester.pumpAndSettle();
      expect(find.text('Export saved locations?'), findsOneWidget);
      expect(find.textContaining('not encrypted'), findsWidgets);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.exports, 0);
      expect(documents.saves, 0);
      await dispose(tester, controller);
    },
  );
  testWidgets(
    'export UI reports completion only after save and distinguishes cancel/error',
    (tester) async {
      final (_, controller, documents) = await show(tester);
      documents.saveGate = Completer<bool>();
      await tester.tap(find.text('Export waypoints'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose destination'));
      await tester.pump();
      expect(documents.saves, 1);
      expect(find.textContaining('Exported 0'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Export waypoints'),
            )
            .onPressed,
        isNull,
      );
      documents.saveGate!.complete(true);
      await tester.pumpAndSettle();
      expect(find.textContaining('Exported 0 waypoints'), findsOneWidget);
      await dispose(tester, controller);
    },
  );
  testWidgets(
    'picker cancellation and malformed backup show safe messages without mutation',
    (tester) async {
      final (repository, controller, documents) = await show(tester);
      await tester.tap(find.text('Import waypoint backup'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Restore selection canceled'), findsOneWidget);
      documents.use([123]);
      await tester.tap(find.text('Import waypoint backup'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Malformed JSON'), findsOneWidget);
      expect(repository.restores, 0);
      expect(controller.items, isEmpty);
      await dispose(tester, controller);
    },
  );
  testWidgets(
    'failed restore preserves items and offers a fresh preview, never false success',
    (tester) async {
      final (repository, controller, documents) = await show(tester);
      await preview(tester, documents);
      repository.failWrite = true;
      await tester.tap(find.text('Review and restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore now'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Synthetic write failure'), findsOneWidget);
      expect(find.textContaining('Restored 1'), findsNothing);
      expect(find.text('Review and restore'), findsNothing);
      expect(controller.items, isEmpty);
      await dispose(tester, controller);
    },
  );
  testWidgets(
    'committed restore refreshes geographic map markers without camera movement',
    (tester) async {
      final repository = BackupMemoryRepository();
      final controller = WaypointController(open: () async => repository);
      await controller.load();
      await tester.pumpWidget(
        MaterialApp(
          home: MapScreen(
            waypoints: controller,
            loadProvider: () async => TrackingProvider(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final camera = MapController.of(tester.element(find.byType(TileLayer)));
      final before = camera.camera.center;
      final backup = WaypointBackup.decode(
        WaypointBackup.encode([backupPoint(1)], backupTime),
      );
      await controller.restore(await controller.previewRestore(backup));
      await tester.pumpAndSettle();
      final layer = tester.widget<MarkerLayer>(find.byType(MarkerLayer));
      expect(
        layer.markers.single.point,
        LatLng(backupPoint(1).latitude, backupPoint(1).longitude),
      );
      expect(camera.camera.center, before);
      expect(
        find.byTooltip('Waypoint: ${backupPoint(1).name}'),
        findsOneWidget,
      );
      await dispose(tester, controller);
    },
  );
}
