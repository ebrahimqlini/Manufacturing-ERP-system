/// Build-time Google Drive gate.
///
/// Google Identity Services `AuthorizationClient` does not need a client id,
/// redirect URI, client secret, login hint, custom URI scheme, PKCE exchange,
/// or refresh token in the app. The Android OAuth client is registered in
/// Google Cloud Console with this app's package name and signing SHA-1.
///
/// Drive remains opt-in so builds without that external Console setup report
/// an honest "not configured" state while local backups stay fully usable.
///
/// ```
/// flutter build apk --release \
///   --dart-define=GOOGLE_DRIVE_ENABLED=true
/// ```
class DriveConfig {
  const DriveConfig._();

  static const bool isDriveEnabled = bool.fromEnvironment(
    'GOOGLE_DRIVE_ENABLED',
    defaultValue: false,
  );
}
