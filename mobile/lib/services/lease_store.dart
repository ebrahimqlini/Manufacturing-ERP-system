import 'dart:convert';

import '../models/license_lease.dart';
import 'secret_store.dart';

/// Failure of secure Lease storage.
///
/// [code] is stable and machine readable:
/// - `storage_failure`: the underlying secure store threw.
/// - `malformed_storage`: the storage envelope is not the expected structure.
/// - `unsupported_version`: the storage envelope version is not supported.
/// - `malformed_lease`: the stored Lease envelope is not a valid Phase 4B
///   response.
class LeaseStoreException implements Exception {
  const LeaseStoreException(this.code, this.message, [this.cause]);

  final String code;
  final String message;
  final Object? cause;

  @override
  String toString() => 'LeaseStoreException($code): $message';
}

/// Public, non-secret metadata of a stored Lease.
class StoredLeaseMetadata {
  const StoredLeaseMetadata({
    required this.storageVersion,
    required this.keyId,
    required this.algorithm,
    required this.schemaVersion,
    required this.leaseExpiresAt,
  });

  final int storageVersion;
  final String keyId;
  final String algorithm;
  final int schemaVersion;
  final DateTime leaseExpiresAt;
}

/// A stored Lease envelope.
///
/// [rawEnvelopeJson] is the exact text received from the server. It is the
/// cryptographic source of truth; [envelope] is a parsed view for inspection
/// and must never be re-serialized to replace it.
class StoredLease {
  const StoredLease({
    required this.rawEnvelopeJson,
    required this.envelope,
    required this.metadata,
  });

  final String rawEnvelopeJson;
  final Map<String, dynamic> envelope;
  final StoredLeaseMetadata metadata;

  LicenseLeaseResponse toResponse() => LicenseLeaseResponse.fromJson(envelope);
}

enum LeaseStorageState { empty, stored, corrupted }

/// Non-secret status of the Lease storage slot.
class LeaseStoreStatus {
  const LeaseStoreStatus({
    required this.state,
    this.storageVersion,
    this.keyId,
    this.leaseExpiresAt,
  });

  final LeaseStorageState state;
  final int? storageVersion;
  final String? keyId;
  final DateTime? leaseExpiresAt;

  bool get hasStoredLease => state == LeaseStorageState.stored;
}

/// Versioned, secure storage for the original signed Lease envelope.
///
/// ## Storage format (version 1)
///
/// One value in [SecretStore] (backed by `flutter_secure_storage`) under the
/// namespaced key [storageKey]. The value is a JSON object:
///
/// ```json
/// {
///   "format": "paperfactory-lease-storage",
///   "version": 1,
///   "raw_envelope": "<exact server response text>"
/// }
/// ```
///
/// `raw_envelope` is the server's response text stored verbatim, so the signed
/// payload and signature are never reconstructed from a parsed model. Reading
/// validates the wrapper format and version, then structurally validates the
/// inner envelope (required fields, decodable Base64URL payload/signature)
/// without performing cryptographic verification; that belongs to
/// `LeaseVerifier`.
///
/// A future format change must bump [storageVersion] and be rejected by this
/// reader until an explicit migration exists.
class LeaseStore {
  LeaseStore({required SecretStore secretStore}) : _secretStore = secretStore;

  static const String storageKey = 'paperfactory.lease.envelope.v1';
  static const String storageFormat = 'paperfactory-lease-storage';
  static const int storageVersion = 1;

  final SecretStore _secretStore;

  /// Persists the exact envelope text, replacing any previous value.
  Future<void> saveRawEnvelope(String rawEnvelopeJson) async {
    final Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(rawEnvelopeJson);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('The Lease envelope is not a JSON object.');
      }
      envelope = decoded;
      final response = LicenseLeaseResponse.fromJson(envelope);
      _decodeBase64Url(response.canonicalPayloadB64);
      _decodeBase64Url(response.signature);
      jsonDecode(
        utf8.decode(_decodeBase64Url(response.canonicalPayloadB64)),
      );
    } catch (error) {
      throw LeaseStoreException(
        'malformed_lease',
        'The Lease envelope is not a valid Phase 4B response.',
        error,
      );
    }

    final wrapper = jsonEncode({
      'format': storageFormat,
      'version': storageVersion,
      'raw_envelope': rawEnvelopeJson,
    });
    try {
      await _secretStore.write(storageKey, wrapper);
    } catch (error) {
      throw LeaseStoreException(
        'storage_failure',
        'Secure storage write failed.',
        error,
      );
    }
  }

  /// Reads and validates the stored Lease, or returns null when empty.
  Future<StoredLease?> read() async {
    final String? raw;
    try {
      raw = await _secretStore.read(storageKey);
    } catch (error) {
      throw LeaseStoreException(
        'storage_failure',
        'Secure storage read failed.',
        error,
      );
    }
    if (raw == null || raw.isEmpty) return null;

    final Map<String, dynamic> wrapper;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Storage envelope is not a JSON object.');
      }
      wrapper = decoded;
    } catch (error) {
      throw LeaseStoreException(
        'malformed_storage',
        'The stored Lease envelope is corrupted.',
        error,
      );
    }

    if (wrapper['format'] != storageFormat) {
      throw const LeaseStoreException(
        'malformed_storage',
        'The stored Lease envelope has an unknown format.',
      );
    }
    final version = wrapper['version'];
    if (version is! int) {
      throw const LeaseStoreException(
        'malformed_storage',
        'The stored Lease envelope has no valid version.',
      );
    }
    if (version != storageVersion) {
      throw LeaseStoreException(
        'unsupported_version',
        'Stored Lease version $version is not supported (expected $storageVersion).',
      );
    }
    final rawEnvelope = wrapper['raw_envelope'];
    if (rawEnvelope is! String || rawEnvelope.isEmpty) {
      throw const LeaseStoreException(
        'malformed_storage',
        'The stored Lease envelope has no raw Lease content.',
      );
    }

    final Map<String, dynamic> envelope;
    final LicenseLeaseResponse response;
    try {
      final decoded = jsonDecode(rawEnvelope);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Stored Lease is not a JSON object.');
      }
      envelope = decoded;
      response = LicenseLeaseResponse.fromJson(envelope);
      _decodeBase64Url(response.canonicalPayloadB64);
      _decodeBase64Url(response.signature);
    } catch (error) {
      throw LeaseStoreException(
        'malformed_lease',
        'The stored Lease envelope is truncated or corrupted.',
        error,
      );
    }

    return StoredLease(
      rawEnvelopeJson: rawEnvelope,
      envelope: envelope,
      metadata: StoredLeaseMetadata(
        storageVersion: version,
        keyId: response.keyId,
        algorithm: response.algorithm,
        schemaVersion: response.schemaVersion,
        leaseExpiresAt: response.leaseExpiresAt,
      ),
    );
  }

  /// Removes the stored Lease. Idempotent.
  Future<void> clear() async {
    try {
      await _secretStore.delete(storageKey);
    } catch (error) {
      throw LeaseStoreException(
        'storage_failure',
        'Secure storage delete failed.',
        error,
      );
    }
  }

  /// Inspects the slot without exposing signed content.
  ///
  /// Corrupted data is reported as [LeaseStorageState.corrupted]; a storage
  /// failure is rethrown as [LeaseStoreException] because it cannot be
  /// distinguished from an empty slot safely.
  Future<LeaseStoreStatus> status() async {
    try {
      final stored = await read();
      if (stored == null) {
        return const LeaseStoreStatus(state: LeaseStorageState.empty);
      }
      return LeaseStoreStatus(
        state: LeaseStorageState.stored,
        storageVersion: stored.metadata.storageVersion,
        keyId: stored.metadata.keyId,
        leaseExpiresAt: stored.metadata.leaseExpiresAt,
      );
    } on LeaseStoreException catch (error) {
      if (error.code == 'storage_failure') rethrow;
      return const LeaseStoreStatus(state: LeaseStorageState.corrupted);
    }
  }

  static List<int> _decodeBase64Url(String value) {
    final text = value.trim();
    if (text.isEmpty) {
      throw const FormatException('empty base64url value');
    }
    final padding = (4 - text.length % 4) % 4;
    return base64Url.decode(text + '=' * padding);
  }
}
