import 'dart:convert';

import '../data/account_models.dart';
import 'entitlement_crypto.dart';
import 'secret_store.dart';

/// User-facing error for the dedicated backup password lifecycle.
class BackupPasswordException implements Exception {
  const BackupPasswordException(this.code, this.message);

  final String code;
  final String message;

  String get messageKey => 'backupPassword_$code';

  @override
  String toString() => message;
}

/// Owns the key material for portable `.mfb` backups.
///
/// The DEK/KEK cache in secure storage exists only so WorkManager can create
/// the next snapshot without prompting. It is deliberately separate from the
/// portable recovery path: a second device derives the KEK from the typed
/// backup password and unwraps the DEK stored in the backup envelope. No
/// plaintext password is ever persisted.
class BackupKeyService {
  BackupKeyService({required this.secretStore, required this.crypto});

  final SecretStore secretStore;
  final EntitlementCrypto crypto;

  static const int minimumPasswordLength = 8;

  /// True when a dedicated backup password has been created on this device.
  Future<bool> hasPassword() async =>
      await _readVerifier() != null &&
      await secretStore.read(SecretKeys.backupPortableDek) != null;

  /// Returns cached material for unattended snapshot creation, or `null` when
  /// the owner has not created a backup password yet.
  Future<BackupEncryptionContext?> automaticContext() async {
    final dek = _decode(await secretStore.read(SecretKeys.backupPortableDek));
    final kek = _decode(await secretStore.read(SecretKeys.backupPortableKek));
    final salt = _decode(await secretStore.read(SecretKeys.backupPasswordSalt));
    if (dek == null ||
        kek == null ||
        salt == null ||
        dek.length != EntitlementCrypto.backupDekBytes ||
        salt.length != EntitlementCrypto.backupSaltBytes) {
      return null;
    }
    return BackupEncryptionContext(dek: dek, kek: kek, kdfSalt: salt);
  }

  /// Creates the dedicated backup password and the stable DEK.
  Future<void> createPassword({required String password}) async {
    if (await hasPassword()) {
      throw const BackupPasswordException(
        'alreadySet',
        'A backup password already exists. Change it instead.',
      );
    }
    _validate(password);
    final salt = await crypto.generateBackupSalt();
    final dek = await crypto.generateBackupDek();
    List<int>? kek;
    try {
      kek = await crypto.deriveBackupKek(password: password, salt: salt);
      final verifier = await crypto.createPasswordVerifier(password);
      await _persist(dek: dek, kek: kek, salt: salt, verifier: verifier);
    } finally {
      _erase(dek);
      if (kek != null) _erase(kek);
      _erase(salt);
    }
  }

  /// Verifies the current dedicated backup password.
  Future<bool> verify(String password) async {
    final verifier = await _readVerifier();
    if (verifier == null) return false;
    return crypto.verifyPassword(password, verifier);
  }

  /// Changes the password without changing the DEK. Existing backups remain
  /// restorable after the current snapshot is re-wrapped/replaced; exported
  /// copies made with the old password still require that old password.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!await verify(currentPassword)) {
      throw const BackupPasswordException(
        'incorrect',
        'The current backup password is incorrect.',
      );
    }
    _validate(newPassword);
    final context = await automaticContext();
    if (context == null) {
      throw const BackupPasswordException(
        'notSet',
        'Create a backup password first.',
      );
    }
    List<int>? newSalt;
    List<int>? newKek;
    try {
      newSalt = await crypto.generateBackupSalt();
      newKek = await crypto.deriveBackupKek(
        password: newPassword,
        salt: newSalt,
      );
      final verifier = await crypto.createPasswordVerifier(newPassword);
      await _persist(
        dek: context.dek,
        kek: newKek,
        salt: newSalt,
        verifier: verifier,
      );
    } finally {
      if (newSalt != null) _erase(newSalt);
      if (newKek != null) _erase(newKek);
    }
  }

  /// Derives local material from a typed password after validating it. Used
  /// before restoring a portable backup from another device.
  Future<BackupEncryptionContext> contextForPassword(String password) async {
    if (!await verify(password)) {
      throw const BackupPasswordException(
        'incorrect',
        'The backup password is incorrect.',
      );
    }
    final context = await automaticContext();
    if (context == null) {
      throw const BackupPasswordException(
        'notSet',
        'Import a portable backup before creating snapshots.',
      );
    }
    return context;
  }

  /// Adopts the DEK from a portable backup so this device can create future
  /// automatic backups with the same password-derived KEK.
  Future<void> adoptFromBackup({
    required String backupText,
    required String password,
  }) async {
    Object? decoded;
    try {
      decoded = jsonDecode(backupText);
    } catch (_) {
      throw const BackupPasswordException(
        'corruptEnvelope',
        'The backup file is damaged.',
      );
    }
    final payload = decoded is Map ? decoded['payload'] : null;
    if (payload is! Map) {
      throw const BackupPasswordException(
        'corruptEnvelope',
        'The backup file is missing its encryption envelope.',
      );
    }
    final envelope = payload.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    List<int>? salt;
    List<int>? kek;
    List<int>? dek;
    try {
      final saltValue = envelope['kdf_salt'];
      if (saltValue is! String) {
        throw const BackupPasswordException(
          'corruptEnvelope',
          'The backup file is missing its key-derivation salt.',
        );
      }
      salt = base64.decode(saltValue);
      kek = await crypto.deriveBackupKek(password: password, salt: salt);
      dek = await crypto.unwrapBackupDek(envelope: envelope, kek: kek);
      final verifier = await crypto.createPasswordVerifier(password);
      await _persist(dek: dek, kek: kek, salt: salt, verifier: verifier);
    } on BackupPasswordException {
      rethrow;
    } catch (_) {
      throw const BackupPasswordException(
        'incorrect',
        'The backup password is incorrect or the backup is damaged.',
      );
    } finally {
      if (salt != null) _erase(salt);
      if (kek != null) _erase(kek);
      if (dek != null) _erase(dek);
    }
  }

  /// Legacy key for restoring a pre-portable backup on the same device only.
  Future<String?> legacyKey() => secretStore.read(SecretKeys.backupMasterKey);

  Future<CredentialVerifier?> _readVerifier() async {
    final raw = await secretStore.read(SecretKeys.backupPasswordVerifier);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return CredentialVerifier.fromJson(decoded);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _persist({
    required List<int> dek,
    required List<int> kek,
    required List<int> salt,
    required CredentialVerifier verifier,
  }) async {
    await secretStore.write(SecretKeys.backupPortableDek, base64Encode(dek));
    await secretStore.write(SecretKeys.backupPortableKek, base64Encode(kek));
    await secretStore.write(SecretKeys.backupPasswordSalt, base64Encode(salt));
    await secretStore.write(
      SecretKeys.backupPasswordVerifier,
      jsonEncode(verifier.toJson()),
    );
  }

  void _validate(String password) {
    if (password.length < minimumPasswordLength) {
      throw BackupPasswordException(
        'tooShort',
        'Use at least $minimumPasswordLength characters for the backup password.',
      );
    }
  }

  List<int>? _decode(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      return base64.decode(value);
    } catch (_) {
      return null;
    }
  }

  void _erase(List<int> bytes) {
    for (var index = 0; index < bytes.length; index++) {
      bytes[index] = 0;
    }
  }
}
