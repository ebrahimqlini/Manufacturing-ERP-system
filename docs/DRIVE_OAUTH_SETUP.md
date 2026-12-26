# Google Drive / Google Identity Services setup

## Current implementation

Google Drive is **only** an optional destination and restore source for an
already-encrypted portable `.mfb` backup. It is not a backend, not real-time
database sync, not a merge protocol, and not a subscription authority.

The backup file is a portable envelope v2
(`format = paper-erp-portable-backup`, `envelopeVersion = 2`). Its relational
payload is encrypted with a random 256-bit DEK using AES-256-GCM. The DEK is
wrapped with a KEK derived from the dedicated **Backup Password** using
PBKDF2-HMAC-SHA256 (120,000 iterations) and a random per-backup salt. The
envelope carries the salt, both nonces, algorithm identifiers, iteration count,
wrapped DEK, and authentication tags. A second device needs only the backup file
and that password — not Android Keystore state, a device ID, a previous local
key, or the device unlock/app password. The password itself is never written to
SQLite, preferences, logs, envelope metadata, or Drive filenames.

`BackupKeyService` keeps derived DEK/KEK/salt material in Android secure storage
only so WorkManager can create unattended snapshots after setup. A restored
device adopts the DEK from the verified backup via `adoptFromBackup`. Changing
the Backup Password keeps the same DEK, rewraps it under a new salt/KEK, and
forces republication of the current snapshot so the cloud copy is replaced only
after the new upload passes checksum verification. Previously exported copies
still require the password they were made with.

Authorization uses the Android Google Identity Services
`AuthorizationClient` through the local Flutter plugin
`mobile/plugins/drive_auth_android/`:

- `Identity.getAuthorizationClient(applicationContext).authorize(...)` is the
  silent path used by WorkManager, background calls, and restore. It returns a
  fresh short-lived access token while the user's `drive.file` grant remains
  available. No token is stored by this app.
- If Google returns a `PendingIntent`/`hasResolution()`, the plugin reports
  `AUTH_REQUIRED`. It **never** launches that intent from the background and
  never opens a UI from `applicationContext`.
- Interactive consent is only available from the attached foreground Activity
  (`SettingsScreen` → Connect) via `startIntentSenderForResult`. There is no
  browser redirect, custom URI scheme, `CallbackActivity`, PKCE exchange, code
  exchange, client secret, refresh token, login hint, or backend server.
- A Drive `401` clears that rejected token with `clearToken()` and retries once
  with a new silent token. It cannot loop.
- Disconnect requires explicit confirmation, then calls `revokeAccess()`. This
  revokes **all** scopes this user granted to the app and clears Google's local
  token cache. Only the cached account label is deleted locally; the local
  backup and the existing Drive file are not deleted.

`mobile/lib/services/drive_backup_service.dart` keeps the Drive v3 `drive.file`
list/upload/download/delete implementation. Upload is accepted only after
Drive reports the matching SHA-256; the previous Drive backup is deleted only
after that verification. Downloads are re-verified before their text is
returned. 401/403/404/429/5xx and network failures map to honest error codes.
Exactly one current cloud backup is kept.

`mobile/lib/services/drive_restore_service.dart` implements the full restore
path from the owner's Backup & restore screen:

1. Require `GOOGLE_DRIVE_ENABLED=true` and a stored account label.
2. Use silent GIS authorization to list backups and pick the newest one.
3. Download to a temporary, non-`.mfb` file and verify the checksum.
4. Inspect format, format/schema version, factory identity, and portable
   envelope shape **before** asking for the Backup Password. Legacy v1 files
   are explicitly labelled non-portable and cannot be restored here.
5. Validate and decrypt the envelope with the typed password; no database write
   happens before this passes.
6. Ask for explicit replace confirmation, adopt the portable key material, then
   run the existing transactional restore.
7. Delete the temporary file in `finally`. Any failure leaves the current
   database unchanged.

Consent/disconnect remain in the owner-only `SettingsScreen` row.
`OwnerBackupScreen` shows automatic snapshot status, Backup Password
create/change (password and confirmation together in one dialog, with a reveal
toggle on every field and inline mismatch/short-password feedback), local
restore, the legacy warning, and the Drive restore action.
The canonical encrypted snapshot is always written locally first, after every
journaled event and every 24 hours, on Wi-Fi or mobile data.

## External configuration still required

1. A Google Cloud project owned by the factory, with **Drive API enabled**.
2. An OAuth consent screen named `Manufacturing ERP`, with the
   `https://www.googleapis.com/auth/drive.file` scope and the test user(s)
   added. Google may require verification for a wider audience.
3. An **Android OAuth client**, not a Web client:
   - Package name: `com.paperfactory.erp.paper_factory_mobile`
   - Release SHA-1: `1E:EE:A5:B4:B0:A1:65:B9:9A:C0:C7:B8:1E:10:D9:B1:91:6E:4B:76`
   - Alias recorded locally: `factory-release-testing`
     (DN `CN=Factory Release Testing, OU=QA, O=Paper Factory, L=Local, ST=Local, C=US`).
     This is test-release signing material, not a production keystore handoff.
   - If you run a debug-signed APK, register its own debug SHA-1 too.
4. No redirect URI, custom scheme, client ID, client secret, or login hint is
   supplied to the app. `DriveConfig` is only a build-time enable/disable gate.

### Build-time configuration

`mobile/lib/config/drive_config.dart` reads one dart-define. The release command
verified in this checkout was:

```powershell
flutter build apk --release `
  --dart-define=GOOGLE_DRIVE_ENABLED=true `
  --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=CG5VnoLWMnpANGcOSucRZZwPOCMwFi6QhcHYV6Xn5BQ= `
  --dart-define=ENTITLEMENT_ISSUER_ID=platform-admin
```

The default is `false`; builds without that flag honestly report Drive as not
configured while local encrypted backup/restore keeps working.

`APP_VERSION` is optional metadata recorded in the backup manifest. Keep
`android/key.properties`, `*.keystore`, and `*.jks` outside Git.

### sync_state behaviour

`sync_state.status` has a CHECK constraint
(`NEVER_SYNCED`, `SYNCED`, `PENDING`, `CONFLICT`, `ERROR`), so an authorization
failure is recorded as `status = 'ERROR'` with `last_error = 'authRequired'`.
It is deliberately not treated as a transient 15-minute retry: the journal row
stays `PENDING`, the local snapshot remains valid, and the next foreground open
or 24-hour task tries again after the owner reconnects.

## Tests: mocked vs real device

`flutter test` covers, with fakes/mocks only:

- silent token acquisition and no fallback to interactive consent;
- `AUTH_REQUIRED` propagation from the plugin bridge;
- 401 → clear rejected token → one silent renewal;
- interrupted upload preserving the previously verified Drive file;
- portable envelope decrypt across two isolated in-process fixtures;
- wrong password, bad authentication tag, corrupt/missing envelope fields,
  unsupported envelope version, and legacy non-portable rejection;
- failed download/list, cancelled confirmation, failed validation, auth-required
  restore, and successful Drive restore through the owner UI;
- disconnect/revocation and label clearing;
- generated registrant registration for the main engine and WorkManager's
  `FlutterEngine(applicationContext)` background engine.

The test file also lists explicit **skipped** real-device scenarios. None of
them has been executed here: no live Google account grant, no background
authorization on a real device, no real Drive upload, and no real device-A →
device-B restore is claimed.

## Live acceptance checklist (not yet performed)

1. Build a release APK with `GOOGLE_DRIVE_ENABLED=true` and the registered
   release SHA-1.
2. Sign in on a physical Android device with the test account and grant
   `drive.file` from the Settings screen.
3. Create a Backup Password on device A, trigger a journaled event, and confirm
   a new encrypted portable v2 file reaches Drive with no UI/crash.
4. On device B, install the app, connect the same Drive account, enter **only**
   the Backup Password, confirm replacement, and verify the restored business
   data matches device A. Confirm future automatic snapshots on B work.
5. Repeat with a wrong password, a corrupted download, an old v1 file, and a
   cancelled confirmation; confirm the database is unchanged and temp files are
   removed.
6. Lock the device, trigger a journaled event, and confirm background upload
   still works without a UI.
7. Confirm `last_error = 'authRequired'` when the grant is removed, no UI
   launches in the background, and local backup remains intact.
8. Revoke/expire the access token and confirm one silent retry after
   `clearToken()`.
9. Interrupt the network during upload and confirm the old verified Drive file
   is still present and no success is reported.
10. Change the Backup Password and confirm the old cloud copy is not deleted
    until the newly wrapped snapshot is uploaded and checksum-verified.
11. Disconnect with confirmation and confirm all granted scopes are revoked and
    cached tokens are cleared; existing files are not deleted.

## Do not do

- Do not add a refresh token, client secret, backend token exchange, custom URI
  scheme, `CallbackActivity`, or `flutter_web_auth_2` back into this flow.
- Do not launch a `PendingIntent` from WorkManager or any background context.
- Do not upload plaintext SQLite, credentials, entitlement private keys, the
  Backup Password, the plain DEK, or tokens.
- Do not present Drive as real-time multi-device database synchronization.
- Do not claim live authorization, upload, or cross-device restore success until
  the device checklist above has actually run.
