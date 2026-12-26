import 'package:http/http.dart' as http;

import '../config/drive_config.dart';
import '../config/entitlement_config.dart';
import '../data/account_repository.dart';
import '../data/local_database.dart';
import 'auto_sync_retry.dart';
import 'backup_key_service.dart';
import 'clock.dart';
import 'drive_auth_android_platform.dart';
import 'drive_backup_service.dart';
import 'entitlement_crypto.dart';
import 'factory_subscription_access.dart';
import 'local_authorization.dart';
import 'local_backup_service.dart';
import 'local_backup_storage.dart';
import 'secret_store.dart';

/// Unattended encrypted snapshot sync for the single owner device.
///
/// Every journaled business event asks WorkManager to run this service. The
/// canonical encrypted `.mfb` snapshot is always written locally first; Drive
/// receives the same document only when OAuth is configured and connected.
/// This is a snapshot exchange, not a merge or multi-device replication.
class AutoSyncService {
  const AutoSyncService({LocalDatabase? database}) : _database = database;

  /// The application-owned local database when invoked from the UI isolate.
  /// Background task callbacks omit it and open the shared path themselves.
  final LocalDatabase? _database;

  /// [force] bypasses the pending-journal check for explicit UI publication.
  /// [rethrowErrors] lets an interactive caller report a failed publication;
  /// WorkManager always uses the default so a background run never crashes.
  Future<void> perform({bool force = false, bool rethrowErrors = false}) async {
    final database = _database ?? LocalDatabase();
    if (_database == null) {
      await database.open();
    }
    try {
      if (!force) {
        final pending = await database.database.rawQuery(
          "SELECT COUNT(*) AS n FROM sync_journal WHERE state = 'PENDING'",
        );
        final count = pending.isEmpty ? 0 : (pending.first['n'] as int?) ?? 0;
        if (count == 0) return;
      }

      final clock = const SystemClock();
      final secretStore = SecureSecretStore();
      final crypto = EntitlementCrypto(
        passwordIterations: EntitlementConfig.passwordIterations,
        packageIterations: EntitlementConfig.packageIterations,
      );
      final subscription = FactorySubscriptionAccess(
        repository: AccountRepository(database),
        clock: clock,
        secretStore: secretStore,
      );
      final ownerRows = await database.database.query(
        'local_principals',
        columns: ['id'],
        where: "role = 'OWNER' AND active = 1",
        limit: 1,
      );
      if (ownerRows.isEmpty) return;
      final ownerId = ownerRows.first['id']! as String;
      final holder = LocalActorHolder()
        ..update(ActorContext(principalId: ownerId));
      final authorization = LocalAuthorizationService(
        database,
        holder: holder,
        subscriptionLocked: subscription.isLocked,
      );

      final backups = LocalBackupService(
        database: database,
        crypto: crypto,
        clock: clock,
        authorization: authorization,
      );
      final backupKeys = BackupKeyService(
        secretStore: secretStore,
        crypto: crypto,
      );
      final encryption = await backupKeys.automaticContext();
      if (encryption == null) {
        throw const BackupPasswordException(
          'notSet',
          'Create a dedicated backup password before automatic snapshots.',
        );
      }

      final gateway = DriveConfig.isDriveEnabled
          ? GoogleDriveAuthGateway(
              platform: const AndroidDriveAuthPlatform(),
              secretStore: secretStore,
              apiFactory: (accessToken) => GoogleDriveApi(
                httpClient: http.Client(),
                accessToken: accessToken,
              ),
            )
          : const UnavailableDriveAuthGateway();
      final drive = DriveBackupService(
        auth: gateway,
        apiFactory: (accessToken) =>
            GoogleDriveApi(httpClient: http.Client(), accessToken: accessToken),
      );

      final backupText = await backups.createBackup(encryption: encryption);

      // One-device sync means an encrypted snapshot is always persisted
      // locally, without waiting for a network or a Drive account. Drive is an
      // optional second destination for the exact same `.mfb` document.
      final storage = LocalBackupStorage();
      final localFile = await storage.writeNew(
        fileName: backups.backupFileName(),
        content: backupText,
      );
      await storage.keepOnly(localFile);

      DriveBackupFile? uploaded;
      Object? cloudError;
      var driveExpected = false;
      if (DriveConfig.isDriveEnabled) {
        // A configured but never-connected account is not a failed backup:
        // the canonical local snapshot remains the successful outcome.
        driveExpected = true;
        try {
          if (await drive.accountLabel() != null) {
            uploaded = await drive.uploadBackup(
              fileName: localFile.name,
              backupText: backupText,
            );
            await drive.pruneOldBackups(uploaded.id, uploaded.name);
          } else {
            driveExpected = false;
          }
        } catch (error) {
          cloudError = error;
        }
      }
      final cloudFailed = driveExpected && cloudError != null;
      final errorCode = cloudError == null ? null : _errorCode(cloudError);
      final authRequired = errorCode == 'authRequired';

      final stamp = clock.now().toUtc().toIso8601String();
      final syncValues = <String, Object?>{
        // Never report a Drive backup as successful after a failed upload.
        // An authRequired last_error means the local snapshot succeeded but
        // Google needs a foreground user action, not a transient network retry.
        'status': cloudFailed ? 'ERROR' : 'SYNCED',
        'last_error': errorCode,
        if (!cloudFailed) 'last_successful_sync_at': stamp,
      };
      if (uploaded != null) {
        syncValues.addAll({
          'remote_file_id': uploaded.id,
          'remote_version': uploaded.modifiedAt.toUtc().toIso8601String(),
          'remote_checksum': uploaded.sha256,
        });
      }
      await database.database.transaction((txn) async {
        if (cloudFailed) {
          // Keep the event pending; the previous valid remote file stays in
          // place until a verified replacement arrives.
          await txn.rawUpdate(
            "UPDATE sync_journal SET state = 'PENDING', last_error = ?, "
            "attempt_count = attempt_count + 1, updated_at = ? "
            "WHERE state = 'PENDING'",
            [errorCode, stamp],
          );
        } else {
          await txn.rawUpdate(
            "UPDATE sync_journal SET state = 'UPLOADED', updated_at = ? "
            "WHERE state = 'PENDING'",
            [stamp],
          );
        }
        await txn.update('sync_state', syncValues, where: 'id = 1');
      });
      // Do not spam a 15-minute retry for a consent decision. The next app
      // open (or the 24-hour task) will try again after the user connects.
      if (cloudFailed && !authRequired) await AutoSyncRetry.request();
    } catch (error) {
      await _recordFailure(database, error);
      if (rethrowErrors) rethrow;
    }
    // Never close [database] here. On Android, sqflite keeps single-instance
    // databases in a process-wide static map by path, so a background
    // WorkManager isolate opening this file receives the UI's existing
    // database id. Closing it would close the UI connection
    // (`database_closed 1`). The primary LocalDatabase created in main owns
    // the connection for the lifetime of the app process.
  }

  String _errorCode(Object error) => switch (error) {
    DriveException() => error.code,
    LocalBackupException() => error.code,
    BackupPasswordException() => error.code,
    _ => 'syncFailed',
  };

  Future<void> _recordFailure(LocalDatabase database, Object error) async {
    final code = _errorCode(error);
    final stamp = const SystemClock().now().toUtc().toIso8601String();
    try {
      await database.database.transaction((txn) async {
        // Keep the event PENDING so the periodic task retries it after the
        // network/whatsApp key issue is resolved. A local write is never
        // discarded just because a run failed.
        await txn.rawUpdate(
          "UPDATE sync_journal SET state = 'PENDING', last_error = ?, "
          "attempt_count = attempt_count + 1, updated_at = ? "
          "WHERE state = 'PENDING'",
          [code, stamp],
        );
        await txn.rawUpdate(
          "UPDATE sync_state SET status = 'ERROR', last_error = ? WHERE id = 1",
          [code],
        );
      });
    } catch (_) {
      // The background task must never crash the isolate because of a status
      // write; the next journaled event will retry the snapshot.
    }
  }
}
