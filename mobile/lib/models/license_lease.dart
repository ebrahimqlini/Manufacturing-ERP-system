import 'dart:convert';

/// Typed immutable model matching the exact Phase 4B lease response and payload.
class LicenseLeaseModel {
  final String schema;
  final int schemaVersion;
  final String algorithm;
  final String issuer;
  final String kid;
  final int factoryAccountId;
  final String factoryUsername;
  final int subscriptionPeriodId;
  final String deviceFingerprint;
  final DateTime issuedAt;
  final DateTime validatedAt;
  final String subscriptionStartsOn;
  final String subscriptionEndsOn;
  final DateTime graceEndsAt;
  final DateTime leaseExpiresAt;

  const LicenseLeaseModel({
    required this.schema,
    required this.schemaVersion,
    required this.algorithm,
    required this.issuer,
    required this.kid,
    required this.factoryAccountId,
    required this.factoryUsername,
    required this.subscriptionPeriodId,
    required this.deviceFingerprint,
    required this.issuedAt,
    required this.validatedAt,
    required this.subscriptionStartsOn,
    required this.subscriptionEndsOn,
    required this.graceEndsAt,
    required this.leaseExpiresAt,
  });

  /// Parse from JSON map (the signed payload map).
  factory LicenseLeaseModel.fromJson(Map<String, dynamic> json) {
    return LicenseLeaseModel(
      schema: _requireString(json, 'schema'),
      schemaVersion: _requireInt(json, 'schema_version'),
      algorithm: _requireString(json, 'algorithm'),
      issuer: _requireString(json, 'issuer'),
      kid: _requireString(json, 'kid'),
      factoryAccountId: _requireInt(json, 'factory_account_id'),
      factoryUsername: _requireString(json, 'factory_username'),
      subscriptionPeriodId: _requireInt(json, 'subscription_period_id'),
      deviceFingerprint: _requireString(json, 'device_fingerprint'),
      issuedAt: _parseUtcTimestamp(json, 'issued_at'),
      validatedAt: _parseUtcTimestamp(json, 'validated_at'),
      subscriptionStartsOn: _requireString(json, 'subscription_starts_on'),
      subscriptionEndsOn: _requireString(json, 'subscription_ends_on'),
      graceEndsAt: _parseUtcTimestamp(json, 'grace_ends_at'),
      leaseExpiresAt: _parseUtcTimestamp(json, 'lease_expires_at'),
    );
  }

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'schema_version': schemaVersion,
        'algorithm': algorithm,
        'issuer': issuer,
        'kid': kid,
        'factory_account_id': factoryAccountId,
        'factory_username': factoryUsername,
        'subscription_period_id': subscriptionPeriodId,
        'device_fingerprint': deviceFingerprint,
        'issued_at': _formatUtc(issuedAt),
        'validated_at': _formatUtc(validatedAt),
        'subscription_starts_on': subscriptionStartsOn,
        'subscription_ends_on': subscriptionEndsOn,
        'grace_ends_at': _formatUtc(graceEndsAt),
        'lease_expires_at': _formatUtc(leaseExpiresAt),
      };

  static String _requireString(Map<String, dynamic> json, String key) {
    final val = json[key];
    if (val is! String || val.isEmpty) {
      throw FormatException('Missing or invalid required string field: "$key"');
    }
    return val;
  }

  static int _requireInt(Map<String, dynamic> json, String key) {
    final val = json[key];
    if (val is! int) {
      throw FormatException('Missing or invalid required integer field: "$key"');
    }
    return val;
  }

  static DateTime _parseUtcTimestamp(Map<String, dynamic> json, String key) {
    final val = json[key];
    if (val is! String || val.isEmpty) {
      throw FormatException('Missing or invalid timestamp field: "$key"');
    }
    // Require strict UTC format: YYYY-MM-DDTHH:MM:SSZ
    if (!val.endsWith('Z')) {
      throw FormatException('Timestamp "$key" must be in UTC ending with "Z": "$val"');
    }
    try {
      final parsed = DateTime.parse(val);
      return parsed.toUtc();
    } catch (e) {
      throw FormatException('Malformed UTC timestamp in "$key": "$val"');
    }
  }

  static String _formatUtc(DateTime dt) {
    return dt.toUtc().toIso8601String().replaceAll(RegExp(r'\.\d+Z$'), 'Z');
  }
}

/// Models the complete response envelope containing payload, canonical bytes, and signature.
class LicenseLeaseResponse {
  final int schemaVersion;
  final String algorithm;
  final String keyId;
  final Map<String, dynamic> payload;
  final String canonicalPayloadB64;
  final String signature;
  final DateTime leaseExpiresAt;
  final LicenseLeaseModel leaseModel;

  const LicenseLeaseResponse({
    required this.schemaVersion,
    required this.algorithm,
    required this.keyId,
    required this.payload,
    required this.canonicalPayloadB64,
    required this.signature,
    required this.leaseExpiresAt,
    required this.leaseModel,
  });

  factory LicenseLeaseResponse.fromJson(Map<String, dynamic> json) {
    final payloadMap = Map<String, dynamic>.from(json['payload'] ?? {});
    final schemaVersion = LicenseLeaseModel._requireInt(json, 'schema_version');
    if (schemaVersion != 1) {
      throw FormatException(
        'Unsupported Lease envelope schema version: $schemaVersion',
      );
    }
    return LicenseLeaseResponse(
      schemaVersion: schemaVersion,
      algorithm: LicenseLeaseModel._requireString(json, 'algorithm'),
      keyId: LicenseLeaseModel._requireString(json, 'key_id'),
      payload: payloadMap,
      canonicalPayloadB64: LicenseLeaseModel._requireString(json, 'canonical_payload_b64'),
      signature: LicenseLeaseModel._requireString(json, 'signature'),
      leaseExpiresAt: LicenseLeaseModel._parseUtcTimestamp(json, 'lease_expires_at'),
      leaseModel: LicenseLeaseModel.fromJson(payloadMap),
    );
  }
}
