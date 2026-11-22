import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_navigator/features/map_storage/android_document_import.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';

base class PickedDocument extends PlatformFile {
  PickedDocument(this.uri, this.name);
  @override
  final Uri uri;
  @override
  final String name;
  @override
  Never get xFile => throw UnsupportedError('not used');
  @override
  int? lengthSync() => 3;
  @override
  Future<int?> length() async => 3;
  @override
  Future<Uint8List> readAsBytes() =>
      throw StateError('Must never read a complete document');
  @override
  Stream<Uint8List> readAsByteStream() =>
      Stream.value(Uint8List.fromList([1, 2, 3]));
}

class TestPicker extends FilePickerPlatform {
  PlatformFile? document;
  bool singleCall = false, cleared = false;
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
    expect(allowedExtensions, ['mbtiles']);
    singleCall = true;
    return document;
  }

  @override
  Future<void> clearTemporaryFiles() async {
    cleared = true;
  }
}

void main() {
  late FilePickerPlatform previous;
  late TestPicker picker;
  setUp(() {
    previous = FilePickerPlatform.instance;
    picker = TestPicker();
    FilePickerPlatform.instance = picker;
  });
  tearDown(() {
    FilePickerPlatform.instance = previous;
  });

  test(
    'current picker single-file API returns bounded stream, never readAsBytes',
    () async {
      picker.document = PickedDocument(
        Uri.file('/safe/plugin-cache/uuid/file.mbtiles'),
        '../../untrusted.mbtiles',
      );
      final source = await AndroidDocumentImport.pick();
      expect(picker.singleCall, isTrue);
      expect(source!.size, 3);
      expect(await source.open().expand((b) => b).toList(), [1, 2, 3]);
      await AndroidDocumentImport.clearPickerCache();
      expect(picker.cleared, isTrue);
    },
  );
  test(
    'picker cancellation and content URI without cache copy are handled',
    () async {
      expect(await AndroidDocumentImport.pick(), isNull);
      picker.document = PickedDocument(
        Uri.parse('content://provider/document/123'),
        'map.mbtiles',
      );
      await expectLater(
        AndroidDocumentImport.pick(),
        throwsA(
          isA<MapFailure>().having((e) => e.code, 'code', MapFailureCode.io),
        ),
      );
    },
  );
}
