import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';

/// Exception thrown when a device key operation fails.
class DeviceKeyException implements Exception {
  final String code;
  final String message;
  final Object? cause;

  const DeviceKeyException(this.code, this.message, [this.cause]);

  @override
  String toString() => 'DeviceKeyException($code): $message';
}

/// Public key information returned by [DeviceKeyService.ensureKey].
class DevicePublicKey {
  final String pem;
  final String pointBase64;
  final Uint8List pointBytes;
  final String algorithm;
  final String securityLevel;
  final bool strongBoxRequested;
  final bool strongBoxUsed;

  const DevicePublicKey({
    required this.pem,
    required this.pointBase64,
    required this.pointBytes,
    required this.algorithm,
    required this.securityLevel,
    required this.strongBoxRequested,
    required this.strongBoxUsed,
  });
}

/// Key metadata information returned by [DeviceKeyService.keyInfo].
class DeviceKeyMetadata {
  final String securityLevel;
  final bool strongBoxRequested;
  final bool strongBoxUsed;
  final bool insideSecureHardware;
  final String algorithm;

  const DeviceKeyMetadata({
    required this.securityLevel,
    required this.strongBoxRequested,
    required this.strongBoxUsed,
    required this.insideSecureHardware,
    required this.algorithm,
  });
}

/// Service wrapping the `paperfactory/device_key` MethodChannel.
class DeviceKeyService {
  static const MethodChannel _channel = MethodChannel('paperfactory/device_key');

  const DeviceKeyService();

  /// Ensures that the device key exists, generating it if absent.
  /// Returns public key material and metadata.
  Future<DevicePublicKey> ensureKey() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>('ensureKey');
      if (result == null) {
        throw const DeviceKeyException('KEYGEN_FAILED', 'Received null response from ensureKey.');
      }
      final map = result.map((k, v) => MapEntry(k.toString(), v));
      final pem = map['publicKeyPem'] as String? ?? '';
      final pointB64 = map['publicKeyPointB64'] as String? ?? '';
      final algorithm = map['algorithm'] as String? ?? 'ECDSA-P256-SHA256';
      final securityLevel = map['securityLevel'] as String? ?? 'UNKNOWN';
      final strongBoxRequested = map['strongBoxRequested'] as bool? ?? false;
      final strongBoxUsed = map['strongBoxUsed'] as bool? ?? false;

      final pointBytes = _decodeAndValidatePoint(pointB64);

      return DevicePublicKey(
        pem: pem,
        pointBase64: pointB64,
        pointBytes: pointBytes,
        algorithm: algorithm,
        securityLevel: securityLevel,
        strongBoxRequested: strongBoxRequested,
        strongBoxUsed: strongBoxUsed,
      );
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.code, e.message ?? 'Device key operation failed.', e);
    } catch (e) {
      if (e is DeviceKeyException) rethrow;
      throw DeviceKeyException('KEYGEN_FAILED', e.toString(), e);
    }
  }

  /// Signs a UTF-8 payload with the keystore-resident private key.
  /// Returns the Base64URL-encoded (no padding) DER signature.
  Future<String> sign(String payload) async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'sign',
        {'payload': payload},
      );
      if (result == null) {
        throw const DeviceKeyException('SIGN_FAILED', 'Received null response from sign.');
      }
      final map = result.map((k, v) => MapEntry(k.toString(), v));
      final signature = map['signature'] as String?;
      if (signature == null || signature.isEmpty) {
        throw const DeviceKeyException('SIGN_FAILED', 'Signature missing from response.');
      }
      return signature;
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.code, e.message ?? 'Signing failed.', e);
    } catch (e) {
      if (e is DeviceKeyException) rethrow;
      throw DeviceKeyException('SIGN_FAILED', e.toString(), e);
    }
  }

  /// Returns whether the device key exists in the keystore.
  Future<bool> hasKey() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>('hasKey');
      if (result == null) return false;
      final map = result.map((k, v) => MapEntry(k.toString(), v));
      return map['exists'] as bool? ?? false;
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.code, e.message ?? 'hasKey failed.', e);
    } catch (_) {
      return false;
    }
  }

  /// Returns metadata about the existing key.
  Future<DeviceKeyMetadata> keyInfo() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>('keyInfo');
      if (result == null) {
        throw const DeviceKeyException('KEY_NOT_FOUND', 'Received null response from keyInfo.');
      }
      final map = result.map((k, v) => MapEntry(k.toString(), v));
      return DeviceKeyMetadata(
        securityLevel: map['securityLevel'] as String? ?? 'UNKNOWN',
        strongBoxRequested: map['strongBoxRequested'] as bool? ?? false,
        strongBoxUsed: map['strongBoxUsed'] as bool? ?? false,
        insideSecureHardware: map['insideSecureHardware'] as bool? ?? false,
        algorithm: map['algorithm'] as String? ?? 'ECDSA-P256-SHA256',
      );
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.code, e.message ?? 'keyInfo failed.', e);
    } catch (e) {
      if (e is DeviceKeyException) rethrow;
      throw DeviceKeyException('KEY_NOT_FOUND', e.toString(), e);
    }
  }

  /// Deletes the device key. Reserved for explicit re-enrollment/reset flows.
  Future<bool> deleteKey() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>('deleteKey');
      if (result == null) return false;
      final map = result.map((k, v) => MapEntry(k.toString(), v));
      return map['deleted'] as bool? ?? false;
    } on PlatformException catch (e) {
      throw DeviceKeyException(e.code, e.message ?? 'deleteKey failed.', e);
    } catch (_) {
      return false;
    }
  }

  /// Computes the device fingerprint as:
  /// `sha256:` + lowercase hexadecimal SHA-256 of the 65-byte uncompressed EC point.
  /// Never hashes the PEM or SPKI DER.
  static String computeDeviceFingerprint(Uint8List pointBytes) {
    _validatePoint(pointBytes);
    final digest = crypto.sha256.convert(pointBytes);
    return 'sha256:${digest.toString()}';
  }

  static Uint8List _decodeAndValidatePoint(String pointBase64) {
    Uint8List bytes;
    try {
      bytes = Uint8List.fromList(base64.decode(pointBase64));
    } catch (e) {
      throw DeviceKeyException('UNSUPPORTED_DEVICE', 'Invalid Base64 encoding for public key point: $e', e);
    }
    _validatePoint(bytes);
    return bytes;
  }

  static void _validatePoint(Uint8List bytes) {
    if (bytes.length != 65) {
      throw DeviceKeyException(
        'UNSUPPORTED_DEVICE',
        'Invalid uncompressed EC point length: expected 65 bytes, got ${bytes.length}.',
      );
    }
    if (bytes[0] != 0x04) {
      throw DeviceKeyException(
        'UNSUPPORTED_DEVICE',
        'Invalid uncompressed EC point prefix: expected 0x04, got 0x${bytes[0].toRadixString(16)}.',
      );
    }
  }
}
