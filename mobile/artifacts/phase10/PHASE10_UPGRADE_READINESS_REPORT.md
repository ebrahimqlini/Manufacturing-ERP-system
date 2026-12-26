# Phase 10 Upgrade-Readiness Assessment

**Assessment date:** 2026-12-26
**Application:** `com.paperfactory.erp.paper_factory_mobile.licensetest` (release test flavor)
**Current database implementation:** `LocalDatabase.schemaVersion = 23`
**Installed baseline inspected read-only:** original APK (`versionCode 3`, `versionName 1.0.2`, schema v18)
**Final verdict:** **CONDITIONAL GO — technically upgrade-ready for a controlled in-place rollout in the tested `.licensetest` lineage, with release conditions listed below.**

> No production source, device data, or APK artifact was modified. The device was inspected read-only only. No full Flutter suite or recovery regression suite was rerun. New runtime evidence is limited to the isolated Phase 10 migration-fixture test and static/read-only Android inspections.

---

## 1. Executive Verdict

The local database upgrade chain from the installed original baseline (schema **18**) to the current schema (**23**) is additive, transactionally protected, preservation-oriented, and produces the same final schema as a fresh v23 database. Isolated tests directly exercised:

- a true v18-schema fixture → v23, with preservation of seeded rows and exact schema equality with a fresh v23 database;
- an induced mid-migration failure after v19’s first storage step, proving exact rollback to the pre-upgrade v18 state and a clean retry;
- five partial-v21 artifacts, proving normalization to v23, removal of candidate/retired finance indexes and triggers, data preservation, clone-to-clone determinism, and stable reopening.

The three inspected APK artifacts (original baseline, phase 8, phase 9) have the **same package id, same signer certificate, byte-identical `AndroidManifest.xml`, identical permissions/badging/ABI/SDK metadata, and the same 601 ZIP entry names**. Only implementation-bearing entries changed. The merged manifest declares `android:allowBackup="false"`, no backup agent/content/data-extraction rules, and restricts the update `FileProvider` to the `apk_updates/` cache directory.

Lease, device-binding, secure-storage, WorkManager, App Updates, and app-level encrypted backup/recovery paths were inspected in source. They use versioned secure-storage keys, a stable AndroidKeyStore alias, deterministic unique WorkManager task names with `keep` policies, user-confirmed APK installation, and encrypted app-level backups/restores that validate before a single restore transaction.

### Conditions before unrestricted release

1. **Bump the release version.** Original, phase 8, and phase 9 APKs all carry `versionCode=3`, `versionName=1.0.2`. Android package identity/signature continuity is compatible, but `AppUpdateService` only treats a release as available when `serverVersionCode > installedVersionCode`. A phase 9 build with code 3 will not be discovered as a newer release by the in-app updater, and same-version manual install behavior was not exercised on-device due the no-device-mutation rule. Publish a build with a higher `versionCode`/`versionName` before rollout.
2. **Preserve the installed signing identity and package id.** All inspected APKs are signed with the same test certificate (`SHA-256 c09e2fcf...30b11`) and package `.licensetest`. Any replacement signed with a different key or installed under a different application id will not be an in-place update. Production flavor package id is the unsuffixed `com.paperfactory.erp.paper_factory_mobile`; no production APK was in the inspected artifacts.
3. **Perform one controlled on-device upgrade smoke test before broad rollout.** This assessment did not install phase 8/phase 9 over the attached device or mutate app data. A pre-production run should verify in-place install, DB open/migration, lease/device-binding readability, WorkManager execution, and a backup/restore smoke check on a representative device.
4. **Operational backup condition.** Android OS backup is intentionally disabled. Recovery depends on the app-level encrypted `.mfb` backup/Drive flow and a backup password/portable key. Losing the backup password or the only encrypted copy makes portable recovery impossible; credentials/sessions are intentionally excluded and require fresh sign-in/re-enrollment after restore.

---

## 2. Evidence Inventory and Integrity

### Production source integrity verified unchanged

| File | Size (bytes) | SHA-256 | Matches safety copy |
|---|---:|---|---|
| `mobile/lib/data/local_database.dart` | 64,417 | `75D961F95AEAC498F678DC04A0B8606A04C1FC472007F993CD8F93C16FCF5924` | Yes: identical to `mobile/recovery_safety_20261226/local_database.dart.bak` |
| `mobile/lib/data/local_business_repository.dart` | 152,374 | `2B3518564183F7EEAB9225F1E10670B8B153A4788719FC2CFBB7CACF35CA36B6` | Yes: identical to `mobile/recovery_safety_20261226/local_business_repository.dart.bak` |

### APK artifacts inspected (unchanged)

| Artifact | Size (bytes) | SHA-256 |
|---|---:|---|
| `mobile/artifacts/parity-original-baseline/base.apk` | 69,610,922 | `a3903cfe39d601887bde0d1901129e9e2da56096ea3bb87efc5fe515bcf2204d` |
| `mobile/artifacts/phase8-verified/app-licensetest-release.apk` | 70,172,138 | `4d7dfd93047d988c9bce4fc8e5cbbeb5aa9d41bcb572dca947ce06518bc5631b` |
| `mobile/artifacts/phase9-verified/app-licensetest-release.apk` | 69,660,418 | `2b1170315e10a05e44601630cff0eda811635569d9cc2a9ca71a5f585893b20c` |

### Evidence files under `mobile/artifacts/phase10/evidence/`

- `phase10_migration_evidence_test.dart` — isolated Phase 10 migration test (only temporary SQLite fixtures outside the repository; no production/device access).
- `migration_evidence_test_output.txt` — test run output: **3 tests passed**.
- `migration_verification_results.json` — generated structural/data snapshots for v18→v23, failure rollback/retry, and all five partial-v21 cases.
- `apk_inspection.json` and `apk_inspect.py` — ZIP entry inventory/comparison and focused string/SQL extraction for original/phase8/phase9.
- `apk_schema_string_evidence.txt` — targeted schema/SQL strings from all three APK ABIs, showing original v18, phase8 v22, phase9 v23.
- `apk_manifest_hash_comparison.txt` — byte-level `AndroidManifest.xml` SHA-256 comparison across the three APKs.
- `apksigner_original.txt`, `apksigner_phase8.txt`, `apksigner_phase9.txt` — signature verification and signer certificate evidence.
- `aapt_badging_original.txt`, `aapt_badging_phase8.txt`, `aapt_badging_phase9.txt` — package/version/SDK/ABI/launch activity.
- `aapt_permissions_original.txt`, `aapt_permissions_phase8.txt`, `aapt_permissions_phase9.txt` — declared permissions.
- `manifest_xmltree_original.txt`, `manifest_xmltree_phase8.txt`, `manifest_xmltree_phase9.txt` — merged manifest tree dumps (zero diff lines across all pairs).
- `device_readonly_inspection.txt` — read-only adb evidence: attached `SM-A037F` (Android 13/API 33), installed package `versionCode=3`, `versionName=1.0.2`, signing scheme v2, installed base APK SHA-256 equals original baseline hash `a3903cfe...f2204d`.
- `secure_storage_plugin_inspection.txt` — inspected defaults of resolved `flutter_secure_storage` 11.2.0 Android implementation.

Status of the pre-existing verified baseline suite (not rerun): **578 passed, 5 skipped, 0 failed**. It is recorded only as baseline context; it is not used as a substitute for the direct Phase 10 evidence below.

---

## 3. Original Database Version and Migration Chain

### Version established from the original APK

`apk_schema_string_evidence.txt` shows the original baseline APK’s `libapp.so` (all three ABIs) contains:

```text
PRAGMA user_version = 18
No local database migration exists for v
Refusing to downgrade the local database from
```

Phase 8 contains `PRAGMA user_version = 22`; phase 9 contains `PRAGMA user_version = 23` plus the additive `ALTER TABLE production_orders ADD COLUMN production_line TEXT NOT NULL DEFAULT ''`. Current source `mobile/lib/data/local_database.dart` declares `schemaVersion = 23`, matching phase 9.

Therefore the supported in-place upgrade paths are:

- installed original **v18** → phase 9/current **v23** (applies migrations 19–23 in order);
- original v18 → phase 8 **v22** → phase 9/current **v23**;
- existing v22 or partial/candidate v21 state → current **v23**;
- already-v23 database → current v23 (no migration work; reopen stable).

### Current migration implementation (`mobile/lib/data/local_database.dart`)

`LocalDatabase.open()` opens with `version: schemaVersion` (23), enables `PRAGMA foreign_keys = ON`, creates schema v1 plus `_upgrade(db, 1, 23)` for fresh databases, and rejects downgrades with `StateError('Refusing to downgrade...')` (`onDowngrade`). `_upgrade` applies migration cases sequentially from `oldVersion + 1` through `newVersion`.

| Transition | Implementation | Data effect |
|---|---|---|
| v19 | `_createVersionNineteen` + `_ensureFinanceCompatibilityStorage` | Creates `cashbox` if absent; adds nullable `submission_key` columns to `cash_transactions` and `money_settlements` if absent; creates candidate finance indexes/triggers (`cash_transactions_submission_key`, `money_settlements_submission_key`, finance immutability triggers) and audit-event immutability triggers. |
| v20 | no-op case | Preserves existing data; comment documents retired purchase lifecycle, no rewrite. |
| v21 | no-op case | “Forward compatibility marker only. No destructive rewrite.” |
| v22 | `_createVersionTwentyTwo` + `_ensureFinanceCompatibilityStorage` | Ensures `cashbox` and nullable submission-key columns exist; drops the two candidate finance unique indexes and the four finance update/delete triggers. Does not drop tables/columns or business rows. |
| v23 | `_createVersionTwentyThree` | If `production_orders` exists and lacks `production_line`, runs `ALTER TABLE production_orders ADD COLUMN production_line TEXT NOT NULL DEFAULT ''`. Additive only; existing orders remain and default to empty string. |

Key source locations: `mobile/lib/data/local_database.dart` (`open` lines ~23–47, `_upgrade` lines ~58–134, v18 creation ~1451, v19 ~1599, v22 ~1645, v23 ~1661, finance compatibility storage ~1676).

Existing migration tests in `mobile/test/phase61_migration_verification_test.dart` cover fresh v23, v18/v20→current finance preservation, candidate v21 data preservation, and v22→v23 production-line addition. The Phase 10 isolated test below fills the previously missing gaps (true isolated v18 fixture, forced rollback/retry, and partial v21 idempotency).

---

## 4. Isolated Phase 10 Migration Verification

Command run from `mobile/` (narrow test only):

```powershell
flutter test artifacts/phase10/evidence/phase10_migration_evidence_test.dart --reporter expanded
```

Result (`migration_evidence_test_output.txt`): **3 tests passed** in ~5 seconds. Full per-scenario snapshots are in `migration_verification_results.json`.

### 4.1 True v18 fixture → v23 preservation and schema equality

The test builds a seeded database, removes **all** post-v18 schema artifacts (candidate finance indexes/triggers, audit triggers introduced in v19, `cashbox`, both `submission_key` columns, and v23 `production_line`), verifies the pre-state is v18, closes it, and opens it through the real `LocalDatabase`.

Pre-upgrade verified state: `user_version=18`; no `cashbox`; no submission-key columns; no candidate finance indexes/triggers; no audit immutability triggers; no `production_line`; seeded rows present in metadata, cash transactions, receivables, payables, settlements, suppliers, purchase orders, and production orders.

Post-upgrade verified results:

- `user_version=23`;
- `cashbox` created and empty;
- both `submission_key` columns created with `NULL` for seeded rows;
- all candidate finance indexes and finance update/delete triggers absent;
- `audit_events_no_update` / `audit_events_no_delete` present (created by v19, retained by v22/v23);
- `production_orders.production_line` present and seeded order reads `''`, while reference/status/planned quantity/notes remain unchanged;
- every seeded core table/row preserved exactly (separate projection check excludes newly added nullable columns from equality comparison, plus explicit null/default assertions);
- complete `sqlite_master` schema row set is **identical to a fresh v23 database**;
- reopening the resulting v23 database is stable (same schema and data).

### 4.2 Induced mid-migration failure → exact rollback → clean retry

A pre-existing v18 fixture was given a schema-name conflict: a table named `cash_transactions_submission_key` containing a marker row. During `LocalDatabase.open()`, v19’s `_ensureFinanceCompatibilityStorage` runs first (attempting `cashbox` creation and submission-key column additions), then v19’s `CREATE UNIQUE INDEX ... cash_transactions_submission_key` fails with SQLite error `there is already a table named cash_transactions_submission_key`.

Verified results:

- the open failed with the expected SQLite error and the `failedOpen` instance was closed;
- after failure, the database was still exactly the pre-failure v18 state: `user_version=18`, **no** `cashbox`, **no** submission-key columns, **no** production-line column, **no** candidate objects, and schema rows/data equal to the pre-failure snapshot;
- the injected conflict table/marker remained (pre-existing object not lost);
- after dropping the injected conflict table, retrying the same `LocalDatabase.open()` succeeded cleanly to v23 with the fresh-v23 schema, preserved finance/purchasing/production rows, empty `cashbox`, audit triggers present, candidate finance indexes/triggers absent, and `production_line=''`.

### 4.3 Partial v21 fixtures: normalization and idempotency

Five v21 fixtures were prepared by independently varying `cashbox`, each submission-key column, candidate indexes, and candidate triggers (with `PRAGMA user_version = 21` and `production_line` absent). Each fixture was copied to two independent files; each copy was upgraded to v23 and reopened.

| Fixture | Pre-upgrade partial state | Post-upgrade verified |
|---|---|---|
| `partial_none` | No `cashbox`, no keys, no candidate objects | All compatibility objects created; candidate objects absent; data preserved; fresh-v23 schema; reopen stable. |
| `partial_cashbox_only` | `cashbox` row `75.00`, no keys/candidate objects | Cashbox row/balance preserved; missing keys added; fresh-v23 schema; reopen stable. |
| `partial_cash_key_index_and_triggers` | Cash key `legacy-cash-key`, cash index, all four finance triggers; no cashbox/settlement key | Cash key value preserved; cashbox/settlement key created; all finance triggers/indexes removed; data preserved; fresh-v23 schema. |
| `partial_settlement_key_index_and_triggers` | Cashbox row, settlement key `legacy-settlement-key`, settlement index, two finance triggers; no cash key | Cashbox and settlement key value preserved; cash key created; all candidate objects removed; data preserved; fresh-v23 schema. |
| `all_v21_candidate_artifacts` | Cashbox, both key values, both indexes, all four finance triggers | All candidate indexes/triggers removed; cashbox and both key values preserved; fresh-v23 schema. |

For every fixture: `user_version=23`; finance/production rows preserved; `production_line=''`; audit triggers present; finance candidate indexes/triggers absent; both independently upgraded copies produced identical schema and data; reopening the same file produced no changes; and complete schema rows equal the fresh-v23 reference.

### Migration limitations

These are isolated SQLite-FFI fixture tests using the real production migration code, not a physical-device migration of the installed original app database (device data was intentionally left untouched). No migration failure was observed in normal V18→V23 or partial-V21 paths; the only failure was the deliberately injected schema conflict, used to verify rollback/retry.

---

## 5. Android In-Place Update Compatibility

### 5.1 Package, SDK, ABI, and signer comparison

All three APKs (`aapt_badging_*`, `apksigner_*`):

| Property | Original | Phase 8 | Phase 9 |
|---|---|---|---|
| Package | `com.paperfactory.erp.paper_factory_mobile.licensetest` | same | same |
| Version | `versionCode=3`, `versionName=1.0.2` | same | same |
| `minSdk` / `targetSdk` / `compileSdk` | 24 / 36 / 36 | same | same |
| Native ABIs | `arm64-v8a`, `armeabi-v7a`, `x86_64` | same | same |
| Launch activity | `...MainActivity` | same | same |
| APK Signature Scheme | v2 verified | v2 verified | v2 verified |
| Signer cert SHA-256 | `c09e2fcf53ea7a12c5f3f5367a9dcd41086719e35d7da34665aeadeff8b30b11` | same | same |
| Signer DN | `CN=Factory Release Testing, OU=QA, O=Factory, L=Local, ST=Local, C=US` | same | same |
| Embedded DB version string | `PRAGMA user_version = 18` | `PRAGMA user_version = 22` | `PRAGMA user_version = 23` |

`apk_manifest_hash_comparison.txt`: extracted binary `AndroidManifest.xml` is byte-identical across all three APKs, length 13,360 bytes, SHA-256 `231361f76527b4582b28f7380aeb4738a45df2477ae7d3308e3c3a6844d68352`. `manifest_xmltree_*` pairwise diffs and `aapt_badging_*`/`aapt_permissions_*` pairwise diffs are all zero lines.

`apk_inspection.json`: all three APKs have 601 ZIP entries; phase 8 and phase 9 have **0 added and 0 removed** entries versus original. Phase 8 changed 9 existing entries and phase 9 changed 8 existing entries (`classes.dex`, `classes2.dex`, the three `libapp.so` ABIs, baseline profiles, and in phase 8 also `NOTICES.Z`/font). String extraction shows phase 9 adds/contains the v23 migration SQL and production-line alteration; phase 8 contains the v22 migration SQL; original contains v18 `PRAGMA user_version = 18` and no `cashbox` DDL. The original already includes unrelated `submission_key` strings from legacy material-return code, so the schema-version evidence relies on the `PRAGMA user_version` and DDL strings, not mere token presence.

### 5.2 Merged manifest / install configuration

`mobile/artifacts/phase10/evidence/manifest_xmltree_original.txt` (identical for phase 8/9) and source `mobile/android/app/src/main/AndroidManifest.xml` show:

- `<application ... android:allowBackup="false">`; no `fullBackupContent`, `dataExtractionRules`, `backupAgent`, `restoreAnyVersion`, or cleartext-traffic override;
- exported launcher `MainActivity` with `singleTop`/`taskAffinity=""`/config changes;
- only declared permissions: `INTERNET`, `REQUEST_INSTALL_PACKAGES` (plus manifest-merger/plugin permissions visible in merged tree: notifications, foreground service, wake lock, network state, boot completed, and the flavor dynamic-receiver permission);
- `androidx.core.content.FileProvider` authority `${applicationId}.apk_provider` (`.licensetest.apk_provider`), `exported=false`, `grantUriPermissions=true`, pointing to `mobile/android/app/src/main/res/xml/apk_file_paths.xml`, whose only path is `<cache-path name="apk_updates" path="apk_updates/" />`;
- WorkManager merged components present: `SystemForegroundService`, `WorkManagerInitializer`, `SystemJobService` (`BIND_JOB_SERVICE`), `ForceStopRunnable$BroadcastReceiver`, `RescheduleReceiver` (BOOT_COMPLETED), `DiagnosticsReceiver` (`DUMP` permission).

`mobile/android/app/build.gradle.kts` defines `production` (base applicationId) and `licensetest` (`applicationIdSuffix=".licensetest"`, ABIs `arm64-v8a`/`armeabi-v7a`/`x86_64`), release signing from external `mobile/android/key.properties` (absent key file leaves release unsigned rather than falling back to debug), and release minify/shrink disabled. All inspected APKs are the `licensetest` release flavor.

### 5.3 Read-only device baseline

`device_readonly_inspection.txt`: attached device `R9YRB0QGPWJ` is a Samsung `SM-A037F`, Android 13/API 33. Installed package is `.licensetest`, `versionCode=3`, `versionName=1.0.2`, signing scheme v2, `minSdk=24`, `targetSdk=36`; installed `base.apk` SHA-256 is exactly the original baseline APK hash (`a3903cfe...f2204d`). `INTERNET` is granted; `REQUEST_INSTALL_PACKAGES` is declared but currently **not granted**, confirming that the in-app update flow must handle the user permission/settings step rather than silently installing.

### 5.4 In-place compatibility conclusion

Static package compatibility is positive for upgrading the installed `.licensetest` original baseline to phase 8/phase 9:

- same application id, signer certificate, version family, SDK range, ABIs, and byte-identical manifest;
- no newly added permission/resource/provider surface between these APK revisions;
- no ZIP entries added/removed;
- phase 9 includes the full v18→v23 migration chain (and v22→v23 for phase 8 intermediate installs).

Caveats: (1) version code is equal (`3`) rather than incremented; (2) actual on-device package install was not performed due no-device-mutation safety; (3) evidence covers `.licensetest` signed with the test certificate, not an unsuffixed production package or a different production signing key.

---

## 6. Lease, Device Binding, and Secure Storage

### Persistence model (source inspection)

- `SecureSecretStore` (`mobile/lib/services/secret_store.dart`) wraps `const FlutterSecureStorage()` with no custom Android options. `mobile/pubspec.lock` resolves `flutter_secure_storage 11.2.0`. `secure_storage_plugin_inspection.txt` records that the plugin default uses Android KeyStore-backed RSA-OAEP-SHA256 key wrapping + AES-GCM data encryption over app-private `SharedPreferences`, with defaults `resetOnError=true`, `migrateOnAlgorithmChange=true`, `migrateWithBackup=false`.
- Lease storage (`mobile/lib/services/lease_store.dart`) uses versioned key `paperfactory.lease.envelope.v1`, format `"paperfactory-lease-storage"`, version `1`, storing the exact raw signed server envelope text; reading validates wrapper format/version, inner response fields, and Base64URL payload/signature structure; unsupported versions or malformed data fail closed.
- Factory binding storage (`mobile/lib/services/factory_binding_store.dart`) uses versioned key `paperfactory.factory.binding.v1`, format `"paperfactory-factory-binding"`, version `1`, storing `factory_account_id`, `factory_username`, `device_fingerprint`, and `bound_at`.
- Revocation marker (`mobile/lib/services/license_revocation_marker.dart`) uses secure key `paperfactory.license.revoked.v1`; subscription clock integrity uses `subscription_clock_integrity_v1` (`mobile/lib/services/subscription_clock_integrity.dart`); token store uses secure key `auth_token` (`mobile/lib/services/token_store.dart`); backup key cache uses secure keys `backup_portable_dek`, `backup_portable_kek`, `backup_password_salt`, `backup_password_verifier` and legacy `backup_master_key` (`mobile/lib/services/secret_store.dart`, `mobile/lib/services/backup_key_service.dart`).
- Android device identity (`mobile/android/app/src/main/kotlin/com/paperfactory/erp/paper_factory_mobile/devicekey/DeviceKeyManager.kt`) uses fixed AndroidKeyStore alias `license_device_key_v1`, ECDSA P-256/SHA-256 (`ECDSA-P256-SHA256` / `SHA256withECDSA`), non-exportable private key, StrongBox requested on API 28+ with TEE fallback, no user-auth requirement, and deletion only for explicit revocation/re-enrollment. `DeviceKeyChannel` keeps key operations off the platform main thread and exposes only public key/signature/metadata, never private key material. `LeaseRuntime` wires `LeaseStore`, `FactoryBindingStore`, `KeystoreDeviceIdentity`, and `LeaseActivationService` together; revalidation reuses the existing key/binding.

### Upgrade impact

In-place Android update preserves the app’s data directory (SharedPreferences and SQLite) and AndroidKeyStore entries belonging to the same package/signing identity. Since the inspected phase 8/9 APKs keep the same package id, signer, and manifest, the existing secure-storage namespace, versioned storage keys, AndroidKeyStore alias, lease envelope, binding, revocation marker, and backup key cache remain addressable without a data wipe. None of these values live in SQLite, so the DB migration does not rewrite them. App uninstall/clear-data, different signing key, or switching package id (e.g. `.licensetest` to unsuffixed production) would break this continuity; portable backup explicitly excludes platform credentials/sessions and requires re-enrollment/re-login on restore.

Residual note: the plugin's default `resetOnError=true` can reset secure storage if the plugin detects a corrupt/unreadable cipher state; no migration algorithm change is introduced by these APKs, so no expected trigger exists, but backup/rollout monitoring should still verify lease readability after first launch.

---

## 7. WorkManager, Background Tasks, and App Updates

### WorkManager scheduling and persistence

- `mobile/lib/main.dart` opens `LocalDatabase()` and completes `await localDatabase.open()` before `await AutoSyncScheduler.initialize()`, explicitly so a concurrent SQLite open/close cannot interrupt a migration before startup.
- `AutoSyncScheduler` (`mobile/lib/services/auto_sync_scheduler.dart`) registers:
  - periodic local snapshot task `factoryAutoBackupSyncPeriodic`, 24-hour frequency, `ExistingPeriodicWorkPolicy.keep`;
  - one-off sync request `factoryAutoBackupSyncNow`, `ExistingWorkPolicy.keep` (no network constraint for the local encrypted snapshot step; Drive upload is optional).
- `AutoSyncRetry` (`mobile/lib/services/auto_sync_retry.dart`) registers one-off `factoryAutoBackupSyncRetry`, 15-minute delay, `ExistingWorkPolicy.keep`, `NetworkType.connected`, used when Drive upload fails while keeping the journal pending.
- `LicenseRevalidationScheduler` (`mobile/lib/services/license_revalidation.dart`) registers periodic `paperfactory_license_revalidation`, 15-minute frequency, `NetworkType.connected`, `ExistingPeriodicWorkPolicy.keep`; `LicenseRevalidationService` routes through `LeaseRuntime` and writes the revocation marker only on verified revocation.
- `routeBackgroundTask` maps the license task to revalidation and preserves historical auto-sync routing for all other task names.
- Manifest-comparison evidence shows the WorkManager components are present and identical across original/phase8/phase9. Unique names + `keep` policies mean re-running app initialization after an update does not duplicate existing work; Android WorkManager persists scheduled work across APK updates and reschedules via its boot/reschedule receivers. Existing `mobile/test/auto_sync_schedule_test.dart` asserts the 24-hour and 15-minute task constants (baseline, not rerun here).

### App Updates flow

`AppUpdateService` (`mobile/lib/services/app_update_service.dart`) and `ApkUpdateChannel` (`mobile/android/app/src/main/kotlin/com/paperfactory/erp/paper_factory_mobile/apkupdate/ApkUpdateChannel.kt`):

- Supports only package `com.paperfactory.erp.paper_factory_mobile.licensetest` and channel `test`; other packages fail as unsupported.
- Queries `/api/v1/updates/latest` with package/channel, validates response object fields and published/positive metadata, and returns a release only when `serverVersionCode > installedVersionCode` (`isNewerVersion` is strict `>`).
- Downloads only when metadata/channel/package validation passes; requires HTTP 200 and `content-type` starting `application/vnd.android.package-archive`; validates optional `x-checksum-sha256` against release metadata; streams to cache `apk_updates/update-<versionCode>.apk.part`; enforces byte count equals advertised `fileSize`; computes SHA-256 and rejects mismatch; renames completed file to `update-<versionCode>.apk`, retaining any prior file as `.previous`; deletes partial file on failure. `_busy` prevents concurrent requests.
- Never auto-installs. `AppUpdatesScreen` sets `installRequested`; `ApkUpdateChannel` exposes `appInfo`, `canInstall` (API 26+ `canRequestPackageInstalls()`), `openInstallSettings` (`ACTION_MANAGE_UNKNOWN_APP_SOURCES` for this package), and `install`:
  - canonicalizes the requested file and rejects paths outside app `cacheDir`;
  - creates a `FileProvider` URI for `${packageName}.apk_provider` (configured only for cache path `apk_updates/`, provider `exported=false`, grant URI permissions);
  - launches `Intent.ACTION_VIEW` with APK MIME type and `FLAG_GRANT_READ_URI_PERMISSION` + `FLAG_ACTIVITY_NEW_TASK`; installer UI/user remains responsible for confirmation;
  - returns explicit errors for invalid path, no installer, or failure.
- App-layer checks verify package/channel/version/size/SHA-256; APK signer continuity is ultimately enforced by Android’s package installer, not a custom Dart signature check (`certificate_sha256` metadata is parsed but not compared in the service). A mismatched-signer APK will be rejected by Android at install time.

The inspected phase 9 APK matches this code surface (`paperfactory/app_update` and update metadata present in DEX strings; manifest/permissions unchanged), but its equal `versionCode=3` means the in-app updater will not offer it over an installed build also at code 3 until a higher version is published.

---

## 8. Android Backup and Recovery Review

### OS-level Android backup

- `android:allowBackup="false"` in `mobile/android/app/src/main/AndroidManifest.xml` and in all three merged manifests. No `fullBackupContent`, `dataExtractionRules`, `backupAgent`, `restoreAnyVersion`, or custom restore hook is declared. This is the intended posture: the database and secure-store preferences are not handed to Android Auto Backup/cloud restore; recovery is app-controlled.
- `REQUEST_INSTALL_PACKAGES` is declared for the user-confirmed APK update handoff, not for silent install; device evidence shows the permission is not granted by default.
- AndroidKeyStore device keys are non-exportable and are not part of app backup; on update they remain in the same app keystore namespace, while after uninstall/clear data they require re-enrollment.

### App-level encrypted backup/recovery

- `LocalBackupStorage` (`mobile/lib/services/local_backup_storage.dart`) keeps the canonical encrypted `.mfb` snapshot under app-private documents `backups/`; writes via sibling `.tmp` + rename for atomic replacement, retains only the newest `.mfb`, and uses temporary non-`.mfb` files for downloaded restore validation so the canonical snapshot is never overwritten by unverified content.
- `LocalBackupService` (`mobile/lib/services/local_backup_service.dart`) defines format `manufacturing-erp-local-backup`, `formatVersion=1`, schemaVersion `LocalDatabase.schemaVersion`, and portable envelope version. Backups are taken from a read transaction and seal JSON under AES-256-GCM with a random DEK; DEK is wrapped by AES-256-GCM under a KEK derived from the dedicated backup password with PBKDF2-HMAC-SHA256 salt; envelope records algorithm identifiers and envelope version. Excluded tables are `local_metadata`, `local_credentials`, `local_invitations`, `local_login_attempts`, `auth_sessions`, `owner_accounts`, `applied_entitlements`, `subscription_periods`, `platform_accounts`, `platform_entitlements`, `platform_audit_events`, `platform_admin_settings`, `sync_journal`, and `sync_state` (credentials, sessions, invitations, entitlement/subscription/platform state, sync journal excluded).
- `BackupKeyService` (`mobile/lib/services/backup_key_service.dart`) caches DEK/KEK/salt/password verifier in secure storage for unattended WorkManager snapshots; a dedicated password (minimum 8 chars) is required before automatic snapshots; changing password generates new salt/wrapped key material without changing the DEK; a portable backup's DEK/salt can be adopted on a second device using the backup password; legacy `backup_master_key` remains only for same-device legacy restore.
- `LocalBackupService._prepare` reads/validates the header, rejects backups with schema newer than current, checks factory identity (with explicit cross-factory confirmation parameters), validates payload structure and included/excluded table rules, and decrypts portable payloads before any write. `restoreBackup` then runs **one SQLite transaction** that records/drops immutability triggers on affected included tables, clears identity tables (`local_login_attempts`, `local_invitations`, `local_credentials`) and included tables in reverse dependency order, inserts rows parents-first, recreates triggers, and rolls back on any failure so the pre-existing database remains unchanged. Foreign keys are on (`PRAGMA foreign_keys = ON`) and checked immediately.
- `DriveRestoreService` (`mobile/lib/services/drive_restore_service.dart`) and `DriveBackupService`: Drive is opt-in via `DriveConfig.isDriveEnabled` (`--dart-define=GOOGLE_DRIVE_ENABLED=true`, default false) and a stored account label/auth gateway; uploads use the same encrypted `.mfb` bytes with Drive-reported SHA-256 verification; restore downloads to a temporary file, requires Drive checksum match plus portable envelope, validates/decrypts with the backup password, obtains explicit user confirmation, adopts the backup key context, and only then calls the transactional restore. If Drive is disabled/unconnected, the local canonical `.mfb` snapshot still succeeds offline; cloud failure leaves journal rows `PENDING` and schedules `AutoSyncRetry`.
- Native `paperfactory/backup_saf` in `mobile/android/app/src/main/kotlin/com/paperfactory/erp/paper_factory_mobile/MainActivity.kt` exists as a user-driven Storage Access Framework export/import channel (`ACTION_CREATE_DOCUMENT`/`ACTION_OPEN_DOCUMENT`), returning/writing only the chosen UTF-8 backup text and never exposing database files/secrets/private paths directly; current owner backup screen (`mobile/lib/screens/owner/owner_backup_screen.dart`) manages backup password, local `.mfb` restore, and explicit Drive restore rather than automatic path export/import.

### Backup/recovery limitations

- OS backup is intentionally off; if the only `.mfb` copy and backup password/key material are lost, business data cannot be recovered through this design.
- Restore is a replacement of included business tables, not a multi-device merge; local credentials/sessions/invitations are cleared and require fresh sign-in/re-invitation, and device lease/binding must be re-established on a new device.
- No on-device backup/restore or Drive connectivity test was run in Phase 10 because device data/network state was intentionally left untouched. The restore transaction/validation behavior above is source-inspection evidence; existing baseline suite results were not used to claim new Phase 10 runtime proof.

---

## 9. Phase 10 Requirement Checklist

| Requirement | Direct evidence | Status |
|---|---|---|
| Establish original DB schema version and migration chain | APK SQL strings: original v18, phase8 v22, phase9 v23 (`apk_schema_string_evidence.txt`); source `mobile/lib/data/local_database.dart` schemaVersion 23 and cases 19–23 | Proven |
| True isolated V18→V23 preservation | `migration_evidence_test_output.txt` / `migration_verification_results.json`, scenario `v18_to_v23_and_reopen`, schema equals fresh v23, rows preserved | Proven |
| Mid-migration failure rollback and retry | Same evidence, scenario `mid_migration_failure_rollback_and_retry`: exact v18 rollback, then clean retry to v23 | Proven |
| Partial V21 normalization/idempotency | Same evidence, five `v21_*` scenarios: missing objects added, candidate indexes/triggers removed, rows preserved, independent copies identical, reopen stable | Proven |
| In-place Android update compatibility | APK hashes/entries/signing/manifest/permissions/badging comparisons; byte-identical manifest; device baseline hash read-only | Proven for `.licensetest` artifact lineage; equal versionCode/cert-release caveats noted |
| Lease/device binding/secure storage durability across update | Versioned secure keys + stable `license_device_key_v1` alias + same package/signer/permissions + source wiring; plugin defaults inspected | Source/static verified; on-device upgrade unexecuted |
| WorkManager and App Updates readiness | Manifest WorkManager entries identical; unique `keep` task registrations; strict newer-version download validation/hash/size/cache FileProvider and user-confirmed install | Source/static verified; version bump and on-device permission/install smoke test required before release |
| Android backup/recovery posture | `allowBackup=false`, no backup agent/rules; app-level AES-GCM portable `.mfb`, validation, single-transaction restore, optional Drive checksum-restored backup | Static/source verified; operational backup conditions noted |

---

## 10. Final Verdict

**CONDITIONAL GO.** The Phase 10 upgrade assessment is complete and the technical upgrade path is sound for the tested `.licensetest` release lineage: database migration correctness/preservation/rollback/idempotency is directly demonstrated, APK identity and manifest continuity are verified, and lease/device-key, WorkManager, App Update, and encrypted backup/recovery designs are compatible with an in-place app update.

Do not treat the current phase 9 APK artifact as a finalized public rollout build until the release conditions in Section 1 are met — most importantly, increment the app version above `1.0.2+3` so the in-app updater and package metadata identify it as a newer release, retain the exact same signing identity/application id, and execute the controlled on-device upgrade/backup smoke test that was deliberately excluded from this no-mutation assessment.
