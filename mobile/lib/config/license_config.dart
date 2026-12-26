/// License Server configuration for the Flutter mobile app.
///
/// The server URL can be set at build time via dart-define or at runtime
/// via SharedPreferences. The app works offline-first: license validation
/// happens when online, and a signed license lease is cached for offline use.

import 'package:flutter/foundation.dart';

/// Build-time configuration for the license server.
class LicenseConfig {
  /// Base URL of the License Server (e.g., http://localhost:8000 or https://xxx.zrok.io).
  /// Can be overridden at build time with --dart-define=LICENSE_SERVER_URL=...
  static const String serverUrl = String.fromEnvironment(
    'LICENSE_SERVER_URL',
    defaultValue: 'http://localhost:8000',
  );

  /// Current app version code (must match what's registered in the License Server).
  static const int appVersionCode = 1;

  /// Current app version name.
  static const String appVersionName = '1.0.0';

  /// Offline grace period in days (default 3, matching the License Server).
  static const int offlineGraceDays = 3;

  /// Maximum days a signed license lease is valid without server re-check
  /// (default 14, matching the License Server).
  static const int leaseDurationDays = 14;

  /// Ed25519 public verification key (base64-encoded PEM) for verifying
  /// license lease signatures from the server. This must match the server's
  /// signing key. Set at build time via dart-define.
  static const String publicVerificationKeyB64 = String.fromEnvironment(
    'LICENSE_PUBLIC_KEY_B64',
    defaultValue: '',
  );

  /// Issuer ID that signed the license leases.
  static const String issuerId = String.fromEnvironment(
    'LICENSE_ISSUER_ID',
    defaultValue: 'platform-admin',
  );

  /// Whether license validation is enforced. When false, the app runs without
  /// checking the license (for development/debug only).
  static const bool enforceLicense = bool.fromEnvironment(
    'LICENSE_ENFORCE',
    defaultValue: kReleaseMode,
  );
}
