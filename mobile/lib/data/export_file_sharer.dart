import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_logger.dart';
import 'data_export.dart';

/// Hands an export to the share sheet from a file in the app's temporary
/// folder, and deletes that file once the share sheet is done with it.
///
/// Given only the bytes, share_plus writes them to a temporary file of its
/// own that it never deletes, so every export (the full backup included)
/// used to stay on the phone.
class ExportFileSharer {
  ExportFileSharer({
    required Future<void> Function(String path, String mimeType, String subject)
    share,
    Future<Directory> Function()? temporaryDirectory,
  }) : _openShareSheet = share,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  final Future<void> Function(String path, String mimeType, String subject)
  _openShareSheet;
  final Future<Directory> Function() _temporaryDirectory;

  /// The folder, inside the temporary directory, exports are written to.
  static const folderName = 'money_master_export';

  /// share_plus's own folder on Android, inside the temporary directory
  /// (the app's cache folder). It copies each shared file there and only
  /// empties it at the next share.
  static const sharePlusFolderName = 'share_plus';

  /// Every export's file name starts with this.
  static const exportNamePrefix = 'money-master-';

  static final _uuidName = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  Future<void> share(ExportFile file, String subject) async {
    final temp = await _temporaryDirectory();
    final folder = Directory('${temp.path}/$folderName');
    await _deleteQuietly(folder);
    await folder.create(recursive: true);
    final path = '${folder.path}/${file.name}';
    try {
      await File(path).writeAsBytes(file.bytes, flush: true);
      await _openShareSheet(path, file.mimeType, subject);
    } finally {
      // By now Android has copied it into share_plus's folder, and the iOS
      // share sheet has finished with it.
      await _deleteQuietly(folder);
    }
  }

  /// Deletes export files left in the temporary directory: ours, if the app
  /// stopped while sharing; the copy share_plus keeps on Android until the
  /// next share; and the ones older versions left in folders share_plus
  /// named with a UUID. Run when the app starts and on sign-out. Never
  /// throws.
  static Future<void> removeLeftovers({Directory? temporaryDirectory}) async {
    if (kIsWeb) return;
    try {
      final temp = temporaryDirectory ?? await getTemporaryDirectory();
      await _deleteQuietly(Directory('${temp.path}/$folderName'));
      // Only ever holds what this app shared, which is only exports.
      await _deleteQuietly(Directory('${temp.path}/$sharePlusFolderName'));
      if (!await temp.exists()) return;
      await for (final entity in temp.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (_uuidName.hasMatch(name)) await _deleteOldExports(entity);
      }
    } catch (error, stackTrace) {
      AppLogger.error('Could not remove old export files', error, stackTrace);
    }
  }

  /// Deletes the exports in a folder share_plus made for one share, and the
  /// folder if nothing else is in it.
  static Future<void> _deleteOldExports(Directory folder) async {
    var other = false;
    await for (final entity in folder.list(followLinks: false)) {
      final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (entity is File && name.startsWith(exportNamePrefix)) {
        await entity.delete();
      } else {
        other = true;
      }
    }
    if (!other) await folder.delete();
  }

  static Future<void> _deleteQuietly(Directory folder) async {
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (error, stackTrace) {
      AppLogger.error('Could not delete $folder', error, stackTrace);
    }
  }
}
