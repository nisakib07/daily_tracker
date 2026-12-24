import 'dart:convert';

import 'package:file_selector/file_selector.dart';

import 'backup_restore.dart';

/// A file the user picked to restore, read as text.
class PickedBackupFile {
  const PickedBackupFile({required this.name, required this.contents});

  final String name;
  final String contents;
}

/// Asks for a file to restore with the phone's own file picker (Files,
/// Downloads, Drive...), and reads it. Null when the user cancels. Throws
/// [BackupFormatException] for a file that can't be a backup.
Future<PickedBackupFile?> pickBackupFileFromPhone() async {
  const backups = XTypeGroup(
    label: 'Money Master backup',
    extensions: ['json'],
    // Drive and some file managers label a .json file as text or as plain
    // data, so those are offered too; the contents are checked anyway.
    mimeTypes: ['application/json', 'text/plain', 'application/octet-stream'],
    uniformTypeIdentifiers: ['public.json', 'public.text', 'public.data'],
  );
  final file = await openFile(acceptedTypeGroups: const [backups]);
  if (file == null) return null;
  if (await file.length() > maxBackupFileBytes) {
    throw const BackupFormatException(BackupFormatException.tooBig);
  }
  final bytes = await file.readAsBytes();
  final String contents;
  try {
    contents = utf8.decode(bytes);
  } on FormatException {
    throw const BackupFormatException(BackupFormatException.notABackup);
  }
  return PickedBackupFile(name: file.name, contents: contents);
}
