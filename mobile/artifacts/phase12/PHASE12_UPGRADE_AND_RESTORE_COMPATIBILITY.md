# Phase 12 — Upgrade and Restore Compatibility

**Date:** 2026-12-26
**Mode:** isolated compatibility testing only; no phone installation, no live restore, no application launch, and no private phone data access
**Candidate:** `mobile/artifacts/phase11-rc/app-licensetest-release.apk`

## Final verdict

**PARTIALLY VERIFIED — ACTUAL BACKUP FILE NOT AVAILABLE FOR VALIDATION**

The portable backup/restore implementation was exercised end-to-end with an isolated V18 source database and the production V23 restore implementation. The user's existing phone `.mfb` file was not available and was not read or modified. Therefore this verdict does not claim that the specific phone backup is known to restore successfully.

## 1. Source implementation and exact call chain

### Export

- UI/background snapshot entry: `AutoSyncService.perform()` in `mobile/lib/services/auto_sync_service.dart`.
- Portable key material: `BackupKeyService.automaticContext()` in `mobile/lib/services/backup_key_service.dart`.
- Payload creation: `LocalBackupService.createBackup()` in `mobile/lib/services/local_backup_service.dart`.
- Portable encryption: `EntitlementCrypto.sealPortableBackup()` in `mobile/lib/services/entitlement_crypto.dart`.
- Local file write: `LocalBackupStorage.writeNew()` in `mobile/lib/services/local_backup_storage.dart`.
- Canonical filename: `factory-backup.mfb`.
- Optional Drive upload: `DriveBackupService`.
- Optional owner local restore: `_restoreLatest()` in `mobile/lib/screens/owner/owner_backup_screen.dart`.
- Optional SAF export/import: `BackupTransferService` / `SafBackupTransferAdapter` and the Android `paperfactory/backup_saf` channel.

The automatic snapshot flow reads all exported tables in one SQLite read transaction, creates the encrypted document, writes it to a temporary `.tmp` file, atomically renames it over the canonical file, then deletes older `.mfb` files. Backup passwords are not part of the export call chain.

### Import

- Local UI: select the local snapshot, inspect header, ask for password, validate, require replacement confirmation, then call `restoreBackup()`.
- Drive UI: download to a temporary non-`.mfb` file, inspect, validate/decrypt, require confirmation, adopt the backup DEK, restore, and delete the temporary file in `finally`.
- SAF: the user-selected file is delivered as UTF-8 text through the Android method channel; the normal backup pipeline performs format, factory, integrity, and password validation.

## 2. `.mfb` format and encryption

Top-level format:

- `format`: `manufacturing-erp-local-backup`
- `formatVersion`: `1`
- `factoryId`: factory identity
- `schemaVersion`: application database schema at creation
- `createdAt`: UTC ISO-8601
- `appVersion`: recorded application version metadata
- `payloadBytes`: plaintext JSON payload size
- `ciphertextBytes`: optional ciphertext size
- `payloadSha256`: SHA-256 of plaintext JSON payload
- `envelopeVersion`: `1` legacy or `2` portable
- `payload`: encryption envelope

The plaintext payload is UTF-8 JSON:

```text
{"tables":{"table_name":[{"column":"value", "..."}]}}
```

It is a relational allow-listed payload, not a raw SQLite database copy and not a compressed archive.

Portable envelope v2 fields include:

- `format`: `paper-erp-portable-backup`
- `envelopeVersion`: `2`
- `cipher`: `AES-256-GCM`
- `kdf`: `PBKDF2-HMAC-SHA256`
- `dek_wrap`: `AES-256-GCM`
- `kdf_iterations`: positive integer
- `kdf_salt`: 16-byte Base64 salt
- `dek_wrap_nonce`: 12-byte Base64 nonce
- `wrapped_dek`: 32-byte DEK encrypted by the KEK
- `nonce`: 12-byte Base64 payload nonce
- `ciphertext`: encrypted payload plus GCM authentication tag

The production implementation uses:

- 32-byte random DEK.
- 16-byte random KDF salt.
- 12-byte random AES-GCM nonce for each payload/DEK wrap operation.
- 16-byte GCM authentication tag as produced by the `cryptography` package's `SecretBox.concatenation()` representation.
- PBKDF2-HMAC-SHA256 with `120000` configured iterations in the production configuration.
- Minimum backup password length: 8 characters.

Wrong passwords or ciphertext/tags modified after creation fail GCM authentication or DEK unwrapping. The importer also validates envelope shape, exact 16-byte salt, exact 12-byte nonces, nonzero iterations, plaintext size, ciphertext size if declared, and plaintext SHA-256 if declared.

## 3. Original V18 and portable-format compatibility

The original `1.0.2+3` APK (`mobile/artifacts/parity-original-baseline/base.apk`) contains portable-format markers in all three native `libapp.so` snapshots:

- `manufacturing-erp-local-backup`
- `paper-erp-portable-backup`
- `backup_master_key`
- `factory-backup.mfb`
- `PBKDF2-HMAC-SHA256`
- `AES-256-GCM`

This establishes that the original APK baseline has the portable-v2 implementation vocabulary. It does not establish the exact user's backup password or prove the exact historical exported row set.

The importer accepts a backup only when:

- Top-level format and formatVersion are correct.
- The payload has a supported envelope version.
- `schemaVersion <= 23`.
- Factory identity matches unless an explicit cross-factory confirmation path is used.
- Envelope fields and lengths are valid.
- The backup password decrypts the payload and the GCM tags verify.
- Optional payload size and SHA-256 metadata match.
- Every payload table name is in the allow-list.
- The V18 row set contains only columns recognized by the V23 destination.

The restore implementation does not perform a second SQLite database migration while importing. It restores the backup payload into an already-open V23 database. Missing V23-only columns receive their SQLite/default values. V23-specific `production_line` is populated by the existing V23 schema default `''`. V19-to-V22 finance candidate fields remain absent/neutralized as created by the V23 migration implementation.

Tables introduced after V18 are never populated by an older payload if they are absent from that payload. The restore service clears every current included table, including tables absent from older payloads, before inserting payload rows. Therefore stale target rows in tables absent from an older backup are removed.

## 4. Isolated end-to-end test

The separate supported test is:

`mobile/test/phase12_portable_backup_restore_test.dart`

It uses only temporary SQLite FFI databases and an in-memory secret store. It does not open the live application database or access a phone.

The test:

1. Creates a fresh V23 database.
2. Converts that temporary database to a V18 fixture and marks `PRAGMA user_version = 18`.
3. Seeds factory/owner, product/unit/category, warehouse/location, customer, supplier, opening stock, purchasing, receipt, production order/operation, sales order/line, receivable, payable, and cash data.
4. Creates a portable backup through `LocalBackupService.createBackupWithPassword()` and the production `EntitlementCrypto.sealPortableBackup()` implementation.
5. Rewrites only the historical manifest fields to V18/application `1.0.2+3`, matching the original application's schema metadata; the encrypted payload and production envelope remain produced by the production implementation.
6. Opens the encrypted backup with `LocalBackupService.inspectBackup()` and `EntitlementCrypto.openPortableBackup()`.
7. Verifies the header, envelope, payload tables, and factory metadata.
8. Restores the payload into a fresh V23 target database.

Fresh test result:

- **2 tests passed**.
- V18 payload imported into V23.
- Customers, suppliers, production orders, purchasing, inventory, finance and relationships were present after restore.
- V23 `production_line` defaulted to `''`.
- V18 finance `submission_key` values were absent/null on V23 destination rows.
- `PRAGMA foreign_key_check` returned no rows.
- `PRAGMA integrity_check` returned `ok`.
- The V23 `PRAGMA user_version` remained `23`.

This test proves the source-level V18 portable-payload-to-V23 restore path. It does not prove that an unknown historical V18 backup contains a different or unsupported row schema.

## 5. Invalid password, corruption, rollback, and retry

The isolated test verified:

- Wrong password: `LocalBackupException`; target rows remained unchanged.
- Corrupted GCM ciphertext: `LocalBackupException`; target rows remained unchanged.
- Corrupted payload insert due to a missing product category/unit foreign key:
  - `validateBackup()` completed because structural validation succeeded.
  - `restoreBackup()` inserted under a SQLite transaction.
  - The foreign-key violation rolled back the complete restore.
  - A dirty customer row survived unchanged.
  - No partial broken product remained.
- Failed restore was retried with a newly produced valid portable backup.
- The valid retry restored the target successfully.

The restore transaction drops relevant immutability triggers, clears/restores data, inserts rows in parent-to-child order, and recreates triggers before commit. Trigger recreation and foreign-key checks are part of the same transaction. `catch` maps failure to `restoreFailed`; SQLite rollback leaves the prior database unchanged.

## 6. Included, excluded, and licensing state

The restore implementation replaces only allow-listed data tables in the backup. It clears and restores included business/audit tables. It does not replace the whole SQLite file.

Explicitly excluded or cleared state:

- `local_metadata`
- `local_credentials`
- `local_invitations`
- `local_login_attempts`
- `auth_sessions`
- `owner_accounts`
- `applied_entitlements`
- `subscription_periods`
- `platform_accounts`
- `platform_entitlements`
- `platform_audit_events`
- `platform_admin_settings`
- `sync_journal`
- `sync_state`

The restore also clears `local_credentials`, `local_invitations`, and `local_login_attempts` inside the database transaction. It does not delete or replace secure-store keys.

Secure/licensing state preserved outside the restore:

- Lease envelope key `paperfactory.lease.envelope.v1`
- Factory binding key `paperfactory.factory.binding.v1`
- Revocation marker key `paperfactory.license.revoked.v1`
- Subscription clock-integrity key `subscription_clock_integrity_v1`
- Owner session/reset state
- Platform-administrator secure-store state
- Android Keystore alias `license_device_key_v1`
- Portable backup DEK/KEK/salt/verifier cache

Therefore business restore does not replace the currently installed lease or device binding and does not install a backup's licensing state. Independent license revalidation remains required in real use, especially for a lease expiry or revocation state changed by the server. Employees need fresh invitations because local credentials are intentionally excluded.

## 7. Previous Phase 12 test compilation failure

The original evidence script:

`mobile/artifacts/phase12/evidence/phase12_backup_restore_compatibility_test.dart`

failed to compile for two distinct reasons:

- Undefined helper/API symbols:
  - `pumpWidgetForUi`
  - `pumpUntil`
  - `testerWidget`
  - `_uiTester`
- A test-helper type mismatch:
  - `canonicalTableMap(identityBeforeRestore).isEmpty` passes `Map<String, List<String>>` to a function that expects `Map<String, List<Map<String, Object?>>>`.
- A map iteration mismatch in the V18 table snapshot loop.

The undefined helpers are not present in the current repository test infrastructure. The script's UI section likely reflects an earlier test scaffold, while the current widget tests use locally defined pump helpers.

Resolution:

- The script was not deleted or rewritten.
- It is preserved as existing evidence.
- The script has no automatic passing result.
- A separate supported test was created at `mobile/test/phase12_portable_backup_restore_test.dart`.
- This was not classified as a production-code incompatibility; no production source change was made.

## 8. Phase 11 APK verification

APK:

`mobile/artifacts/phase11-rc/app-licensetest-release.apk`

Verified properties:

- SHA-256: `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E`
- Package ID: `com.paperfactory.erp.paper_factory_mobile.licensetest`
- Version name: `1.0.3`
- Version code: `4`
- APK zip entries: successfully opened for alignment verification
- `zipalign`: every listed entry was reported `OK`; alignment verification exited successfully
- APK signature: `Verifies`
- APK Signature Scheme v2: `true`
- Signer count: `1`
- Certificate DN: `CN=Factory Release Testing, OU=QA, O=Paper Factory, L=Local, ST=Local, C=US`
- Certificate SHA-256: `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11`

Signature verification was diagnosed and retried with `JAVA_HOME` set to Android Studio's JBR:

```text
C:\Program Files\Android\Android Studio\jbr
```

The prior failure was a missing Java runtime on `PATH`, not an APK signature failure.

## 9. Exact user recovery procedure

1. Keep the original `.mfb` backup in its existing phone folder.
2. Keep the backup password known locally; never enter or send it to a coding tool or chat.
3. Keep the original backup until every business and license check passes.
4. Perform the separately authorized in-place application update.
5. Open the upgraded application.
6. Navigate to the existing owner backup/restore workflow.
7. Select the original `.mfb` file through the app's restore workflow.
8. Enter the backup password locally.
9. Approve the explicit replacement confirmation.
10. Verify representative factory, customer, supplier, inventory, purchase, sale, production, finance, and report data.
11. Verify critical relationships and workflows.
12. Verify the existing lease and device/store binding independently in the license status/revalidation UI.
13. Perform license revalidation if the application is online and the server is available.
14. If a backup password is forgotten or a backup is legacy/non-portable, the existing backup cannot be assumed restorable on the upgraded device.

The procedure restores business data only. It does not promise to restore licensing, device-bound Android Keystore material, sessions, credentials, entitlements, or sync state.

## 10. Remaining limitations

- The actual phone backup file was unavailable.
- The actual backup password was not tested.
- The original V18 database was reconstructed and no live original database was opened.
- The exact historical V18 payload produced by the original installed binary was not decoded from the phone file.
- No APK was installed or updated on the phone.
- No live restore was performed.
- No live license server, revocation, Google Drive OAuth, or real Android Keystore state was tested.
- Real Samsung Package Manager installation/update behavior remains a separate authorization step.
- The standalone Phase 12 evidence script remains obsolete/incomplete and is preserved unchanged.
