import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keyed secure-storage contract.
///
/// Session tokens, the saved administrator login, and the administrator
/// signing seed live here, never in SQLite, logs, audit records, or exports.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureSecretStore implements SecretStore {
  SecureSecretStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemorySecretStore implements SecretStore {
  InMemorySecretStore([Map<String, String>? initial]) : _values = {...?initial};

  final Map<String, String> _values;

  /// Read-only snapshot used by tests to prove no plaintext secret is stored.
  Map<String, String> get debugValues => Map.unmodifiable(_values);

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

class SecretKeys {
  static const String adminSigningSeed = 'platform_admin_signing_seed';

  /// Saved administrator login so the device can unlock without asking for
  /// the username or passphrase again. The signing key is only requested when
  /// changing the passphrase.
  static const String adminUsername = 'platform_admin_username';
  static const String adminPassphrase = 'platform_admin_passphrase';

  static const String ownerSessionToken = 'owner_session_token';

  /// Single-use password-reset challenge: salted code hash, expiry and failed
  /// attempt count. The plaintext code is shown on screen once, never stored.
  static const String ownerPasswordReset = 'owner_password_reset';

  /// Legacy, device-bound passphrase used by pre-portable `.mfb` files. It is
  /// kept only so an old backup can still be restored on the same device; it
  /// is never written into a new backup and cannot restore a new device.
  static const String backupMasterKey = 'backup_master_key';

  /// Random 32-byte Data Encryption Key for portable backups. Stored locally
  /// so automatic background backups do not need an interactive password.
  static const String backupPortableDek = 'backup_portable_dek';

  /// KEK derived from the dedicated backup password. This is a device-local
  /// cache for unattended wrapping only; the password itself is never stored.
  static const String backupPortableKek = 'backup_portable_kek';

  /// PBKDF2 salt paired with the cached KEK. Written into every envelope so a
  /// different device can re-derive the KEK from the typed backup password.
  static const String backupPasswordSalt = 'backup_password_salt';

  /// PBKDF2 verifier for the dedicated backup password, never the password.
  static const String backupPasswordVerifier = 'backup_password_verifier';
}
