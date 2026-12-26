# Signing-key custody, recovery, and rotation

This document defines how the Ed25519 entitlement-issuer key is generated,
held, used, rotated, and recovered. It intentionally contains **no secret
material**. The production private seed and the Android release keystore are
external assets; they are not in this repository and must never be committed.

## Trust model

- The platform administrator signs entitlement packages with an Ed25519 private
  seed. The factory-owner build contains only the matching **public** key,
  supplied at build time through `ENTITLEMENT_ISSUER_PUBLIC_KEY`.
- Administrator unlock requires the seed that matches the build-pinned public
  key. The seed is read into memory for signing and is stored in platform secure
  storage on the administrator device.
- The owner device verifies the issuer public key, package encryption, account/
  factory/email binding, revision, replay state, and signature before changing
  any local state.
- No private key is written to SQLite, logs, audit rows, packages, the APK, or
  documentation. A package exposes only the signature and encrypted payload.

A device owner who controls the APK, the database, or the operating system can
still tamper with local checks. This scheme prevents ordinary package forgery,
not a hostile device owner.

## Generation

Generate the production key pair **once**, on an offline or hardened
administrator workstation, using a reviewed Ed25519 implementation. The app's
own constructor is available for a one-off local run:

```dart
// Run from mobile/ in a throwaway script; do not commit the printed seed.
final crypto = EntitlementCrypto();
final pair = await crypto.generateIssuerKeyPair();
print('PUBLIC: ${pair.publicKeyBase64}');
print('PRIVATE: ${pair.privateKeyBase64}');
```

Rules:

1. Record the **public** key and distribute it through the release build
   `--dart-define` only.
2. Move the **private** seed immediately into the approved secure medium
   (administrator-device secure storage and an offline encrypted backup held by
   the designated custodian). Delete drafts, shell history, and temporary files.
3. Never put the seed in Git, a ticket, chat, email, screenshots, CI variables,
   documentation, or the mobile app.
4. Record key creation date, custodian names, public key fingerprint, and the
   first release that pins the key in the owner's access register.

## Custody

- **Primary holder:** one named platform administrator. The seed lives in the
  administrator device's platform secure storage and is unlocked with an
  administrator passphrase.
- **Recovery holder:** a second named person holds the offline encrypted backup
  of the seed in a physically separate, access-controlled location.
- **Two-person rule:** issuing or rotating production keys requires both the
  primary holder and the recovery holder to approve. A single person must not be
  able to sign unreviewed production entitlement packages.
- **Access log:** record who unlocked the administrator device, which accounts
  were issued or changed, and the package IDs produced. The app writes its own
  administrative audit history; the physical key register is separate.
- **No shared builds:** do not embed the seed in a build, an automated pipeline,
  or a test fixture.

## Routine signing

1. Unlock the administrator device with the administrator passphrase and the
   pinned issuer seed.
2. Create/activate/suspend/renew the account and issue the package.
3. Deliver the package text and its separate transfer passphrase over two
   different channels. The package is useless without the passphrase.
4. Record the package ID, account, period, and revision in the key register.
5. Clear the administrator session when finished.

## Rotation

Rotation uses a planned overlap so an offline owner device does not lose access:

1. Generate the new key pair and record both public keys.
2. Build and distribute a release that pins:
   - `ENTITLEMENT_ISSUER_PUBLIC_KEY` = the new public key;
   - `ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS` = the old public key.
3. During the overlap, the owner device accepts packages signed by either key.
   Administrator unlock still requires the seed matching the **current** key, so
   switch signing to the new seed at this point.
4. Confirm every managed device has the overlap release.
5. Ship a later release without `ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS`. From
   then on, packages signed by the old key are rejected.
6. Retire and archive the old seed according to the owner's retention policy.

Never run two current keys indefinitely. The previous-key define exists only for
a bounded migration window.

## Recovery and compromise

- **Lost seed, no suspected compromise:** treat it as a rotation. Generate a new
  key, ship the overlap release if possible; if the old seed is truly
  unrecoverable, the overlap cannot verify old packages, so plan a cutover
  release pinning only the new key and reissue packages for affected accounts.
- **Suspected compromise:** treat it as an incident.
  1. Stop issuing packages with the compromised seed.
  2. Generate a new key pair and ship a release that pins only the new key
     (do not carry the compromised key as `..._PREVIOUS`).
  3. Reissue packages for active accounts as they update.
  4. Preserve the administrative audit history and record the incident,
     affected package IDs, and the cutover build.
  5. Remember that devices still running an older APK continue to trust the
     compromised key offline until they update. Offline-only enforcement cannot
     revoke trust on a device that never receives the new build.
- **Lost administrator device:** revoke its access, restore the seed from the
  recovery medium onto a replacement device, rotate the administrator
  passphrase, and review the audit history.
- **Lost both seed copies:** existing owner devices keep working until their
  current entitlement/grace ends, but no new or renewed package can be verified
  until a new key and cutover release are deployed.

## Verification and references

- Package cryptography: `mobile/lib/services/entitlement_crypto.dart`.
- Pinned-key configuration and rotation define:
  `mobile/lib/config/entitlement_config.dart`.
- Owner verification and previous-key acceptance:
  `mobile/lib/services/owner_account_service.dart`.
- Administrator unlock and audit:
  `mobile/lib/services/platform_admin_service.dart`.
- Tests: `mobile/test/account_subscription_test.dart` (issuer/signature/replay
  cases) and `mobile/test/local_security_test.dart` (previous-key acceptance and
  rejection when the previous key is not configured).
- Release signing is separate: the Android release keystore is read from
  `mobile/android/key.properties` and is never committed. The section below
  documents the exact external commands; see also `mobile/README.md`.

## Android release keystore (keytool / apksigner)

The keystore is an external asset, created once and stored outside the
repository. It, its passwords, and any export of them never enter Git, chat,
tickets, or the APK. On an offline or hardened workstation:

```powershell
# One command, run outside the repository. Keep every value below private.
keytool -genkeypair -v `
  -keystore C:\secure\paper-factory-release.keystore `
  -alias paper-factory-release `
  -keyalg RSA -keysize 4096 -validity 10000 `
  -storetype PKCS12

# Then create mobile/android/key.properties (never committed):
# storeFile=C:/secure/paper-factory-release.keystore
# storePassword=<chosen>
# keyAlias=paper-factory-release
# keyPassword=<chosen>
```

Rules:

1. Hold the keystore and passwords in the approved password manager and one
   offline encrypted copy, under the same two-person rule as the issuer seed.
2. `mobile/android/key.properties`, `*.keystore`, and `*.jks` are ignored by
   Git; confirm with `git status` before each signing build.
3. Record the certificate SHA-256 fingerprint in the access register the first
   time it signs a release, then verify and hash every future artifact:

```powershell
# From mobile/, after key.properties exists:
flutter build apk --release
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
& "$env:LOCALAPPDATA\Android\Sdk\build-tools\<version>\apksigner.bat" `
  verify --print-certs build\app\outputs\flutter-apk\app-release.apk
Get-FileHash build\app\outputs\flutter-apk\app-release.apk -Algorithm SHA256
```

A release APK that does not pass `apksigner verify` is not a release artifact
and must not be distributed. Until a real keystore exists, every release build
is reported as unsigned — the build system never falls back silently to the
debug key.
