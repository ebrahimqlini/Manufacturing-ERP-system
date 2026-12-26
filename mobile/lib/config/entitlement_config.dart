/// Build-time trust configuration for signed subscription entitlements.
///
/// The production issuer public key must be supplied at build time:
///
/// ```
/// flutter build apk --debug \
///   --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=<base64-ed25519-public-key> \
///   --dart-define=ENTITLEMENT_ISSUER_ID=platform-admin
/// ```
///
/// The private seed is never compiled into the app. An administrator imports
/// it into platform secure storage on the administrator device. When no public
/// key is configured, platform administration refuses to unlock and the owner
/// import screen reports that the build is not trust-configured.
class EntitlementConfig {
  const EntitlementConfig._();

  static const String issuerPublicKey = String.fromEnvironment(
    'ENTITLEMENT_ISSUER_PUBLIC_KEY',
    defaultValue: '',
  );

  /// Optional previous issuer public key accepted during a planned rotation.
  ///
  /// Rotation procedure: build and distribute a release that lists the old key
  /// here and the new key in [issuerPublicKey]; keep signing until every
  /// managed device has that release; then ship a later release with this
  /// define removed. The owner device accepts either pinned key, so existing
  /// packages remain verifiable during the overlap. No private key is involved
  /// and no trust is extended to an arbitrary key.
  static const String issuerPublicKeyPrevious = String.fromEnvironment(
    'ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS',
    defaultValue: '',
  );

  static const String issuerId = String.fromEnvironment(
    'ENTITLEMENT_ISSUER_ID',
    defaultValue: 'platform-admin',
  );

  /// Pinned issuer keys this build will accept, in trust order.
  static List<String> get trustedIssuerPublicKeys => [
    if (issuerPublicKey.trim().isNotEmpty) issuerPublicKey.trim(),
    if (issuerPublicKeyPrevious.trim().isNotEmpty)
      issuerPublicKeyPrevious.trim(),
  ];

  /// Approved default offline grace: exactly 3 calendar days after the
  /// inclusive subscription end date. Protection stops at 00:00 UTC on the
  /// day after that. It can be overridden at build time through this define,
  /// but 3 days is the documented production default.
  static const int offlineGraceDays = int.fromEnvironment(
    'SUBSCRIPTION_OFFLINE_GRACE_DAYS',
    defaultValue: 3,
  );

  static const int passwordIterations = int.fromEnvironment(
    'SUBSCRIPTION_PASSWORD_ITERATIONS',
    defaultValue: 120000,
  );

  static const int packageIterations = int.fromEnvironment(
    'SUBSCRIPTION_PACKAGE_ITERATIONS',
    defaultValue: 120000,
  );

  static bool get isTrustConfigured => issuerPublicKey.trim().isNotEmpty;
}
