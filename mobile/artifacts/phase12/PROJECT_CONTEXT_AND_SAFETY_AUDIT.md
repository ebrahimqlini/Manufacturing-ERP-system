# PROJECT CONTEXT AND SAFETY AUDIT

**Audit date:** 2026-12-26
**Mode:** read-only repository and artifact investigation
**Repository:** `G:\Back_end Python\Django_Projects\Manufacturing ERP system Offline First`
**Git HEAD:** `cc65df6` (as reported by the existing Phase 10/11 evidence)

## 1. Confirmed repository identity and structure

The repository is an independent working copy containing both the historical Django ERP and the primary Flutter offline-first application.

- Django reference/backend: repository root.
- Flutter application: `mobile/`.
- Lease license server: `license_server_v2/`.
- Release evidence and APK artifacts: `mobile/artifacts/`.
- Android application ID: `com.paperfactory.erp.paper_factory_mobile.licensetest`.
- Android target in the supplied release environment: Samsung SM-A037F, Android 13/API 33.

The actual Flutter entry path is `mobile/lib/main.dart`. Startup opens `LocalDatabase`, initializes AutoSync WorkManager, initializes storage/API services, creates secure/backup/licensing providers, initializes `LicenseService`, and starts `runApp`.

Major architecture surfaces:

- Database/repositories: `mobile/lib/data/local_database.dart`, `local_business_repository.dart`, `local_inventory_repository.dart`, `account_repository.dart`, `local_finance_repository.dart`, `local_customer_catalog_repository.dart`.
- Initialization: `mobile/lib/main.dart`.
- Backup/restore: `mobile/lib/services/local_backup_service.dart`, `backup_key_service.dart`, `local_backup_storage.dart`, `drive_restore_service.dart`, `backup_transfer_service.dart`, `owner_backup_screen.dart`.
- Licensing: `lease_activation_service.dart`, `lease_store.dart`, `factory_binding_store.dart`, `lease_verifier.dart`, `lease_activation_controller.dart`, `lease_runtime.dart`, `license_revalidation.dart`, `license_revocation_marker.dart`.
- Device identity: `mobile/android/app/src/main/kotlin/com/paperfactory/erp/paper_factory_mobile/devicekey/DeviceKeyManager.kt` and `mobile/lib/services/device_key_service.dart`.
- App Updates: `mobile/lib/services/app_update_service.dart`, `mobile/lib/services/app_update_platform.dart`, `mobile/lib/screens/license/app_updates_screen.dart`, Android `ApkUpdateChannel.kt`.
- WorkManager: `mobile/lib/services/auto_sync_scheduler.dart`, `auto_sync_service.dart`, `license_revalidation.dart`.
- Tests: `mobile/test/` and Android unit/instrumented tests under `mobile/android/app/src/test/` and `mobile/android/app/src/androidTest/`.

## 2. Current Git working-tree state

No repository mutations were made for this audit. The existing Git state was read only.

- Existing Phase 11 evidence reports `344` porcelain entries: `98` modified tracked files and `246` untracked paths.
- The current recheck reports the same `344`-entry scale.
- The working tree contains substantial intentional modifications and untracked artifacts.
- This audit did not stage, commit, reset, clean, restore, checkout, stash, or delete anything.
- Running dependency resolution for targeted Flutter tests did not intentionally change source; `mobile/pubspec.lock` was already reported as modified before the Phase 11 build and remains in the existing working-tree state.

## 3. Database architecture and migration history

`LocalDatabase.schemaVersion` is `23` in `mobile/lib/data/local_database.dart`. The database file is `factory_local.sqlite`.

Startup behavior:

- Enables `PRAGMA foreign_keys = ON`.
- Fresh databases create the verified V1 schema and then apply `_upgrade(db, 1, 23)`.
- Existing databases call `_upgrade(db, oldVersion, newVersion)`.
- Downgrade is rejected by `onDowngrade`.
- Migration code is sequential and no v20/v21 destructive migration is used.

Migration sequence relevant to V18–V23:

| Version | Implementation | Effect |
|---|---|---|
| V18 | `_createVersionEighteen` | Adds receivables, payables, settlements, cash transactions and backfills rows from shipments/purchase receipts. |
| V19 | `_createVersionNineteen` | Adds compatibility storage (`cashbox`, nullable finance `submission_key` columns) and candidate indexes/triggers plus audit immutability triggers. |
| V20 | No-op | Deliberately preserves existing data; the retired purchase lifecycle is not rewritten. |
| V21 | Forward marker/no-op | No destructive rewrite. |
| V22 | `_createVersionTwentyTwo` | Ensures compatibility storage, removes candidate finance indexes and finance update/delete triggers, retains audit triggers and business data. |
| V23 | `_createVersionTwentyThree` | Adds `production_orders.production_line TEXT NOT NULL DEFAULT ''` if absent. Existing orders read as an empty line. |

The V23 database contains normalized business, finance, purchasing, sales, production, costing, identity, subscription, sync, audit, and journal tables. Exact table and trigger inventory is authoritative in `mobile/lib/data/local_database.dart`.

Foreign-key constraints are enabled on open. Stock movements and ledger entries have update/delete immutability triggers, while audit and cost/waste tables use additional immutability protection. Migration failures inside the SQLite open transaction leave or restore the database to the prior state according to SQLite transaction behavior.

The migration implementation is idempotent for tables/columns/indexes/triggers it creates or removes. V23 is additive and V22-to-V23 performs a column-presence check before `ALTER TABLE`.

## 4. Backup and restore architecture

Primary entry points:

- Export payload creation: `LocalBackupService.createBackup()` and `createBackupWithPassword()` in `mobile/lib/services/local_backup_service.dart`.
- Inspection: `LocalBackupService.inspectBackup()`.
- Pre-restore validation: `LocalBackupService.validateBackup()`.
- Destructive restore: `LocalBackupService.restoreBackup()`.
- Local UI restore: `_restoreLatest()` in `mobile/lib/screens/owner/owner_backup_screen.dart`.
- Google Drive UI restore: `_restoreDrive()` and `DriveRestoreService.restoreCurrent()`.
- Canonical local file storage: `LocalBackupStorage`.
- Automatic snapshots: `AutoSyncService.perform()` and `AutoSyncScheduler`.
- SAF export/import: `BackupTransferService`, `SafBackupTransferAdapter`, and the Android `paperfactory/backup_saf` channel.

Format:

- Top-level format: `manufacturing-erp-local-backup`.
- Top-level format version: `1`.
- Portable envelope version: `2`.
- Legacy envelope version: `1`.
- The payload is JSON containing an allow-listed map of relational table rows.
- The JSON is not a raw SQLite file copy.
- Header metadata includes factory ID, schema version, created time, app version, payload/ciphertext sizes, and payload SHA-256.
- Restore compatibility rejects backups whose `schemaVersion` is newer than the current application.

Restore transaction behavior:

1. Parse and inspect header/envelope.
2. Check factory identity.
3. Reject a future schema.
4. Decrypt and verify GCM/authenticity and optional manifest size/checksum.
5. Validate table names against the allow-list.
6. Require explicit replacement confirmation in the UI.
7. Drop immutability triggers for affected/current tables.
8. Clear local identity-table state not stored in backups.
9. Delete included tables child-to-parent in reverse dependency order.
10. Insert rows parent-to-child in current dependency order.
11. Recreate dropped triggers.
12. Foreign-key violations fail the transaction and leave the pre-restore database unchanged.

Foreign-key checks are enabled. The restore service treats the payload, not the backup file order, as a compatibility input and reorders inserts according to `includedTables`.

## 5. Encryption and password/key handling

Portable backup v2:

- Data Encryption Key: random 32-byte DEK.
- Key Encryption Key: 32-byte KEK derived from the dedicated Backup Password.
- KDF: PBKDF2-HMAC-SHA256.
- Backup salt: 16 bytes.
- Payload cipher: AES-256-GCM.
- DEK wrap cipher: AES-256-GCM.
- 12-byte nonces and 16-byte GCM tags.
- Configured iteration count: `120000` in the production entropy configuration (`EntitlementConfig`) and test-specific lower values in isolated tests.
- Password minimum length: 8 characters.

The payload envelope carries the salt, iteration count, wrap nonce, wrapped DEK, data nonce, and ciphertext. It does not carry the plaintext password or KEK.

The dedicated password and secure key material are handled separately from application/owner login credentials:

- DEK: secure storage cache for unattended snapshots.
- KEK: secure storage cache for local wrapping.
- Password salt: secure storage, and also included in each portable envelope.
- Password verifier: PBKDF2 salt/hash/iterations in secure storage.
- Plaintext password: never persisted.

Legacy backup v1:

- Uses the previous device-bound passphrase construction.
- Cannot be restored on a different device.
- Requires the original device's legacy key in secure storage.
- The UI explicitly labels legacy snapshots as non-portable.

## 6. Data included and excluded

`includedTables` in `LocalBackupService` contains business and audit data, including:

- `factory_profile`, principals and permission grants.
- Product/category/unit/conversion/master data.
- Warehouses, storage locations.
- Suppliers and customers.
- Stock movements and ledger entries.
- Purchasing, receipts and receipt lines.
- Last-purchase-cost history.
- Production orders/components/operations/progress/results/receipts/issues/waste/returns/cost snapshots.
- Sales orders/lines, shipments/lines.
- Receivables, payables, settlements, cash transactions and cashbox.
- Monthly expenses and profit/costing rows.
- Excluded water legacy expense archive.
- `audit_events`.

Explicitly excluded tables:

- `local_metadata`.
- `local_credentials`, `local_invitations`, `local_login_attempts`.
- `auth_sessions`, `owner_accounts`, `applied_entitlements`.
- `subscription_periods`, `platform_accounts`, `platform_entitlements`, `platform_audit_events`, `platform_admin_settings`.
- `sync_journal`, `sync_state`.

Additional identity state cleared by restore even if it exists locally:

- `local_login_attempts`.
- `local_invitations`.
- `local_credentials`.

Consequently, restore recovers business data but requires fresh local sign-in/re-enrollment state; employees require a fresh invitation. It does not copy or replace the Android Keystore, lease, factory binding, revocation marker, clock-integrity state, owner session, backup DEK cache, or other secure-storage material.

## 7. License/device-binding interaction

License state is not represented in the backup payload and is not replaced transactionally by restore.

Preserved outside the relational restore:

- Lease envelope: `paperfactory.lease.envelope.v1`.
- Factory binding: `paperfactory.factory.binding.v1`.
- Revocation marker: `paperfactory.license.revoked.v1`.
- Subscription clock-integrity floor: `subscription_clock_integrity_v1`.
- Owner session token and password-reset state.
- Platform-admin signing seed/login fields.
- Android Keystore ECDSA P-256 private key alias: `license_device_key_v1`.
- Portable backup password cache.

The restore pipeline does not clear or overwrite those secure-store keys. It can adopt the DEK from a portable backup after successful Drive restore, but this is backup-key adoption, not licensing-state restoration.

Lease verification is Ed25519 over pinned server trust material. It verifies issuer, schema/version, algorithm, factory, device fingerprint, expiry and grace. Revalidation is guarded by a cross-isolate lock and WorkManager. Device identity is Android Keystore-resident and non-exportable. Verified revocation clears the Lease and binding and deletes the Keystore key.

During restore, business state and the existing licensing/binding state coexist independently. A mismatch will be handled by the existing Lease gate, not silently rewritten by backup restore.

## 8. Existing verification and test coverage

### Targeted tests run during this audit

- Migration, backup, portable backup, and schema baseline suites: **29 tests passed**.
- The suite used isolated SQLite FFI databases and covered:
  - V18/20/21 migration markers and V22 neutralization.
  - Restore replacement of prior finance/ledger state.
  - Wrong-password rejection.
  - Legacy-v1 label and key behavior.
  - Password change without DEK change.
  - Failed restore rollback.
  - Dependency-order restoration.
  - Tables absent from old backups are cleared.
  - Production components absent from old backups are handled.
  - Full table classification.
  - Drive restore validation/cancellation/failure/temperature behavior.
- Lease storage and revalidation suites: **24 tests passed**.
- The suites covered exact lease-envelope storage, secure-store failures, WorkManager routing, revocation markers, lock ownership, stale-lock reclamation, and outcome mapping.

### Additional existing tests

- `mobile/test/phase61_migration_verification_test.dart`: fresh V23, V18/V20 upgrade, V21 candidate preservation, V22→V23 production-line addition.
- `mobile/test/backup_restore_regression_test.dart`: state replacement and transaction rollback.
- `mobile/test/portable_backup_and_drive_restore_test.dart`: portable envelope, wrong password, legacy backup, password rotation, table ordering, FK rollback, Drive restore/UI.
- `mobile/test/schema_phone_baseline_test.dart`: phone V18 workflow and V20 preservation.
- `mobile/test/services/lease_*_test.dart` and `license_revalidation_test.dart`: lease trust, secure state, activation/revalidation and workers.
- Android unit/instrumented device-key tests: encoding and real Keystore behavior (physical execution status is external).

The standalone `mobile/artifacts/phase12/evidence/phase12_backup_restore_compatibility_test.dart` is not currently executable in isolation: it fails compilation because helper methods and variables in that artifact are missing or mismatched. It is not evidence of a passing Phase 12 compatibility test.

### What the tests prove

- Verified: isolated source behavior for migration, backup encryption, restore ordering/rollback and lease secure storage/revalidation logic.
- Not proven: real installed V18 database migration on the physical phone.
- Not proven: real backup restoration against the original phone backup.
- Not proven: real Android Keystore, Samsung package installer, app upgrade or WorkManager behavior.
- Not proven: live license-server revalidation, revocation or Drive OAuth/restore.

## 9. Previous phase reports and unresolved blockers

### Phase 10

`mobile/artifacts/phase10/PHASE10_UPGRADE_READINESS_REPORT.md`:

- Verdict: conditional GO for the `.licensetest` lineage.
- Directly verified isolated V18→V23 migration, induced rollback/retry and partial V21 normalization.
- Static identity evidence showed package, signer, manifest and permissions continuity.
- Read-only device evidence showed the original APK installed at versionCode 3/versionName 1.0.2.
- Release conditions were version bump, signer/package continuity, controlled on-device smoke test and backup recovery.

### Phase 11

`mobile/artifacts/phase11-rc/PHASE11_RELEASE_CANDIDATE_REPORT.md`:

- Verdict: release candidate verified; ready for separate review.
- Only the pubspec version changed from `1.0.2+3` to `1.0.3+4`.
- Candidate contains no database/migration or licensing behavior source changes.
- Controlled on-device upgrade testing remains explicitly deferred.

### Existing unresolved blockers

- Live Google Drive OAuth acceptance and OAuth project configuration.
- Real production signing/key custody and server trust setup.
- Real-device end-to-end lease activation/revalidation/revocation.
- Android Keystore/StrongBox real-device verification.
- Controlled in-place upgrade smoke test on the protected device.
- Real restore of the user's existing backup.
- Unapproved fiber/tray BOM, consumption and accounting policies.
- Device replacement/lost-device policy and re-enrollment policy.

## 10. Phase 11 APK verification results

On-disk verification for `mobile/artifacts/phase11-rc/app-licensetest-release.apk`:

- Exists: yes.
- SHA-256: `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E`.
- Package ID: `com.paperfactory.erp.paper_factory_mobile.licensetest`.
- Version name: `1.0.3`.
- Version code: `4`.
- Signing certificate SHA-256: `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11`.
- minSdk/targetSdk: `24/36`.
- Native ABIs: `arm64-v8a`, `armeabi-v7a`, `x86_64`.
- Existing evidence reports v2 signature verification and a matching signed certificate.

Static in-place-update conclusion:

- Package ID matches the protected original.
- Signing certificate matches the protected original.
- Version code 4 is greater than original version code 3.
- Manifest and permissions have no identified change except version attributes according to existing Phase 11 evidence.
- Android package-manager static eligibility is positive.
- Actual on-device Package Manager replacement, migration and data preservation were not performed.

## 11. Exact files that need investigation or modification in the next stage

No source modification is authorized or recommended based only on this report.

Primary review surfaces:

- `mobile/lib/data/local_database.dart`.
- `mobile/lib/services/local_backup_service.dart`.
- `mobile/lib/services/backup_key_service.dart`.
- `mobile/lib/services/local_backup_storage.dart`.
- `mobile/lib/services/drive_restore_service.dart`.
- `mobile/lib/screens/owner/owner_backup_screen.dart`.
- `mobile/lib/services/auto_sync_service.dart`.
- `mobile/lib/services/lease_activation_service.dart`.
- `mobile/lib/services/lease_store.dart`.
- `mobile/lib/services/factory_binding_store.dart`.
- `mobile/lib/services/license_revalidation.dart`.
- `mobile/lib/services/license_revocation_marker.dart`.
- `mobile/lib/services/secret_store.dart`.
- `mobile/lib/services/device_key_service.dart`.
- `mobile/android/app/src/main/kotlin/com/paperfactory/erp/paper_factory_mobile/devicekey/DeviceKeyManager.kt`.
- `mobile/lib/services/app_update_service.dart`.
- `mobile/android/app/src/main/kotlin/com/paperfactory/erp/paper_factory_mobile/apkupdate/ApkUpdateChannel.kt`.
- `mobile/pubspec.yaml`.
- `mobile/android/app/build.gradle.kts`.

Primary test surfaces:

- `mobile/test/phase61_migration_verification_test.dart`.
- `mobile/test/backup_restore_regression_test.dart`.
- `mobile/test/portable_backup_and_drive_restore_test.dart`.
- `mobile/test/schema_phone_baseline_test.dart`.
- `mobile/test/services/lease_store_test.dart`.
- `mobile/test/services/lease_verifier_test.dart`.
- `mobile/test/services/license_revalidation_test.dart`.
- `mobile/test/services/lease_activation_service_test.dart`.
- `mobile/android/app/src/test/kotlin/com/paperfactory/erp/paper_factory_mobile/devicekey/`.
- `mobile/android/app/src/androidTest/kotlin/com/paperfactory/erp/paper_factory_mobile/devicekey/`.

Evidence surfaces:

- `mobile/artifacts/phase10/`.
- `mobile/artifacts/phase11-rc/`.
- `mobile/artifacts/phase12/evidence/phase12_backup_restore_compatibility_test.dart`.
- `mobile/artifacts/copilot-handover/PROJECT_CONTEXT_AND_SAFETY_AUDIT.md`.

## 12. Explicit limitations and unknowns

- The actual location and format of the user's on-phone automatic backup was not accessed and is unknown.
- The backup password was not obtained or validated.
- The real phone database was not read or migrated.
- The original and candidate APKs were not installed or updated on the physical device during this audit.
- A live restore was not performed.
- The standalone Phase 12 compatibility script does not currently compile and cannot establish compatibility by itself.
- The live license server was not contacted or modified.
- Device Keystore/StrongBox behavior on the SM-A037F is not established by source/test alone.
- Google Drive OAuth and real cloud restore are not established.
- App Update server publication and physical installer permission behavior are not established.
- The full repository test suite was not rerun in this stage; only targeted suites and existing historical evidence were considered.
- Existing full-suite counts and phase reports are historical evidence, not fresh verification of the current working tree.
- Any source change in a later stage must account for all existing modified/untracked files and preserve the protected original signing/package identity and factory data.
