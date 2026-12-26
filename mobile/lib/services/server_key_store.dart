import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Service managing build-time pinned server public keys and key IDs (`kid`)
/// for offline Ed25519 lease verification.
class ServerKeyStore {
  /// Production pinned Ed25519 public key SHA-256 fingerprint (hex).
  /// Must be configured via --dart-define=SERVER_PUBLIC_KEY_SHA256=...
  /// If missing, production verification fails closed.
  static const String pinnedPublicKeySha256 = String.fromEnvironment(
    'SERVER_PUBLIC_KEY_SHA256',
  );

  /// Production pinned Ed25519 public key PEM.
  /// Must be configured via --dart-define=SERVER_PUBLIC_KEY_PEM=...
  static const String pinnedPublicKeyPem = String.fromEnvironment(
    'SERVER_PUBLIC_KEY_PEM',
  );

  static const String algorithm = 'Ed25519';
  static const String keyIdPrefix = 'ed25519:';
  static const int keyIdHexChars = 32;

  final String? overridePem;
  final String? overrideSha256;

  const ServerKeyStore({this.overridePem, this.overrideSha256});

  /// Get the active PEM key (either override or build-time pin).
  String get _activePem => overridePem ?? pinnedPublicKeyPem;

  /// Get the active SHA-256 fingerprint (either override or build-time pin).
  String get _activeSha256 => overrideSha256 ?? pinnedPublicKeySha256;

  /// Validates the pinned server public key, extracting its raw bytes,
  /// verifying its SHA-256 fingerprint against the pin, and computing its expected `kid`.
  ValidatedServerKey validateAndGetPinnedKey() {
    final pem = _activePem.trim();
    if (pem.isEmpty) {
      throw StateError(
        'Server public key pin is missing (SERVER_PUBLIC_KEY_PEM is empty). '
        'Production verification fails closed.',
      );
    }
    if (_activeSha256.isEmpty) {
      throw StateError(
        'Server public key SHA-256 fingerprint pin is missing (SERVER_PUBLIC_KEY_SHA256 is empty). '
        'Production verification fails closed.',
      );
    }


    // Parse and validate PEM structure
    final rawBytes = _parseEd25519Pem(pem);
    final fingerprint = sha256.convert(rawBytes).toString();

    final expectedFingerprint = _activeSha256;
    if (fingerprint.toLowerCase() != expectedFingerprint.toLowerCase()) {
      throw StateError(
        'Server public key fingerprint mismatch! Expected "$expectedFingerprint", got "$fingerprint".',
      );
    }

    final kid = '$keyIdPrefix${fingerprint.substring(0, keyIdHexChars)}';

    return ValidatedServerKey(
      pem: pem,
      rawBytes: rawBytes,
      fingerprintSha256: fingerprint,
      kid: kid,
    );
  }

  /// Parses an Ed25519 SPKI PEM and returns the raw 32-byte public key.
  static List<int> _parseEd25519Pem(String pem) {
    final normalized = pem.replaceAll(r'\n', '\n').trim();
    if (normalized.contains('PRIVATE KEY')) {
      throw ArgumentError('A private key was configured where an Ed25519 public key is required.');
    }
    if (!normalized.startsWith('-----BEGIN PUBLIC KEY-----') ||
        !normalized.endsWith('-----END PUBLIC KEY-----')) {
      throw ArgumentError('Configured public key is not a valid PEM block.');
    }

    try {
      final lines = normalized.split(RegExp(r'\r?\n'));
      final b64Lines = <String>[];
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isNotEmpty && !trimmed.startsWith('-----')) {
          b64Lines.add(trimmed);
        }
      }
      final derBytes = base64.decode(b64Lines.join());

      // DER prefix for Ed25519 SubjectPublicKeyInfo (RFC 8410):
      // 30 2a 30 05 06 03 2b 65 70 03 21 00 (44 bytes total: 12 header + 32 raw key)
      const expectedPrefix = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];
      if (derBytes.length != 44) {
        throw ArgumentError('Invalid Ed25519 SPKI DER length: expected 44 bytes, got ${derBytes.length}.');
      }
      for (var i = 0; i < expectedPrefix.length; i++) {
        if (derBytes[i] != expectedPrefix[i]) {
          throw ArgumentError('Invalid Ed25519 SPKI DER header prefix.');
        }
      }

      return derBytes.sublist(12, 44);
    } catch (e) {
      if (e is ArgumentError) rethrow;
      throw ArgumentError('Failed to parse Ed25519 PEM public key: $e');
    }
  }
}

/// Container for validated server key material.
class ValidatedServerKey {
  final String pem;
  final List<int> rawBytes;
  final String fingerprintSha256;
  final String kid;

  const ValidatedServerKey({
    required this.pem,
    required this.rawBytes,
    required this.fingerprintSha256,
    required this.kid,
  });
}
