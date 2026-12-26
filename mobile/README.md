# Manufacturing ERP — Flutter offline-first transition

The app opens a local SQLite database and contains selected local inventory,
purchasing, production, sales, expense, owner-account, and subscription
workflows. It is still an incomplete offline-first transition: legacy
employee/customer authentication and several screens continue to call the Django
API. Do not claim those paths work offline, and do not start a Django server or
connect to a production database as part of local workflow development. The
owner subscription path is local after provisioning and is documented below. See
[`../OFFLINE_FIRST_ARCHITECTURE.md`](../OFFLINE_FIRST_ARCHITECTURE.md)
and [`../docs/REQUIREMENTS_TRACEABILITY.md`](../docs/REQUIREMENTS_TRACEABILITY.md)
for verified scope and remaining work.

## Requirements

- Flutter 3.47.8 / Dart 3.13.7 (the verified toolchain).
- Android SDK with the NDK version required by Flutter (`28.2.13676358` at the
  time of verification) and CMake `3.22.1`.
- Flutter's supported Android toolchain for local application builds.
- A reachable Django API is still needed for the legacy employee/customer
  login and API-backed screens. The local owner subscription path does not need
  a server after the administrator-issued package is imported.
- For a trust-configured build, supply the pinned entitlement issuer public key:
  `--dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=<base64-ed25519-public-key>`.
  Never put the private signing seed in source, build arguments, logs, or the
  repository. Without a pinned key, platform administration and package import
  deliberately refuse to operate.

The Android app uses `minSdkVersion 24`, `targetSdkVersion 36`, and disables
Android application backups.

## Configure the backend URL

The default emulator URL is:

```text
http://10.0.2.2:8000/api/v1/
```

`10.0.2.2` is the Android emulator alias for the host machine. Use the host
machine's LAN address for a physical device, or the HTTPS API host in
production. The URL is editable in the app settings and is validated before it
is saved. Debug builds default to the Android emulator and show development
presets. Release builds have no default backend URL and hide those presets; set
the HTTPS endpoint through release configuration with
`--dart-define=API_BASE_URL=https://<your-api-host>/api/v1`, or configure an
HTTPS URL in Settings after installation. No production host is committed.
Both of these forms are accepted in debug builds and normalized to one
`/api/v1` segment:

```text
http://10.0.2.2:8000/
http://10.0.2.2:8000/api/v1/
```

Cleartext HTTP is enabled only in the debug Android manifest. Release builds
use Android's default cleartext block and the app rejects non-HTTPS URLs.

Never put credentials, tokens, or production secrets in source files, build
arguments, or checked-in configuration.

## Legacy API-backed roles

The token response contains only the token. The app then calls
`GET /api/v1/auth/me/` and uses the server-derived effective role:

- **Owner:** active superuser or member of Django group `ERP Owners`.
- **Operational employee:** active staff user in `ERP Operational Staff` with the
  required model permissions.
- **Customer:** active non-staff user linked to an active customer.

`is_staff=True` alone grants no owner or employee API role. Assign groups and
permissions explicitly in Django admin before signing in. A failed profile
request or any `401` from an authenticated API request clears the stored token
and in-memory authenticated user. Expected login or customer registration
failures use unauthenticated requests and do not clear a saved session.

## Token storage

Authentication tokens are persisted through `flutter_secure_storage`, using the
Android Keystore-backed secure store. Tests inject `InMemoryTokenStore`; there is
no plaintext token fallback and tokens are not stored in `shared_preferences`.
Language and API base URL are non-secret preferences.

Owner local sessions use a random 256-bit token in the same secure store; SQLite
stores only its SHA-256 hash. The platform-administrator Ed25519 signing seed, if
imported on an administrator device, also lives only in secure storage. Password
verifiers are PBKDF2-HMAC-SHA256 (salt, hash, iterations); raw passwords are
never stored in SQLite, audit rows, packages, logs, or exports.

## Owner account and subscription exchange

The no-server workflow uses manually exchanged packages:

1. The platform administrator unlocks administration on a separate device with
   the administrator passphrase and the Ed25519 seed that matches the
   build-pinned public key.
2. The administrator creates an owner account (owner name, email, factory name,
   initial password, subscription start/end), activates it, and gives the owner
   the package text, transfer passphrase, email, and password through separate
   channels.
3. On the factory device, the owner imports the provisioning package. The app
   verifies the pinned issuer signature, account/factory/email binding, package
   format, revision, replay state, and password verifier before creating the
   local factory profile and secure session.
4. Renewal and suspension packages are imported from the subscription screen.
   Only a verified package with a newer revision changes the local entitlement.
5. Expiration is derived from the inclusive end date plus the owner-approved
   `SUBSCRIPTION_OFFLINE_GRACE_DAYS` (default `3`). The end date and the three
   following calendar days are protected; the fourth day is expired. Grace is
   derived from the stored end date daily, so relaunching the app, a failed
   import, or a device-clock change cannot restart or extend it. Suspension
   always overrides grace. When the local date passes the allowed boundary,
   protected owner-home navigation is replaced by a status/renewal screen.
   Factory data is retained.
6. **Clock integrity.** The device clock is not trusted as tamper-proof.
   `SubscriptionClockIntegrity` persists a monotonic observation floor in the
   platform secure store and evaluates expiry at `max(wall clock, floor)`, so
   rolling the clock back can never extend access. A backward jump larger than
   six hours is flagged as suspected manipulation, audited once per episode
   (`SUBSCRIPTION_CLOCK_BACKWARD`), and shown as a localized note on the
   subscription card. A package's verified `issued_at` is recorded as trusted
   evidence only when plausible (≤ wall clock + 48 h) and never advances time
   by itself. There is no hardware clock and no online time authority —
   clearing app data still removes both data and floor, an external
   reconstruction rather than silently extended access.
7. An offline device cannot receive a remote renewal or suspension until a valid
   package is actually imported. The UI shows “never synchronized” rather than
   pretending an update arrived.

`ENTITLEMENT_ISSUER_ID` defaults to `platform-admin`. The private key seed is
never compiled into the APK and is not present in this repository.

### Issuer-key rotation

A planned rotation uses two build-time defines for one overlap release:

```powershell
flutter build apk --release `
  --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=<new-public-key> `
  --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS=<old-public-key>
```

The owner device then accepts packages signed by either pinned key. After every
managed device has the overlap release, ship a later build without the previous
define. Unlock on the administrator device still requires the private seed that
matches the current pinned key. No private key material is stored in the
repository, APK, or SQLite. The full custody, recovery, and compromise procedure
is in [../docs/SIGNING_KEY_CUSTODY.md](../docs/SIGNING_KEY_CUSTODY.md).

## Local authorization, identity, catalog, and backup

- **Authorization.** `LocalAuthorizationService` resolves an explicit per-call
  actor, the interactive `LocalActorHolder`, or a test-only constructor fallback.
  Missing context, an unknown/inactive principal, a factory mismatch, or a
  missing grant is rejected. Owner sessions hold the `owner.full_access`
  wildcard; employee grants come only from the assignable list; customers hold
  only `catalog.view`. Guards run inside every public repository method, not only
  in the UI.
- **Invitations.** `LocalIdentityService` creates single-use, 24-hour,
  revocable invitations bound to a factory and an explicit permission list.
  Redeeming creates the `local_principals` row, grants, and PBKDF2 verifier in
  one transaction. Expired, revoked, and reused invitations are rejected.
  Escalation to the owner wildcard, identity administration, or platform
  authority is rejected. Local login is throttled to five failed attempts per
  subject per rolling ten minutes. This is device-local: an owner who can modify
  the app or database can bypass it.
- **Customer catalog.** `LocalCustomerCatalogRepository` returns only published,
  active products through `PublishedCatalogItem`, which has no cost, stock,
  supplier, employee, or note fields. Customer sessions cannot call internal
  master-data, inventory, production, finance, or report repositories.
- **Portable backup/restore.** `LocalBackupService` writes a portable envelope
  v2 (`paper-erp-portable-backup`, `envelopeVersion = 2`). A random 256-bit DEK
  seals the relational payload with AES-256-GCM; the DEK is wrapped with a KEK
  derived from the dedicated **Backup Password** via PBKDF2-HMAC-SHA256 and a
  random salt. The envelope carries the salt, nonces, algorithm identifiers,
  iteration count, wrapped DEK, and tags. A new device needs only the encrypted
  file and that password — no Android Keystore state, device ID, or prior local
  key. The Backup Password is separate from the device/app password; the
  password and plain DEK are never stored in SQLite, preferences, logs,
  filenames, or metadata. Only an allow-list of business tables is included;
  credentials, invitations, login attempts, sessions, platform/owner account,
  subscription/entitlement, and sync tables are excluded. Restore inspects the
  envelope shape before prompting, validates header/format/schema/factory and
  decrypts before any write, then replaces rows in one transaction with
  immutability triggers temporarily dropped/recreated. Corrupt, wrong-password,
  bad-tag, unsupported-version, wrong-factory, legacy, and interrupted restores
  leave the database unchanged. Local sign-in credentials are cleared by a
  restore because they are deliberately not backed up; employees need a fresh
  invitation. Pre-portable v1 files are explicitly labelled non-portable and
  require the original device's legacy key for local restore only.
- **File naming.** `createBackup` returns text and does not write or delete
  files. `backupFileName()` returns the single canonical `factory-backup.mfb`.
  `LocalBackupStorage.writeNew` writes to a `.tmp` sibling and atomically
  replaces that file in the app documents `backups/` directory, then `keepOnly`
  removes older `.mfb` files. Downloads for restore go to a separate
  non-`.mfb` temporary file and are deleted in `finally`; they never enter the
  backup list. `OwnerBackupScreen` exposes automatic snapshot status, Backup
  Password create/change, local restore, the legacy warning, and Drive restore;
  it never asks for a path.
- **Device file transfer (SAF).** `backup_transfer_service.dart` exports a
  local `.mfb` to a destination the user picks in the system "Save to" dialog
  and imports a `.mfb` picked in the system document picker, through the
  `paperfactory/backup_saf` MethodChannel in `MainActivity` (Android Storage
  Access Framework; no new pub dependencies). The destination is always
  user-selected, the platform picker itself requires confirmation before
  replacing an existing file, cancellation is reported honestly, and the local
  copy is never modified or deleted. Only the encrypted backup text crosses
  the channel; validation and restore confirmation remain in the normal
  backup pipeline.
- **Automatic encrypted snapshots.** `auto_sync_scheduler.dart` requests a
  WorkManager task after every journaled business event and registers the
  scheduled snapshot every 24 hours (no network constraint, so it works
  offline). `auto_sync_service.dart` reads every table inside one SQLite read
  transaction, then always writes the canonical local `.mfb` first using the
  cached portable `BackupEncryptionContext` (DEK/KEK/salt in secure storage,
  never the password). It uploads the same document to Drive only when
  `GOOGLE_DRIVE_ENABLED=true` and an account is connected. Exactly one cloud
  backup is kept: the previous remote copy is deleted only after a replacement
  upload passes SHA-256 verification. A Drive failure is never reported as
  success: the journal row stays `PENDING` and `sync_state` shows `ERROR` with
  `last_error = 'authRequired'` when consent is needed. `auto_sync_retry.dart`
  queues one deferred 15-minute retry only for transient failures, on Wi-Fi or
  mobile data. Changing the Backup Password rewraps the same DEK and forces
  republication before the old cloud copy is pruned. This is snapshot exchange,
  not real-time multi-device database synchronization.
- **Drive file exchange and restore.** `drive_backup_service.dart` keeps Drive
  v3 `drive.file` list/upload/download/delete with SHA-256 verification before
  success. `drive_restore_service.dart` lists the current backup, downloads it
  to a temporary file, inspects format/version/factory/envelope shape before
  prompting for the Backup Password, validates and decrypts before any database
  change, requires explicit replace confirmation, adopts the portable key
  material, runs the existing transaction, and cleans up the temp file on every
  path. Legacy v1 backups are rejected as non-portable. Authorization uses
  Google Identity Services `AuthorizationClient` through the local
  `drive_auth_android` Flutter plugin: the silent path uses
  `applicationContext` and no UI, while consent starts only from a foreground
  Activity. There is no refresh token, client secret, custom URI scheme, code
  exchange, or backend. Without the build flag Drive honestly reports "not
  configured". One owner-only `SettingsScreen` row handles connect and an
  explicitly confirmed disconnect (`revokeAccess()`). Live Drive and real
  background authorization/cross-device restore have not been verified on a
  device here.

## Implemented screens

- Login, role routing, splash restoration, Arabic/English localization, and RTL/LTR.
- Platform-administrator unlock, dashboard, searchable/filterable account list,
  account details, create/activate/suspend/renew actions, subscription history,
  issued-package dialog, and administrative audit history.
- Owner first-time provisioning and offline login from a signed package, secure
  session restore on relaunch, subscription status/gating, renewal/suspension
  import, and an explicit expired/suspended explanation that preserves data.
- Owner team management: local employee/customer accounts, activation and
  deactivation, employee permission editing, invitation creation/revocation, and
  one-time invitation code display.
- Owner backup/restore: dedicated Backup Password create/change, automatic
  portable v2 encrypted snapshot, local restore, legacy non-portable warning,
  and validated Google Drive restore with explicit replace confirmation. The
  single canonical local `.mfb` is atomically replaced and an exported copy can
  still be written to a user-chosen destination via the Android SAF bridge.
- Local employee sign-in, production order list/detail, operation progress,
  good/scrap results, measured material waste, material issues, finished-goods
  receipts, and completion.
- Local customer sign-in, published catalog and prices, and approved factory
  contact details. No delivery address, branch, order, order request, quotation,
  cart, checkout, or payment feature exists in the local customer path.
- Owner dashboard, costing periods, inventory/stock, sales, purchasing,
  production, costing, and monthly-profit views.
- Consolidated owner reports over the local ledger: stock balances, production
  good/scrap output, active measured waste, purchase orders, sales shipments,
  and monthly expenses/result. Missing expenses and incomplete COGS/profit are
  shown as unavailable, never as zero.
- Legacy API-backed screens remain for the preserved server login: employee
  counter/order screens and customer catalog/order-request/delivery-location
  screens. They are not used by the new local employee/customer routes.

The Android release build reads signing credentials only from
`android/key.properties`, which is excluded from Git together with `*.keystore`
and `*.jks`. When that file is absent, the release build is left unsigned; it no
longer falls back to the Android debug key. Create the file outside version
control with `storeFile`, `storePassword`, `keyAlias`, and `keyPassword`, and
never commit the keystore or its passwords. Without a supplied keystore and a
production issuer public key, a release APK is not production-ready.

Forms use IDs returned by the API for products, units, orders, requirements,
counters, and locations. Do not add hardcoded IDs or client-side business rules
that are not present on the backend.

## Commands

Run from this directory:

```powershell
flutter pub get
flutter analyze
flutter test --reporter compact
flutter build apk --debug `
  --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=<base64-ed25519-public-key> `
  --dart-define=ENTITLEMENT_ISSUER_ID=platform-admin
flutter build apk --release `
  --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=<production-public-key> `
  --dart-define=ENTITLEMENT_ISSUER_ID=platform-admin
```

Release builds require the externally supplied `android/key.properties` keystore
and a production issuer public key; both are external actions. The debug build
above may use a development public key.

Verified result at the latest handoff (2026-12-03):

- `dart format --set-exit-if-changed lib test`: `Formatted 136 files (0 changed)`.
- `flutter analyze`: `No issues found!`.
- `flutter test --concurrency=1`: **314 passed, 5 skipped**. This includes the
  portable-envelope/Drive-restore suite, the owner-UI Drive restore test, a
  widget test proving the password + confirmation dialog stays on one screen with
  two reveal toggles and reports a mismatch inline, and regression tests for
  restoring older backups whose table order or table set differs from the
  current schema. Two new tests cover the `production_order_components` table
  omission that caused local restore to fail with
  `FOREIGN KEY constraint failed (code 1811)` on `DELETE FROM production_orders`.
- Release APK built with `GOOGLE_DRIVE_ENABLED=true`, the pinned entitlement
  public key, and `ENTITLEMENT_ISSUER_ID=platform-admin`:
  `build/app/outputs/flutter-apk/app-release.apk` (69,216,270 bytes, SHA-256
  `7538DA85CEAA9F691392CDDC4FA3E1B4CE7E39D801FC37B275023FE200373CCE`). The
  signing fingerprint registered for this test-release build is listed in
  [`../docs/DRIVE_OAUTH_SETUP.md`](../docs/DRIVE_OAUTH_SETUP.md).

Replacing the previous canonical snapshot is required after installing this
build: snapshots written before this fix do not contain
`production_order_components`. Restoring one now succeeds, but the component rows
are cleared because the payload has none. A new snapshot includes them again.
- Not performed here: a real Android device-A/device-B restore, a live Google
  account grant, a live Drive upload/download, and a production-keystore
  rollout. In-process fixtures are not a substitute for those checks.

Historical verification (2026-11-06):

- `flutter pub get`: exit 0.
- `flutter analyze`: exit 0, no issues.
- `flutter test --concurrency=2 --timeout=120s`: exit 0, **216 tests passed**
  (190 prior plus 18 clock-integrity tests and 8 backup-transfer tests).
- `flutter test test/subscription_clock_integrity_test.dart`: 18 tests passed.
- `flutter test test/backup_transfer_test.dart`: 8 tests passed.
- `flutter test test/account_subscription_test.dart`: 54 tests passed
  (42 subscription tests plus 12 three-day-grace tests).
- `flutter test test/local_security_test.dart`: 29 tests passed.
- `flutter test test/local_team_and_drive_test.dart`: 18 tests passed.
- `flutter test test/local_costing_workflows_test.dart`: 7 tests passed in
  earlier isolation, including loss carry-forward.
- `flutter build apk --debug`: Flutter reported
  `√ Built build\app\outputs\flutter-apk\app-debug.apk`.
- Debug APK: `build/app/outputs/flutter-apk/app-debug.apk` (231,422,813 bytes,
  built 2026-11-06; SHA-256 `FE92701C…397F52`).
- `flutter build apk --release`: Flutter reported
  `√ Built build\app\outputs\flutter-apk\app-release.apk (63.3MB)`, so release
  AOT compilation completes on this host. The artifact is
  `build/app/outputs/flutter-apk/app-release.apk` (66,376,787 bytes) but it is
  **unsigned**: `apksigner verify` reports `DOES NOT VERIFY` /
  `Missing META-INF/MANIFEST.MF` because `android/key.properties` is absent. A
  signed release remains an external keystore action.
- `git diff --check`: clean; Git reported only existing LF→CRLF advisories.
- If a release build fails with `package dev.flutter.plugins.integration_test
  does not exist`, remove the gitignored
  `android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java`
  (or run `flutter clean`) so Flutter regenerates it without dev-only plugins.
  A preceding `flutter test`/`flutter analyze` can recreate the dev-inclusive
  version.
- Release builds also require a separately supplied HTTPS backend URL for the
  preserved legacy screens. Without `API_BASE_URL`, that legacy path starts
  unconfigured; local owner/employee/customer workflows do not use it.
- No Android device was connected, so device-level offline/relaunch and
  two-device package exchange remain untested here.

## Windows build notes

If the pub cache and project are on different Windows drives, Kotlin incremental
caches can fail with a `different roots` error. This project sets
`kotlin.incremental=false` in `android/gradle.properties` so local builds do not
depend on that cache behavior.

The Flutter Android build may install CMake automatically. If the NDK is
missing, install the exact version reported by the build. For this workspace:

```powershell
$sdk = Join-Path $env:LOCALAPPDATA 'Android\sdk'
& "$sdk\cmdline-tools\latest\bin\android.exe" sdk install 'ndk/28.2.13676358'
```

## Offline-first limitations

- A release APK is built here with the configured test-release signing material
  and verified define flags. iOS, Flutter web, and a production-keystore release
  are not built here.
- The preserved legacy API login and legacy employee/customer screens remain in
  the codebase, but the local employee/customer routes do not use HTTP and are
  not blocked by an unavailable server. Retiring the legacy path is deferred to
  avoid deleting existing work before device acceptance.
- Local SQLite tables and repositories support selected inventory,
  purchasing, production-order, sales/shipment, expense, owner-account,
  subscription, local identity, catalog, and backup operations. Owner
  provisioning and subscription services enforce role separation, and all local
  business/inventory/finance/catalog/identity/backup methods check an actor and
  granular permission at the data boundary. Local employee/customer sign-in,
  team management, and backup/restore screens use those services.
- The subscription exchange is manual by design. There is no automatic
  cross-device subscription synchronization or fake remote update path. A device
  only learns of a renewal/suspension after importing a verified package.
  Automatic encrypted snapshots are local-first; Google Drive is an optional
  encrypted file destination and restore source, not a multi-device
  synchronization channel. The code is implemented but not live-tested because
  no Google Cloud/OAuth client, signing fingerprint registration, or authorized
  test account was used in this environment. The exact external setup is listed
  in [../docs/DRIVE_OAUTH_SETUP.md](../docs/DRIVE_OAUTH_SETUP.md).
- Local backup files live in the app's private documents `backups/` directory.
  The single canonical `.mfb` is atomically replaced after each snapshot;
  exports to a user-selected destination use the Android SAF bridge. The backup
  screen shows snapshot status, Backup Password management, local restore, the
  legacy warning, and Drive restore — no arbitrary path is requested. Password
  creation/change keeps the password and confirmation fields in one dialog, with
  an eye toggle on every field and inline mismatch/short-password feedback.
  Portable v2 restore needs only the backup file and the dedicated Backup
  Password; legacy v1 files are explicitly non-portable. A lost Backup Password
  means the encrypted backup cannot be recovered. Restore rebuilds inserts in
  the current dependency order and drops immutability triggers for every table
  it clears, so a backup written by an older version cannot fail the transaction
  because its table order or table set changed.
- No production issuer seed or real Android device test is present. Rotation is
  implemented and the custody/recovery procedure is documented in
  [../docs/SIGNING_KEY_CUSTODY.md](../docs/SIGNING_KEY_CUSTODY.md); the
  development key used for the APK build was generated outside the repository.
- Local monthly summaries and reports show persisted shipment revenue and
  expenses; COGS, monthly result, and profit appear only when authoritative
  local cost, expense, and waste inputs are complete. Otherwise they are shown
  as unavailable. Report repository calls now enforce actor permissions, so a
  customer or non-finance employee is rejected before any query runs.
- Post-suspension read-only access is not an approved policy. The app blocks
  protected navigation and preserves all data; it does not invent selective
  read-only records.
- The local production UI accepts explicitly supplied operations; it does not
  configure approved BOMs/routes or post raw-material consumption.
- Measured material waste is shown only when a real employee waste record exists.
  Shortfall, counter differences, usable leftovers, and unexplained stock
  differences are never converted into waste by the client.
- Water is not an active category. Local schema v5 preserves legacy water
  expense rows in an excluded archive; active forms, lists, and summaries do
  not expose or calculate them.
