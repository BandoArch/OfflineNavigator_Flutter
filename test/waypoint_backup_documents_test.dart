import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/waypoints/waypoint.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup.dart';
import 'package:offline_navigator/features/waypoints/waypoint_backup_documents.dart';
import 'package:offline_navigator/features/waypoints/waypoint_controller.dart';

import 'document_picker_test.dart' show PickedDocument;
import 'waypoint_backup_test.dart' show backupPoint, backupTime, invalidBackup;
import 'waypoint_widgets_test.dart' show MemoryWaypoints;

class BackupMemoryRepository extends MemoryWaypoints {
  int exports = 0, previews = 0, restores = 0;
  @override
  Future<Uint8List> exportBackup(DateTime time) async {
    exports++;
    if (failRead) throw const WaypointException('Synthetic read failure');
    return WaypointBackup.encode(records.values, time);
  }

  @override
  Future<WaypointRestorePlan> previewRestore(WaypointBackup backup) async {
    previews++;
    return WaypointRestorePlan.compare(
      backup,
      savedCount: records.length,
      lookup: (id) => records[id],
    );
  }

  @override
  Future<WaypointRestoreResult> restore(WaypointRestorePlan expected) async {
    restores++;
    if (failWrite) {
      throw const WaypointException(
        'Synthetic write failure; no data was changed.',
      );
    }
    final plan = await previewRestore(expected.backup);
    if (plan.signature != expected.signature || !plan.fits) {
      throw const WaypointException('Preview again.');
    }
    for (final point in plan.additions) {
      records[point.id] = point;
    }
    return WaypointRestoreResult(
      plan.additions.length,
      plan.identical,
      plan.conflicts.length,
      records.values.toList(),
    );
  }
}

class FakeBackupDocuments implements WaypointBackupDocuments {
  WaypointBackupSource? source;
  bool saveResult = true, failSave = false, failPick = false;
  Uint8List? saved;
  String? name;
  int saves = 0, picks = 0, cleanups = 0;
  List<int>? inputBytes;
  Completer<bool>? saveGate;
  Completer<void> cleaned = Completer<void>(), saveStarted = Completer<void>();
  @override
  Future<bool> save(String suggestedName, Uint8List bytes) async {
    saves++;
    name = suggestedName;
    saved = bytes;
    if (!saveStarted.isCompleted) saveStarted.complete();
    if (failSave) throw StateError('PRIVATE provider payload must not surface');
    return saveGate == null ? saveResult : await saveGate!.future;
  }

  @override
  Future<WaypointBackupSource?> pick() async {
    picks++;
    if (failPick) throw StateError('PRIVATE provider payload must not surface');
    return source;
  }

  @override
  Future<void> cleanup() async {
    cleanups++;
    if (!cleaned.isCompleted) cleaned.complete();
  }

  void use(List<int> bytes, {int? advertisedSize}) {
    inputBytes = bytes;
    cleaned = Completer<void>();
    source = WaypointBackupSource(
      size: advertisedSize,
      open: () => Stream.fromIterable([
        bytes.sublist(0, bytes.length ~/ 2),
        bytes.sublist(bytes.length ~/ 2),
      ]),
    );
  }
}

class BackupPicker extends FilePickerPlatform {
  PlatformFile? document;
  Uri? destination = Uri.parse('content://synthetic/document/export');
  bool failSave = false, cleared = false;
  Uint8List? bytes;
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.custom);
    expect(allowedExtensions, ['json']);
    return document;
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(fileName, endsWith('.json'));
    expect(mimeType, 'application/json');
    this.bytes = bytes;
    if (failSave) throw StateError('Synthetic output failure');
    return destination;
  }

  @override
  Future<void> clearTemporaryFiles() async {
    cleared = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BackupMemoryRepository repository;
  late WaypointController controller;
  late FakeBackupDocuments documents;
  late WaypointBackupTransfer transfer;
  setUp(() async {
    repository = BackupMemoryRepository();
    controller = WaypointController(open: () async => repository);
    await controller.load();
    documents = FakeBackupDocuments();
    transfer = WaypointBackupTransfer(controller, documents);
  });
  tearDown(() {
    controller.dispose();
  });

  test('zero export and provider completion/cancel, snapshot has only documented fields', () async {
    final result = await transfer.export(now: backupTime);
    expect(result!.count, 0);
    expect(result.bytes, documents.saved!.length);
    expect(WaypointBackup.decode(documents.saved!).waypoints, isEmpty);
    expect(
      documents.name,
      'offline-navigator-waypoints-20260102T030405678Z.json',
    );
    documents.saveResult = false;
    expect(await transfer.export(now: backupTime), isNull);
    expect(repository.records, isEmpty);
  });
  test('success is withheld until save future completes; failures redact provider text', () async {
    repository.records[backupPoint(1).id] = backupPoint(1);
    documents.saveGate = Completer<bool>();
    var completed = false;
    final future = transfer.export(now: backupTime).then((r) {
      completed = true;
      return r;
    });
    await documents.saveStarted.future;
    expect(completed, isFalse);
    documents.saveGate!.complete(true);
    expect((await future)!.count, 1);
    documents.failSave = true;
    await expectLater(
      transfer.export(),
      throwsA(
        isA<WaypointException>().having(
          (e) => e.message,
          'safe message',
          isNot(contains('PRIVATE')),
        ),
      ),
    );
    expect(repository.records.length, 1);
  });
  test('export repository failure never opens a destination', () async {
    repository.failRead = true;
    await expectLater(transfer.export(), invalidBackup);
    expect(documents.saves, 0);
  });
  test(
    'picker cancellation leaves state intact and cleans temporary cache',
    () async {
      expect(await transfer.preview(), isNull);
      expect(documents.cleanups, 1);
      expect(repository.previews, 0);
      expect(repository.restores, 0);
      expect(controller.items, isEmpty);
    },
  );
  test('complete bounded streamed parse/preview has no mutation until confirmed separately', () async {
    documents.use(
      WaypointBackup.encode([backupPoint(1), backupPoint(2)], backupTime),
    );
    final plan = await transfer.preview();
    expect(plan!.additions.length, 2);
    expect(repository.records, isEmpty);
    expect(repository.restores, 0);
    expect(documents.cleanups, 1);
    await controller.restore(plan);
    expect(controller.items.length, 2);
  });
  test('malformed selected input preserves all existing records and never calls repository preview/write', () async {
    repository.records[backupPoint(1).id] = backupPoint(1);
    await controller.load();
    documents.use([123]);
    await expectLater(transfer.preview(), invalidBackup);
    expect(repository.previews, 0);
    expect(repository.restores, 0);
    expect(controller.items.single.id, backupPoint(1).id);
    expect(documents.cleanups, 1);
  });
  test('advertised oversize rejected before open; dishonest size bounded while reading and cancels stream', () async {
    var opened = false;
    documents.source = WaypointBackupSource(
      size: WaypointBackup.maxBytes + 1,
      open: () {
        opened = true;
        return const Stream.empty();
      },
    );
    await expectLater(transfer.preview(), invalidBackup);
    expect(opened, isFalse);
    var canceled = false;
    final stream = StreamController<List<int>>(
      onCancel: () {
        canceled = true;
      },
    );
    documents.source = WaypointBackupSource(size: 1, open: () => stream.stream);
    final future = transfer.preview();
    stream.add(Uint8List(WaypointBackup.maxBytes));
    stream.add([1]);
    await expectLater(future, invalidBackup);
    expect(canceled, isTrue);
    expect(repository.previews, 0);
    await stream.close();
  });
  test(
    'input picker/open/stream failures are safe and preserve existing data',
    () async {
      for (var kind = 0; kind < 3; kind++) {
        documents.failPick = kind == 0;
        documents.source = WaypointBackupSource(
          open: () {
            if (kind == 1) throw StateError('PRIVATE open payload');
            return Stream.error(StateError('PRIVATE stream payload'));
          },
        );
        await expectLater(
          transfer.preview(),
          throwsA(
            isA<WaypointException>().having(
              (e) => e.message,
              'safe message',
              isNot(contains('PRIVATE')),
            ),
          ),
        );
      }
      expect(repository.restores, 0);
      expect(documents.cleanups, 3);
    },
  );

  test(
    'stalled or over-budget reads cancel without preview/mutation',
    () async {
      var canceled = false;
      final stream = StreamController<List<int>>(
        onCancel: () {
          canceled = true;
        },
      );
      documents.source = WaypointBackupSource(open: () => stream.stream);
      final bounded = WaypointBackupTransfer(
        controller,
        documents,
        idleTimeout: const Duration(milliseconds: 10),
      );
      await expectLater(bounded.preview(), invalidBackup);
      expect(canceled, isTrue);
      expect(repository.previews, 0);
      await stream.close();
      documents.use(WaypointBackup.encode([], backupTime));
      final exhausted = WaypointBackupTransfer(
        controller,
        documents,
        readBudget: Duration.zero,
      );
      await expectLater(exhausted.preview(), invalidBackup);
      expect(repository.previews, 0);
      expect(repository.restores, 0);
    },
  );

  group('installed picker API adapter contract', () {
    late FilePickerPlatform previous;
    late BackupPicker picker;
    late AndroidWaypointBackupDocuments adapter;
    setUp(() {
      previous = FilePickerPlatform.instance;
      picker = BackupPicker();
      FilePickerPlatform.instance = picker;
      adapter = AndroidWaypointBackupDocuments();
    });
    tearDown(() {
      FilePickerPlatform.instance = previous;
    });
    test('save uses bounded in-memory bytes and opaque completion, not URI-as-path writes', () async {
      final bytes = WaypointBackup.encode([], backupTime);
      expect(await adapter.save('backup.json', bytes), isTrue);
      expect(picker.bytes, bytes);
      picker.destination = Uri.parse('/document/opaque-provider-id');
      expect(await adapter.save('backup.json', bytes), isTrue);
      picker.destination = null;
      expect(await adapter.save('backup.json', bytes), isFalse);
      picker.failSave = true;
      await expectLater(adapter.save('backup.json', bytes), throwsStateError);
      await expectLater(
        adapter.save('backup.json', Uint8List(WaypointBackup.maxBytes + 1)),
        invalidBackup,
      );
    });
    test('pick streams cached file, cancellation and direct content URI refusal; cleanup', () async {
      expect(await adapter.pick(), isNull);
      picker.document = PickedDocument(
        Uri.file('/synthetic/cache/backup.json'),
        'backup.json',
      );
      final source = await adapter.pick();
      expect(source!.size, 3);
      expect(await source.open().expand((b) => b).toList(), [1, 2, 3]);
      picker.document = PickedDocument(
        Uri.parse('content://synthetic/document/input'),
        'backup.json',
      );
      await expectLater(adapter.pick(), invalidBackup);
      await adapter.cleanup();
      expect(picker.cleared, isTrue);
    });
  });
}
