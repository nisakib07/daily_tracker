import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_master/data/data_export.dart';
import 'package:money_master/data/export_file_sharer.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('export_test'));
  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  const file = ExportFile(
    name: 'money-master-backup-2026-12-24.json',
    mimeType: 'application/json',
    contents: '{"version":1}',
  );

  test('shares a named file and deletes it once the share sheet is '
      'done', () async {
    String? sharedPath;
    final sharer = ExportFileSharer(
      temporaryDirectory: () async => temp,
      share: (path, mimeType, subject) async {
        sharedPath = path;
        expect(File(path).readAsStringSync(), '{"version":1}');
        expect(mimeType, 'application/json');
        expect(subject, 'Backup');
      },
    );

    await sharer.share(file, 'Backup');

    expect(sharedPath, endsWith('/money-master-backup-2026-12-24.json'));
    expect(File(sharedPath!).existsSync(), isFalse);
    expect(
      Directory('${temp.path}/${ExportFileSharer.folderName}').existsSync(),
      isFalse,
    );
  });

  test('the file is deleted even when sharing fails', () async {
    final sharer = ExportFileSharer(
      temporaryDirectory: () async => temp,
      share: (path, mimeType, subject) async => throw StateError('no sheet'),
    );

    await expectLater(sharer.share(file, 'Backup'), throwsStateError);

    expect(temp.listSync(), isEmpty);
  });

  test('old export files are removed, and nothing else', () async {
    File('${temp.path}/${ExportFileSharer.folderName}/a.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('ours');
    File('${temp.path}/${ExportFileSharer.sharePlusFolderName}/a.json')
      ..createSync(recursive: true)
      ..writeAsStringSync("share_plus's copy");
    // Left by older versions, which gave share_plus the bytes.
    const oldFolder = '3f2b8c1e-5d6a-4b7c-9e8f-0a1b2c3d4e5f';
    File('${temp.path}/$oldFolder/money-master-transactions-2026-09.csv')
      ..createSync(recursive: true)
      ..writeAsStringSync('old export');
    // Someone else's files stay.
    const otherFolder = '9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d';
    File('${temp.path}/$otherFolder/photo.jpg')
      ..createSync(recursive: true)
      ..writeAsStringSync('photo');
    File('${temp.path}/notes.txt').writeAsStringSync('notes');

    await ExportFileSharer.removeLeftovers(temporaryDirectory: temp);

    final left =
        temp
            .listSync(recursive: true)
            .whereType<File>()
            // Windows lists paths with backslashes.
            .map(
              (f) =>
                  f.path.substring(temp.path.length + 1).replaceAll(r'\', '/'),
            )
            .toList()
          ..sort();
    expect(left, ['$otherFolder/photo.jpg', 'notes.txt']);
  });
}
