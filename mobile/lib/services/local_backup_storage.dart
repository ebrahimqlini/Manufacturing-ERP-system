import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// A backup file held in the application's private documents directory.
///
/// Only the newest encrypted file is kept: a new backup is written to a temp
/// file and then replaces the canonical file atomically. Exporting it to a
/// user-visible destination (Downloads/Drive or any provider) goes through the
/// Android Storage Access Framework bridge in [BackupTransferService]; this
/// local copy remains the canonical, restorable file.
class LocalBackupFile {
  const LocalBackupFile({
    required this.path,
    required this.name,
    required this.size,
    required this.modifiedAt,
  });

  final String path;
  final String name;
  final int size;
  final DateTime modifiedAt;
}

class LocalBackupStorage {
  LocalBackupStorage({Future<Directory> Function()? documentsDirectory})
    : _documentsDirectory =
          documentsDirectory ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _documentsDirectory;

  Future<Directory> backupDirectory() async {
    final documents = await _documentsDirectory();
    final separator = Platform.pathSeparator;
    final directory = Directory('${documents.path}${separator}backups');
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  /// Writes the newest backup over the canonical file. The content is first
  /// written to a sibling `.tmp` file, then renamed atomically over the target,
  /// so a failed write leaves the previous usable backup in place.
  Future<LocalBackupFile> writeNew({
    required String fileName,
    required String content,
  }) async {
    final directory = await backupDirectory();
    final separator = Platform.pathSeparator;
    final file = File('${directory.path}$separator$fileName');
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(content, flush: true);
    await temporary.rename(file.path);
    final stat = await file.stat();
    return LocalBackupFile(
      path: file.path,
      name: _name(file.path),
      size: stat.size,
      modifiedAt: stat.modified,
    );
  }

  /// Removes older `.mfb` files (for example from before the single-copy
  /// change), keeping only [keep]. Called after a new backup was written and
  /// validated successfully, so the device never ends up with zero backups.
  Future<void> keepOnly(LocalBackupFile keep) async {
    for (final file in await list()) {
      if (file.path == keep.path) continue;
      await File(file.path).delete();
    }
  }

  Future<List<LocalBackupFile>> list() async {
    final directory = await backupDirectory();
    final entries = await directory
        .list()
        .where((entity) => entity is File && entity.path.endsWith('.mfb'))
        .toList();
    final files = <LocalBackupFile>[];
    for (final entity in entries) {
      final file = entity as File;
      final stat = await file.stat();
      files.add(
        LocalBackupFile(
          path: file.path,
          name: _name(file.path),
          size: stat.size,
          modifiedAt: stat.modified,
        ),
      );
    }
    files.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return files;
  }

  Future<String> read(LocalBackupFile file) => File(file.path).readAsString();

  /// Writes a downloaded backup to a temporary, non-`.mfb` file so validation
  /// never touches the canonical snapshot or the backup list.
  Future<File> writeTemporary({
    required String name,
    required String content,
  }) async {
    final directory = await backupDirectory();
    final separator = Platform.pathSeparator;
    final file = File(
      '${directory.path}$separator$name.restore-${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await file.writeAsString(content, flush: true);
    return file;
  }

  /// Best-effort cleanup of a temporary download.
  Future<void> deleteTemporary(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }

  String _name(String path) {
    final separator = Platform.pathSeparator;
    final index = path.lastIndexOf(separator);
    return index < 0 ? path : path.substring(index + 1);
  }
}
