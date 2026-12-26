import 'backup_key_service.dart';
import 'drive_backup_service.dart';
import 'local_backup_service.dart';
import 'local_backup_storage.dart';

/// User-facing error for the Drive restore workflow.
class DriveRestoreException implements Exception {
  const DriveRestoreException(this.code, this.message);

  final String code;
  final String message;

  String get messageKey => 'driveRestore_$code';

  @override
  String toString() => message;
}

/// Orchestrates the complete "current Drive backup → local restore" flow.
///
/// Authorization uses the same Google Identity Services gateway as uploads:
/// a stored account label must exist, and every Drive call obtains a silent
/// token through [DriveBackupService]. Every destructive step happens only
/// after checksum verification, envelope/version/factory inspection,
/// password-based decryption, payload validation and explicit confirmation.
/// A temporary file is used so the canonical local snapshot is never replaced
/// by an unverified download.
class DriveRestoreService {
  const DriveRestoreService({
    required this.drive,
    required this.backups,
    required this.storage,
    required this.keys,
  });

  final DriveBackupService drive;
  final LocalBackupService backups;
  final LocalBackupStorage storage;
  final BackupKeyService keys;

  Future<void> restoreCurrent({
    required String backupPassword,
    required Future<bool> Function(LocalBackupInfo info) confirmReplace,
  }) async {
    if (!drive.isConfigured) {
      throw const DriveRestoreException(
        'notConfigured',
        'Google Drive is not configured in this build.',
      );
    }
    if (await drive.accountLabel() == null) {
      throw const DriveRestoreException(
        'authRequired',
        'Connect Google Drive before restoring a cloud backup.',
      );
    }

    final files = await _listFiles();
    if (files.isEmpty) {
      throw const DriveRestoreException(
        'noBackup',
        'No encrypted backup was found in Google Drive.',
      );
    }
    final file = files.first;

    late final String text;
    try {
      text = await drive.downloadBackup(file);
    } catch (_) {
      throw const DriveRestoreException(
        'downloadFailed',
        'The Google Drive backup could not be downloaded or verified.',
      );
    }

    final temporary = await storage.writeTemporary(
      name: 'drive-restore',
      content: text,
    );
    try {
      final info = await backups.inspectBackup(text);
      if (!info.isPortable) {
        throw const DriveRestoreException(
          'legacy',
          'This is an old device-bound backup and cannot be restored on a new device.',
        );
      }
      await backups.validateBackup(
        backupText: text,
        backupPassword: backupPassword,
      );
      if (!await confirmReplace(info)) {
        throw const DriveRestoreException(
          'cancelled',
          'Restore was cancelled; nothing was changed.',
        );
      }
      // The password was already proven by validateBackup. Adopting the DEK
      // lets the restored device create future portable snapshots with the
      // same password without another interactive prompt.
      await keys.adoptFromBackup(backupText: text, password: backupPassword);
      await backups.restoreBackup(
        backupText: text,
        backupPassword: backupPassword,
      );
    } on DriveRestoreException {
      rethrow;
    } catch (_) {
      throw const DriveRestoreException(
        'invalid',
        'The backup failed validation and no data was changed.',
      );
    } finally {
      await storage.deleteTemporary(temporary);
    }
  }

  Future<List<DriveBackupFile>> _listFiles() async {
    try {
      return await drive.listBackups();
    } on DriveException catch (error) {
      if (error.code == 'authRequired' ||
          error.code == 'notConnected' ||
          error.code == 'unauthorized') {
        throw const DriveRestoreException(
          'authRequired',
          'Google Drive authorization is required before restoring.',
        );
      }
      throw const DriveRestoreException(
        'listFailed',
        'The Google Drive backup list could not be read.',
      );
    }
  }
}
