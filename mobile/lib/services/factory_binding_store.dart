import 'dart:convert';

import 'secret_store.dart';

/// Failure of the persisted factory binding.
///
/// Codes: `storage_failure`, `malformed`, `invalid`.
class FactoryBindingException implements Exception {
  const FactoryBindingException(this.code, this.message, [this.cause]);

  final String code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'FactoryBindingException($code): $message';
}

/// The factory identity the server resolved from this device's enrollment
/// token at activation time.
class FactoryBinding {
  const FactoryBinding({
    required this.factoryAccountId,
    required this.factoryUsername,
    required this.deviceFingerprint,
    required this.boundAt,
  });

  final int factoryAccountId;
  final String factoryUsername;
  final String deviceFingerprint;
  final DateTime boundAt;
}

/// Secure, versioned storage of the server-issued factory identity.
///
/// This is what makes the APK factory-agnostic: the factory is learned from the
/// validated enrollment response (server-side token lookup), never from a
/// build-time constant. Offline Lease verification checks the signed Lease
/// against this binding.
class FactoryBindingStore {
  FactoryBindingStore({required SecretStore secretStore})
      : _secretStore = secretStore;

  static const String storageKey = 'paperfactory.factory.binding.v1';
  static const String storageFormat = 'paperfactory-factory-binding';
  static const int storageVersion = 1;

  final SecretStore _secretStore;

  Future<FactoryBinding?> read() async {
    final String? raw;
    try {
      raw = await _secretStore.read(storageKey);
    } catch (error) {
      throw FactoryBindingException(
        'storage_failure',
        'Secure storage read failed.',
        error,
      );
    }
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Binding is not a JSON object.');
      }
      if (decoded['format'] != storageFormat) {
        throw const FormatException('Unknown binding format.');
      }
      if (decoded['version'] != storageVersion) {
        throw const FormatException('Unsupported binding version.');
      }
      final factoryId = decoded['factory_account_id'];
      final username = decoded['factory_username'];
      final device = decoded['device_fingerprint'];
      final boundAt = decoded['bound_at'];
      if (factoryId is! int ||
          factoryId <= 0 ||
          username is! String ||
          username.isEmpty ||
          device is! String ||
          device.isEmpty ||
          boundAt is! String) {
        throw const FormatException('Incomplete binding.');
      }
      return FactoryBinding(
        factoryAccountId: factoryId,
        factoryUsername: username,
        deviceFingerprint: device,
        boundAt: DateTime.parse(boundAt).toUtc(),
      );
    } catch (error) {
      throw FactoryBindingException(
        'malformed',
        'The stored factory binding is corrupted.',
        error,
      );
    }
  }

  Future<void> save({
    required int factoryAccountId,
    required String factoryUsername,
    required String deviceFingerprint,
    DateTime? boundAt,
  }) async {
    if (factoryAccountId <= 0 ||
        factoryUsername.isEmpty ||
        deviceFingerprint.isEmpty) {
      throw const FactoryBindingException(
        'invalid',
        'A complete factory binding is required.',
      );
    }
    final wrapper = jsonEncode({
      'format': storageFormat,
      'version': storageVersion,
      'factory_account_id': factoryAccountId,
      'factory_username': factoryUsername,
      'device_fingerprint': deviceFingerprint,
      'bound_at': (boundAt ?? DateTime.now().toUtc()).toUtc().toIso8601String(),
    });
    try {
      await _secretStore.write(storageKey, wrapper);
    } catch (error) {
      throw FactoryBindingException(
        'storage_failure',
        'Secure storage write failed.',
        error,
      );
    }
  }

  Future<void> clear() async {
    try {
      await _secretStore.delete(storageKey);
    } catch (error) {
      throw FactoryBindingException(
        'storage_failure',
        'Secure storage delete failed.',
        error,
      );
    }
  }
}
