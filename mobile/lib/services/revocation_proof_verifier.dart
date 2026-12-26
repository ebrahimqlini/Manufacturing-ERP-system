import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'lease_error.dart';
import 'server_key_store.dart';

/// Verifies a [DeviceRevocationProof] against the pinned server identity.
///
/// Local license state must only be erased when this returns true. A generic
/// HTTP error, a 5xx, malformed JSON or an unsigned claim never qualifies.
class RevocationProofVerifier {
  RevocationProofVerifier({
    required ServerKeyStore serverKeyStore,
    required String? expectedIssuer,
  })  : _serverKeyStore = serverKeyStore,
        _expectedIssuer = expectedIssuer;

  static const String schema = 'manufacturing-erp-device-revocation';
  static const int schemaVersion = 1;
  static const String algorithm = 'Ed25519';

  final ServerKeyStore _serverKeyStore;
  final String? _expectedIssuer;

  Future<bool> verify(
    DeviceRevocationProof proof, {
    required String deviceFingerprint,
    required int factoryAccountId,
  }) async {
    final issuer = _expectedIssuer;
    if (issuer == null || issuer.isEmpty) return false;

    final ValidatedServerKey serverKey;
    try {
      serverKey = _serverKeyStore.validateAndGetPinnedKey();
    } catch (_) {
      return false;
    }

    final canonical = _decode(proof.canonicalPayloadB64);
    final signatureBytes = _decode(proof.signature);
    if (canonical == null || signatureBytes == null) return false;

    bool signatureValid;
    try {
      signatureValid = await Ed25519().verify(
        canonical,
        signature: Signature(
          signatureBytes,
          publicKey: SimplePublicKey(
            serverKey.rawBytes,
            type: KeyPairType.ed25519,
          ),
        ),
      );
    } catch (_) {
      signatureValid = false;
    }
    if (!signatureValid) return false;

    try {
      final decoded = jsonDecode(utf8.decode(canonical));
      if (decoded is! Map<String, dynamic>) return false;
      return decoded['schema'] == schema &&
          decoded['schema_version'] == schemaVersion &&
          decoded['algorithm'] == algorithm &&
          decoded['issuer'] == issuer &&
          decoded['kid'] == serverKey.kid &&
          decoded['device_fingerprint'] == deviceFingerprint &&
          decoded['factory_account_id'] == factoryAccountId &&
          decoded['revoked_at'] is String;
    } catch (_) {
      return false;
    }
  }

  static Uint8List? _decode(String value) {
    try {
      final text = value.trim();
      if (text.isEmpty) return null;
      final padding = (4 - text.length % 4) % 4;
      return Uint8List.fromList(base64Url.decode(text + '=' * padding));
    } catch (_) {
      return null;
    }
  }
}
