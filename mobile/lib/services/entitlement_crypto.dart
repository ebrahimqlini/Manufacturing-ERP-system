import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../data/account_models.dart';

/// Canonical JSON encoding used as the signed byte sequence.
///
/// Keys are sorted recursively so the same entitlement always produces the
/// same bytes on the administrator device and the owner device.
String canonicalJsonEncode(Object? value) {
  Object? normalize(Object? node) {
    if (node is Map) {
      final keys = node.keys.map((key) => key.toString()).toList()..sort();
      return <String, Object?>{
        for (final key in keys) key: normalize(node[key]),
      };
    }
    if (node is List) {
      return node.map(normalize).toList(growable: false);
    }
    return node;
  }

  return jsonEncode(normalize(value));
}

/// Device-local key material used to create portable backup envelopes.
///
/// [dek] encrypts the backup payload. [kek] wraps the DEK and was derived from
/// the dedicated backup password with [kdfSalt]. Only the wrapped DEK and the
/// salt are written into the backup; the plaintext password and the raw keys
/// are never persisted as text.
class BackupEncryptionContext {
  const BackupEncryptionContext({
    required this.dek,
    required this.kek,
    required this.kdfSalt,
  });

  final List<int> dek;
  final List<int> kek;
  final List<int> kdfSalt;
}

class EntitlementCrypto {
  EntitlementCrypto({
    this.passwordIterations = 120000,
    this.packageIterations = 120000,
  });

  static const String packagePrefix = 'PEERP1.';
  static const int _nonceLength = backupNonceBytes;
  static const int _macLength = backupTagBytes;

  /// Portable backup envelope format. Version 1 is the legacy, device-bound
  /// envelope produced by [sealEnvelope]; version 2 wraps a random DEK under a
  /// backup-password-derived KEK and can be opened on any device.
  static const String backupEnvelopeFormat = 'paper-erp-portable-backup';
  static const int backupEnvelopeVersion = 2;
  static const int legacyBackupEnvelopeVersion = 1;
  static const int backupDekBytes = 32;
  static const int backupSaltBytes = 16;
  static const int backupNonceBytes = 12;
  static const int backupTagBytes = 16;

  final int passwordIterations;
  final int packageIterations;

  final Ed25519 _ed25519 = Ed25519();
  final AesGcm _aesGcm = AesGcm.with256bits();


  Future<String> publicKeyForPrivateKey(String privateKeyBase64) async {
    final keyPair = await _ed25519.newKeyPairFromSeed(
      _decodeBase64(privateKeyBase64),
    );
    final publicKey = await keyPair.extractPublicKey();
    return base64Encode(publicKey.bytes);
  }



  Future<CredentialVerifier> createPasswordVerifier(
    String password, {
    int? iterations,
    String? saltBase64,
  }) async {
    final rounds = iterations ?? passwordIterations;
    final salt = saltBase64 == null
        ? _randomBytes(16)
        : _decodeBase64(saltBase64);
    final hash = await _derive(
      password: password,
      salt: salt,
      iterations: rounds,
    );
    return CredentialVerifier(
      salt: base64Encode(salt),
      hash: base64Encode(hash),
      iterations: rounds,
    );
  }

  Future<bool> verifyPassword(
    String password,
    CredentialVerifier verifier,
  ) async {
    try {
      final expected = _decodeBase64(verifier.hash);
      final actual = await _derive(
        password: password,
        salt: _decodeBase64(verifier.salt),
        iterations: verifier.iterations,
      );
      if (expected.length != actual.length) return false;
      var difference = 0;
      for (var index = 0; index < expected.length; index++) {
        difference |= expected[index] ^ actual[index];
      }
      return difference == 0;
    } catch (_) {
      return false;
    }
  }

  /// Signs an entitlement payload and encrypts the signed envelope with a
  /// transfer passphrase. The passphrase is never stored in the package.


  /// Decompresses [bytes] with gzip when possible. Returns the input unchanged
  /// when it is not gzip data (backward compatibility with packages sealed
  /// before compression was introduced).

  /// Seals arbitrary serialized bytes under a passphrase using the same
  /// AES-256-GCM and PBKDF2-HMAC-SHA256 construction as entitlement
  /// packages. Used by encrypted local backup export; the returned map is
  /// embedded in the backup envelope and never stores the passphrase.
  Future<Map<String, Object?>> sealEnvelope({
    required List<int> clear,
    required String passphrase,
  }) async {
    final salt = _randomBytes(16);
    final key = await _derive(
      password: passphrase,
      salt: salt,
      iterations: packageIterations,
    );
    final secretBox = await _aesGcm.encrypt(clear, secretKey: SecretKey(key));
    return <String, Object?>{
      'cipher': 'AES-256-GCM',
      'kdf': 'PBKDF2-HMAC-SHA256',
      'kdf_iterations': packageIterations,
      'salt': base64Encode(salt),
      'ciphertext': base64Encode(secretBox.concatenation()),
    };
  }

  /// Opens a sealed envelope produced by [sealEnvelope]. Integrity is
  /// verified by the GCM authentication tag; a wrong passphrase or any
  /// modification throws.
  Future<List<int>> openEnvelope({
    required Map<String, Object?> envelope,
    required String passphrase,
  }) async {
    if (envelope['cipher'] != 'AES-256-GCM' ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256') {
      throw const FormatException('Unsupported backup encryption settings.');
    }
    final iterations = envelope['kdf_iterations'];
    if (iterations is! int || iterations <= 0) {
      throw const FormatException('Invalid backup encryption parameters.');
    }
    final salt = _decodeBase64(envelope['salt']! as String);
    final ciphertext = _decodeBase64(envelope['ciphertext']! as String);
    final key = await _derive(
      password: passphrase,
      salt: salt,
      iterations: iterations,
    );
    final secretBox = SecretBox.fromConcatenation(
      ciphertext,
      nonceLength: _nonceLength,
      macLength: _macLength,
    );
    return _aesGcm.decrypt(secretBox, secretKey: SecretKey(key));
  }

  /// Creates a fresh random DEK for portable backups.
  Future<List<int>> generateBackupDek() async =>
      List<int>.from(_randomBytes(backupDekBytes));

  /// Creates a fresh random PBKDF2 salt for a dedicated backup password.
  Future<List<int>> generateBackupSalt() async =>
      List<int>.from(_randomBytes(backupSaltBytes));

  /// Derives the KEK from a dedicated backup password and its stored salt.
  Future<List<int>> deriveBackupKek({
    required String password,
    required List<int> salt,
  }) => _derive(password: password, salt: salt, iterations: packageIterations);

  /// Seals backup bytes with a DEK whose wrapped copy is authenticated with
  /// [kek]. [kek] must have been derived from the backup password using
  /// [kdfSalt]; the salt is stored in the envelope so another device can
  /// re-derive the same KEK from the password alone.
  Future<Map<String, Object?>> sealPortableBackup({
    required List<int> clear,
    required List<int> dek,
    required List<int> kek,
    required List<int> kdfSalt,
  }) async {
    if (dek.length != backupDekBytes) {
      throw ArgumentError.value(dek.length, 'dek.length', 'Expected 32 bytes.');
    }
    final kekKey = SecretKeyData(
      Uint8List.fromList(kek),
      overwriteWhenDestroyed: true,
      debugLabel: 'backup-kek',
    );
    final dekKey = SecretKeyData(
      Uint8List.fromList(dek),
      overwriteWhenDestroyed: true,
      debugLabel: 'backup-dek',
    );
    try {
      final wrapNonce = _randomBytes(_nonceLength);
      final wrapped = await _aesGcm.encrypt(
        dek,
        secretKey: kekKey,
        nonce: wrapNonce,
      );
      final dataNonce = _randomBytes(_nonceLength);
      final sealed = await _aesGcm.encrypt(
        clear,
        secretKey: dekKey,
        nonce: dataNonce,
      );
      return <String, Object?>{
        'format': backupEnvelopeFormat,
        'envelopeVersion': backupEnvelopeVersion,
        'cipher': 'AES-256-GCM',
        'kdf': 'PBKDF2-HMAC-SHA256',
        'kdf_iterations': packageIterations,
        'kdf_salt': base64Encode(kdfSalt),
        'dek_wrap': 'AES-256-GCM',
        'dek_wrap_nonce': base64Encode(wrapNonce),
        'wrapped_dek': base64Encode(wrapped.concatenation()),
        'nonce': base64Encode(dataNonce),
        'ciphertext': base64Encode(sealed.concatenation()),
      };
    } finally {
      kekKey.destroy();
      dekKey.destroy();
    }
  }

  /// Unwraps the DEK from a version-2 envelope using an already-derived KEK.
  /// The returned bytes are a fresh copy so callers can destroy their own key
  /// material without mutating the envelope or the caller's buffer.
  Future<List<int>> unwrapBackupDek({
    required Map<String, Object?> envelope,
    required List<int> kek,
  }) async {
    _requirePortableEnvelope(envelope);
    final kekKey = SecretKeyData(
      Uint8List.fromList(kek),
      overwriteWhenDestroyed: true,
      debugLabel: 'backup-kek',
    );
    try {
      final wrapBox = _boxFrom(
        envelope['wrapped_dek'],
        envelope['dek_wrap_nonce'],
      );
      final dek = await _aesGcm.decrypt(wrapBox, secretKey: kekKey);
      if (dek.length != backupDekBytes) {
        throw const FormatException('Invalid backup DEK length.');
      }
      return Uint8List.fromList(dek);
    } finally {
      kekKey.destroy();
    }
  }

  /// Re-wraps the same DEK under a new password-derived KEK without decrypting
  /// or rewriting the payload. Used when the backup password is changed.
  Future<Map<String, Object?>> rewrapPortableBackup({
    required Map<String, Object?> envelope,
    required List<int> currentKek,
    required List<int> newKek,
    required List<int> newSalt,
  }) async {
    _requirePortableEnvelope(envelope);
    final dek = await unwrapBackupDek(envelope: envelope, kek: currentKek);
    try {
      return await sealPortableBackup(
        clear: const <int>[],
        dek: dek,
        kek: newKek,
        kdfSalt: newSalt,
      ).then(
        (wrapped) => <String, Object?>{
          ...envelope,
          'kdf_salt': wrapped['kdf_salt'],
          'dek_wrap_nonce': wrapped['dek_wrap_nonce'],
          'wrapped_dek': wrapped['wrapped_dek'],
        },
      );
    } finally {
      _erase(dek);
    }
  }

  /// Opens a version-2 portable envelope using only the backup password.
  Future<List<int>> openPortableBackup({
    required Map<String, Object?> envelope,
    required String backupPassword,
  }) async {
    _requirePortableEnvelope(envelope);
    final iterations = envelope['kdf_iterations'];
    if (iterations is! int || iterations <= 0) {
      throw const FormatException('Invalid backup key-derivation settings.');
    }
    final salt = _decodeBase64(envelope['kdf_salt']! as String);
    final kek = await _derive(
      password: backupPassword,
      salt: salt,
      iterations: iterations,
    );
    final kekKey = SecretKeyData(
      Uint8List.fromList(kek),
      overwriteWhenDestroyed: true,
      debugLabel: 'backup-kek',
    );
    try {
      final dek = await unwrapBackupDek(envelope: envelope, kek: kek);
      final dekKey = SecretKeyData(
        Uint8List.fromList(dek),
        overwriteWhenDestroyed: true,
        debugLabel: 'backup-dek',
      );
      try {
        final box = _boxFrom(envelope['ciphertext'], envelope['nonce']);
        return await _aesGcm.decrypt(box, secretKey: dekKey);
      } finally {
        dekKey.destroy();
        _erase(dek);
      }
    } finally {
      kekKey.destroy();
      _erase(kek);
    }
  }

  void _requirePortableEnvelope(Map<String, Object?> envelope) {
    if (envelope['format'] != backupEnvelopeFormat ||
        envelope['envelopeVersion'] != backupEnvelopeVersion ||
        envelope['cipher'] != 'AES-256-GCM' ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
        envelope['dek_wrap'] != 'AES-256-GCM') {
      throw const FormatException('Unsupported portable backup envelope.');
    }
  }

  SecretBox _boxFrom(Object? concatenation, Object? declaredNonce) {
    if (concatenation is! String || declaredNonce is! String) {
      throw const FormatException('Backup envelope is missing a nonce.');
    }
    final box = SecretBox.fromConcatenation(
      _decodeBase64(concatenation),
      nonceLength: _nonceLength,
      macLength: _macLength,
    );
    if (!_sameBytes(box.nonce, _decodeBase64(declaredNonce))) {
      throw const FormatException('Backup envelope nonce mismatch.');
    }
    return box;
  }

  bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var index = 0; index < a.length; index++) {
      difference |= a[index] ^ b[index];
    }
    return difference == 0;
  }

  void _erase(List<int> bytes) {
    for (var index = 0; index < bytes.length; index++) {
      bytes[index] = 0;
    }
  }

  Future<List<int>> _derive({
    required String password,
    required List<int> salt,
    required int iterations,
  }) async {
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    final secretKey = await algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    // Return an owned, mutable copy: callers destroy temporary key material.
    return Uint8List.fromList(await secretKey.extractBytes());
  }

  Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  List<int> _decodeBase64(String value) => base64.decode(value);
}
