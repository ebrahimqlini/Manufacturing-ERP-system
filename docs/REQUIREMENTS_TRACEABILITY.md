# Offline-First Factory ERP Requirements Traceability

Audit scope: the Flutter application, local SQLite schema/repositories, UI,
localization, tests, and current documentation in this checkout. The Django
source is treated as reference material only; no Django runtime or database
was accessed for this audit.

Updated 2026-11-30: the initial audit summary below is retained as historical
context. Portable backup envelope v2 and the Google Drive restore flow are
recorded in the matrix rows `DRIVE-01`, `BACKUP-01`, `PORTABLE-01`, `RESTORE-01`,
and `QA-01`. Earlier wording that describes a device-bound passphrase or Drive
as upload-only is superseded by those rows.

Status definitions:

- `IMPLEMENTED_AND_TESTED`: the behavior exists at its intended boundary and a
  relevant test verifies it.
- `PARTIAL`: some behavior exists, but an acceptance requirement remains.
- `MISSING`: no implementation was found.
- `BLOCKED`: a specific configuration, authority, or owner decision is needed
  before the requirement can be implemented or honestly verified.

## Initial audit summary

| Area | Finding |
|---|---|
| Application target | Flutter opens local SQLite (`mobile/lib/main.dart`), and local repositories implement parts of inventory, purchasing, production, sales, and expenses. Authentication and several existing screens still use the HTTP API (`mobile/lib/services/`, `mobile/lib/providers/auth_provider.dart`). This is not yet a standalone offline application. |
| Existing local persistence | `mobile/lib/data/local_database.dart` defines normalized tables and migrations; `mobile/lib/data/local_inventory_repository.dart` and `mobile/lib/data/local_business_repository.dart` use SQLite transactions and decimal strings. Repository workflow tests use SQLite FFI. |
| Business workflow gaps | Local production has explicit operation snapshots but no approved BOM/route source, raw-material consumption, LPC snapshots, COGS, final monthly profit, period locks, or loss carry-forward. Local employee/customer authorization and customer-safe catalog separation are incomplete. |
| External services | No Google Drive/OAuth client, sync workflow, backup/restore interface, or subscription/entitlement implementation was found in the Flutter source or dependencies. |
| Documentation conflict | The root README and mobile README describe a Django/API-dependent client; `OFFLINE_FIRST_ARCHITECTURE.md` describes the local-first target but still says water is recorded. `IMPLEMENTATION_STATUS.md` records the later owner-approved decision to remove water entirely. The local v4 SQLite schema/UI had reintroduced water; this run removes it from active local workflows and preserves legacy rows in an excluded archive. |
| Baseline preservation | At audit start: branch `main`, HEAD `cc65df66790300caf845ea8a8d4042ede65d4355`, 125 modified/untracked status entries, no edits staged by this run. Existing changes are preserved. |

## Requirement matrix

| ID | Expected behavior | Existing implementation / evidence | Status | Tests and gaps / action |
|---|---|---|---|---|
| APP-01 | Essential workflows run without a backend or internet. | Local SQLite is opened in `mobile/lib/main.dart`; local workflows are in `mobile/lib/data/`. Owner provisioning/subscription and all local business, inventory, finance, purchasing, production, sales, catalog, identity, and backup operations use SQLite only. New local routes (`LocalAccountLoginScreen`, `EmployeeLocalHomeScreen`, `EmployeeLocalOrderScreen`, `CustomerCatalogScreen`) provide employee and customer work without HTTP. The legacy HTTP login and legacy API-backed employee/customer screens still exist but are not required for local operation and are preserved rather than deleted. | IMPLEMENTED_AND_TESTED (local paths; legacy HTTP screens preserved) | `mobile/test/local_team_and_drive_test.dart` covers local team/catalog UI services; existing repository/workflow tests run against SQLite FFI. Device-level offline acceptance was not run because no Android device is connected. |
| APP-02 | Arabic and English with correct RTL/LTR across implemented workflows. | `mobile/lib/l10n/`, `AppLocalizations`, and locale-dependent theme/directionality; local operations widget test covers both summary directions. New authorization, identity/invitation, backup/restore, and grace strings exist in both `en.dart` and `ar.dart`; user-facing failures use stable localization keys instead of raw exceptions. | PARTIAL | `mobile/test/local_security_test.dart` asserts both maps contain every new authorization, identity, and backup key; existing widget tests preserve RTL/LTR. Some legacy API-backed screens still have untranslated or partial flows. |
| APP-03 | Durable local data, safe migrations, no silent persistence failures. | `LocalDatabase` versioned schema and downgrade refusal; repository writes use SQLite transactions. | PARTIAL | Existing migration/workflow tests cover selected entities. Add restart, rollback, migration, and integrity tests for all modules. |
| APP-04 | Loading, validation, success, and failure states complete without frozen UI. | Local operations screen shows loading/errors and awaits writes; bounded widget tests cover expense and production flows. | PARTIAL | Cover every dialog/action and error transition, including retries and slow/failed writes. |
| AUTH-01 | Owner, employee, customer, and separate platform-administrator experiences with least privilege. | API-derived role routing exists in `mobile/lib/models/user_model.dart` and auth services. The last verified profile (role and permissions) is cached and reused only for an offline session with a saved token; a reachable 401 clears it. Local `local_principals`/`permission_grants` are used by `LocalAuthorizationService`, `LocalIdentityService`, and every local repository; a separate platform-administrator experience exists with its own pinned-key unlock. The owner team screen creates/manages local employee and customer accounts, and local employee/customer sign-in routes to SQLite-backed screens. | IMPLEMENTED_AND_TESTED (local paths; legacy API path preserved) | Local identity, permission management, and authorization are covered by `mobile/test/local_security_test.dart` and `mobile/test/local_team_and_drive_test.dart`; offline-session tests cover cache reuse, refresh, and 401 clearing. |
| AUTH-02 | Financial/internal data is denied to employees/customers at the data boundary. | `LocalAuthorizationService` now guards every public method of `LocalBusinessRepository`, `LocalInventoryRepository`, `LocalFinanceRepository`, `LocalCustomerCatalogRepository`, `LocalIdentityService`, and `LocalBackupService`. Owner wildcard, granular employee codes, and the customer-only `catalog.view` are enforced; a missing actor, unknown/inactive principal, cross-factory principal, or missing grant is rejected with a localized error. | IMPLEMENTED_AND_TESTED | `mobile/test/local_security_test.dart` calls repositories directly with owner, permitted employee, denied employee, customer, cross-factory, inactive, and missing-actor contexts. A device owner who can modify the APK/database can still bypass local checks; this is documented, not claimed as server-grade enforcement. |
| INV-01 | Secure, role-bound, expiring, revocable, single-use local invitations. | Schema v8 adds `local_invitations` with a hashed single-use code, role, explicit permission list, 24-hour expiry, revocation, and redemption metadata. `LocalIdentityService` creates, lists, revokes, and redeems invitations atomically, writes the principal/grants/PBKDF2 verifier, and records audit events. Owner-only creation; escalation to the wildcard, identity administration, or platform authority is rejected; customer invitations are pinned to `catalog.view`. | IMPLEMENTED_AND_TESTED | `mobile/test/local_security_test.dart` covers valid, expired, revoked, reused, escalation, customer pinning, employee-denied creation, and five-failure login throttling. Cross-device invitation delivery and revocation remain manual and out of scope. |
| DATA-01 | Local products, units, suppliers/customers, warehouses, balances and auditable stock ledger. | Tables and `LocalInventoryRepository`/`LocalBusinessRepository` exist; decimal quantities and transactional movements are used. The owner `LocalMasterDataScreen` now creates/edits categories, units, warehouses, locations, products, suppliers, and customers and shows ledger-derived balances; `LocalBusinessRepository` adds validated upserts plus `inventoryBalances()`. No units, categories, or conversion factors are seeded. | PARTIAL | `mobile/test/local_master_data_test.dart` and `local_master_data_screen_test.dart` cover create/edit, blank-value rejection, and ledger balances. Search, role-aware writes, restart/migration coverage, and a purchasing UI remain. |
| DATA-02 | Purchase orders and actual receipts update stock once, with no over-receipt. | Local purchasing tables and receipt operations exist in `LocalBusinessRepository`; `listPurchaseOrders()` returns ordered/received/remaining quantities, receipts accept an explicit active location, and the owner `LocalPurchasingScreen` creates multi-line orders and receives against them. Order status is derived from updated lines inside the transaction. Duplicate references and over-receipt are re-validated against freshly read order lines inside the receipt transaction, so an interleaved or repeated post cannot double-post. | PARTIAL | `mobile/test/local_purchasing_test.dart` covers empty/listed orders, multiple partial receipts, complete closure, duplicate-reference rejection with one audit/sync row, over-receipt, one-valid/one-invalid-line rollback, and explicit-location ledger balances; `local_purchasing_screen_test.dart` covers the owner UI. Receipt reversal/correction UI remains missing. |
| PROD-01 | Valid configurable routes/BOMs, material consumption, progress, results, finished receipts, traceability. | Local production order operations are explicitly supplied; progress/results/receipts are transaction-backed. Schema v6 adds `production_material_issues`, `production_material_waste`, and immutable `production_cost_snapshots`; materials are issued at LPC and waste is measured/valued. | PARTIAL | Production order, consumption, waste, and costing workflow tests exist in `mobile/test/local_business_workflows_test.dart` and `mobile/test/local_costing_workflows_test.dart`. Approved paper-cup/fiber BOM quantities and the fiber incoming-material route remain an owner decision. |
| COST-01 | LPC history and persisted direct-material cost by business date. | `last_purchase_cost_history` and `last_purchase_costs` are maintained by `recordPurchaseReceipt`; `lastPurchaseCostAsOf` and material issues use only prices whose receipt effective date is on or before the issue date. Future prices are never substituted. | IMPLEMENTED_AND_TESTED | `mobile/test/local_costing_workflows_test.dart` covers historical lookup, future-price exclusion, issue valuation, and missing LPC rejection. |
| COST-02 | Shipment-based COGS and historical reports; missing cost is unavailable, not zero. | `LocalFinanceRepository` values shipped lines from the latest local production cost snapshot dated on or before the shipment date, persists `monthly_profit_cogs_lines`, and reports missing snapshots as incomplete. Unsold finished goods are excluded. | IMPLEMENTED_AND_TESTED | `mobile/test/local_costing_workflows_test.dart` verifies shipped-only COGS, unsold stock exclusion, and the unavailable state when no snapshot exists. |
| FIN-01 | Approved expense categories, completeness, period snapshots, tax, and loss carry-forward. | Local monthly expenses support labor, electricity, maintenance, other industrial, and tax with explicit missing/zero states. `LocalFinanceRepository` deducts opex and qualifying waste, finalizes/reopens periods with audit reasons, and carries losses across consecutive finalized months. Water remains excluded. | IMPLEMENTED_AND_TESTED | Costing tests cover missing vs zero, zero tax default, persistent snapshots, finalize/reopen guards, and a loss→profit→loss carry-forward sequence. |
| FIN-02 | Water absent from active workflows and accounting; preserve user history safely. | Django-side status documents owner approval to remove water. Local v4 schema, repository, UI, and l10n previously reintroduced it. This run adds v5 migration to archive legacy rows and removes water from active local forms and calculations. | IMPLEMENTED_AND_TESTED | Add/retain regression tests for rejection, archived-row preservation, and omission from lists/summaries. |
| WASTE-01 | Distinguish unusable waste from usable leftover; price and report waste. | Schema v6 `production_material_waste` records expected/actual counts, difference, percentage, target, LPC valuation, qualification, reversal, and audit. Material issue is the only stock movement, so measured waste cannot be double-counted. Qualifying waste is excluded from production unit cost and deducted from monthly profit once. | PARTIAL | `mobile/test/local_costing_workflows_test.dart` covers count math, valuation, bound against issued material, reversal, and single deduction. Financial treatment of sellable/recyclable leftovers remains BLOCKED pending an owner decision. |
| REPORT-01 | Reports use persisted authoritative records and expose missing inputs. | `LocalReportsScreen` now provides Stock, Production, Waste, Purchasing, Sales, and Monthly tabs with English/Arabic labels. Values come from the posted stock ledger, production results and operation progress, measured waste, purchase orders, sales shipments, recorded expenses, and `monthlyOperationsSummary`. Production scrap stays separate from valued raw-material waste; missing waste valuation is null; missing expenses are listed separately from confirmed zero; incomplete COGS/monthly result/profit are shown as unavailable with blockers instead of zero. | PARTIAL | `mobile/test/local_reports_test.dart` covers empty states, ledger balances, production operation progress, scrap-versus-waste separation, reversed-waste exclusion, missing-versus-zero expenses, incomplete COGS/profit, and sales shipment summaries. `local_reports_screen_test.dart` covers empty report states and English/Arabic RTL labels. Repository-level authorization now denies customers and non-finance employees before any report query runs. |
| DRIVE-01 | Authorized Drive encrypted-backup file exchange, integrity handling, and honest status (not database sync). | `mobile/lib/services/drive_backup_service.dart` keeps Drive v3 `drive.file` list/upload/download/delete, SHA-256 verification of uploaded and downloaded bytes, one bounded 401 recovery, and explicit error states. Exactly one current cloud copy is kept: the previous file is deleted only after a replacement upload passes checksum verification. Authorization uses Google Identity Services `AuthorizationClient` through the local `drive_auth_android` Flutter plugin: silent tokens use `applicationContext`, background `hasResolution()` becomes `AUTH_REQUIRED` with no UI, consent is foreground-only, and confirmed disconnect calls `revokeAccess()`. No refresh token, client secret, custom URI scheme, code exchange, or backend is used. The build gate is `GOOGLE_DRIVE_ENABLED` (default false). `sync_journal`/`sync_state` drive local encrypted snapshots, not real-time synchronization. | IMPLEMENTED_AND_TESTED (mocked plugin/HTTP; live device not tested) | `mobile/test/local_team_and_drive_test.dart` covers REST list/upload/download/checksum/error mapping, silent token, `AUTH_REQUIRED`, 401 clear-once renewal, interrupted upload preserving the old file, disconnect, plugin error mapping, and source-level main/WorkManager registration. `mobile/test/portable_backup_and_drive_restore_test.dart` adds download failure, cancelled confirmation, auth-required restore, and a successful UI restore. Live verification requires the Android OAuth client and device steps in `docs/DRIVE_OAUTH_SETUP.md`. |
| CAT-01 | Customer sees only published catalog and public factory details; no private records/orders/payments. | `LocalCustomerCatalogRepository` returns only `published = 1 AND active = 1` products through `PublishedCatalogItem` (id, SKU, name, category, base unit, published price), plus `factoryInfo()` with only the approved factory name, address, and phone. The projection has no cost, stock, supplier, employee, note, or unpublished field. Internal repositories reject the customer's catalog-only grant. | IMPLEMENTED_AND_TESTED | `mobile/test/local_security_test.dart` verifies published-only/active-only filtering, the exact safe field set, and direct denial of master data, customers, inventory, finance, and production reports to a customer actor. `mobile/test/local_team_and_drive_test.dart` verifies guarded factory contact details. No customer ordering/cart/quotation/checkout/payment workflow was added. The legacy API customer screens are preserved but are not part of the local customer route. |
| SUB-01 | Administrator-created owner account, subscription lifecycle, automatic expiry, renewal, suspension, signed entitlement exchange, and offline session. | Implemented in `mobile/lib/services/platform_admin_service.dart`, `owner_account_service.dart`, `entitlement_crypto.dart`, `subscription_policy.dart`, `mobile/lib/data/account_repository.dart`, and schema v7. The administrator creates/activates/suspends/renews accounts, issues Ed25519-signed AES-GCM packages, and records immutable audit history. The owner device verifies the pinned issuer (current or configured previous rotation key), package binding, revision, and replay, provisions once, stores a secure session token, enforces the inclusive end date plus the owner-approved 3-day grace, and preserves all factory data. A platform-admin device refuses to operate when bound to a factory. | IMPLEMENTED_AND_TESTED (external key/device setup pending) | `mobile/test/account_subscription_test.dart` covers the 3-day boundary group plus duplicate/date validation, missing owner/factory/password validation, auto-expiry audit, suspension, renewal history, renewal after expiry, offline relaunch, stale/replay/tamper/wrong-account/wrong-factory/invalid-issuer/invalid-signature rejection, role separation, immutable records, and journeys A–E. `mobile/test/local_security_test.dart` covers accepted previous-key rotation and rejection when the previous key is not pinned. Production issuer-key custody and a real Android device run remain external blockers. |
| GRACE-01 | Exactly three offline grace days after the inclusive end date, derived from the stored end date and not resettable by relaunch, failed import, or clock change. | `SubscriptionPolicy.defaultOfflineGraceDays = 3`, `EntitlementConfig.offlineGraceDays` defaults to `3`, and `graceDaysRemaining()` counts the remaining grace days. Suspension takes precedence. `SubscriptionClockIntegrity` persists a monotonic observation floor and evaluates every guarded owner login/relaunch/refresh/import with `max(wall clock, floor)`, so a rewound device clock cannot extend access; large backward jumps are audited as `SUBSCRIPTION_CLOCK_BACKWARD` episodes and the subscription card shows a localized suspicion note. The device clock is not claimed tamper-proof; residual limits (clear app data, no hardware clock, no online authority) are documented. The subscription card shows `subscriptionInGrace`, the grace message, and the remaining-day count in English and Arabic. | IMPLEMENTED_AND_TESTED | `mobile/test/account_subscription_test.dart` has a dedicated 12-test group for the end date, grace days 1–3, the fourth day, relaunch, suspension during grace, renewal during grace with preserved history, invalid/stale packages, and failed imports. `mobile/test/subscription_clock_integrity_test.dart` adds 18 tests covering the unchanged boundaries, floor booking, forward movement, tolerated corrections, flagged large rollbacks, episode counting across relaunches, package-stamp evidence/future-stamp counting, guarded relaunch expiry, grace-window rollback with days burned honestly, audit-per-episode, reconnection renewal, verified suspension after relaunch, reactivation, stale/replay rejection, and provision replay. |
| BACKUP-01 | Encrypted, integrity-verified local backup and safe staged restore that excludes credentials, private keys, and session tokens, with a usable UI. | `LocalBackupService` exports a versioned envelope (`format`, `formatVersion`, `schemaVersion`, `createdAt`, `factoryId`) whose allow-listed relational payload is sealed in portable envelope v2. `local_credentials`, `local_invitations`, `local_login_attempts`, sessions, platform/owner account tables, subscription tables, and sync tables are excluded. Restore inspects envelope shape, validates header/version/factory and decrypts before a single transaction that temporarily drops and recreates immutability triggers and replaces rows children-first/parents-first. `LocalBackupStorage` atomically replaces the single canonical `.mfb` under the app documents `backups/` folder and uses non-`.mfb` temp files for downloads. `OwnerBackupScreen` provides Backup Password management, local restore, the legacy non-portable warning, validate-before-restore, confirmation, and success/failure messages; SAF export remains user-selected. | IMPLEMENTED_AND_TESTED (local UI and Android SAF transfer; real-device pick/write and live Drive pending) | `mobile/test/local_security_test.dart` covers valid encrypted backup, absence of secret tables/values, successful relational restore, corrupt payload, wrong password, unsupported version, wrong factory, explicit cross-factory confirmation, interrupted rollback, credential clearing, unique file naming, and permission denial. `mobile/test/local_team_and_drive_test.dart` covers local file storage and Drive integrity. `mobile/test/backup_transfer_test.dart` covers export saved-name reporting, honest cancellation, empty-content rejection, unavailable-platform and read-failure mapping; `MainActivity` SAF bridge is exercised only by the build (no device connected). |
| PORTABLE-01 | A backup can be restored on a new device with only the encrypted file and the dedicated Backup Password; no original secure storage, Android Keystore, device ID, or prior local key. | `EntitlementCrypto.backupEnvelopeFormat = paper-erp-portable-backup`, `backupEnvelopeVersion = 2`. A random 32-byte DEK encrypts the payload with AES-256-GCM; a KEK derived via PBKDF2-HMAC-SHA256 (120,000 iterations) from the Backup Password and a random 16-byte salt wraps the DEK with authenticated AES-256-GCM. The envelope carries salt, both 12-byte nonces, algorithm IDs, iterations, wrapped DEK, and tags. `BackupKeyService.adoptFromBackup` lets the restored device create future snapshots with the same DEK; password changes rewrap the same DEK and force republication. Password/DEK are never persisted as text or logged; legacy v1 is explicitly non-portable. | IMPLEMENTED_AND_TESTED (in-process cross-device simulation; real device-A/B pending) | `mobile/test/portable_backup_and_drive_restore_test.dart` verifies decrypt across two isolated fixtures with only file + password, wrong password, bad tag, corrupt/missing envelope fields, unsupported version, legacy rejection, password change with preserved restore, and rollback. No real Android device-A/device-B test was run. |
| RESTORE-01 | Restore the current cloud backup safely: authorize, verify, validate, confirm, transact, and clean up with no database change on failure. | `DriveRestoreService.restoreCurrent` requires the build gate and stored account label, lists the newest Drive backup with silent GIS tokens, downloads with SHA-256 verification to a non-`.mfb` temp file, inspects format/version/factory/envelope before prompting for the Backup Password, validates/decrypts before any write, rejects legacy v1 as non-portable, requires explicit replace confirmation, adopts portable key material, runs the existing transactional restore, and deletes the temp file in `finally`. `error_text.dart` maps `DriveRestoreException` and `BackupPasswordException` to localized English/Arabic keys. | IMPLEMENTED_AND_TESTED (fake gateway/API and widget test; live Drive pending) | `mobile/test/portable_backup_and_drive_restore_test.dart` covers download/list failure, cancellation, failed validation, unsupported version, auth-required restore, successful service restore, and successful restore through `OwnerBackupScreen` with temp-file cleanup. Live Google Drive/account verification remains external. |
| KEY-01 | Production signing-key custody, rotation, and recovery without shipping the private seed. | The Ed25519 seed is imported into platform secure storage on the administrator device and is never written to SQLite, logs, packages, audit rows, or the APK. The owner build pins `ENTITLEMENT_ISSUER_PUBLIC_KEY` and can accept one rotation overlap key through `ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS`. Administrator unlock requires the seed matching the current pinned key. Custody, generation, two-person recovery, rotation, and compromise procedures are documented in `docs/SIGNING_KEY_CUSTODY.md` without any secret material. | IMPLEMENTED_AND_TESTED (external secret pending) | `mobile/test/local_security_test.dart` verifies previous-key acceptance and rejection when not configured; `account_subscription_test.dart` covers signature/replay rejection. The production seed, secure offline backup medium, and custodian assignment must be supplied externally; no production secret is in the repository. |
| REL-01 | Release build configuration uses externally supplied signing secrets only and does not ship development assumptions. | `android/app/build.gradle.kts` reads `android/key.properties` only when present and leaves the release build unsigned otherwise; the debug signing fallback was removed. `key.properties`, `*.keystore`, and `*.jks` are ignored. Android app backups are disabled, release HTTP is HTTPS-only by platform default, and the secure store remains Keystore-backed. | PARTIAL | Configuration is verified by analysis/build; the 2026-11-04 release attempt was blocked before signing by a Windows Application Control policy on Flutter's AOT `gen_snapshot.EXE`, and no keystore is present. A real production signing run and signed APK remain external actions. |
| L10N-02 | New identity, authorization, backup, and subscription errors are localized without leaking internals. | Stable error codes map to `identityError_*`, `authorization*`, `backupError_*`, `backupPassword_*`, and `driveRestore_*` keys in `mobile/lib/l10n/en.dart` and `ar.dart`. User-facing text contains no SQL, stack trace, cipher detail, password, or token. Grace strings are available in both languages. | IMPLEMENTED_AND_TESTED | `mobile/test/local_security_test.dart` asserts both maps contain every identity, backup, and authorization key; `mobile/test/portable_backup_and_drive_restore_test.dart` drives the English backup/restore UI; existing widget tests preserve RTL/LTR behavior. |
| SEC-01 | Atomic writes, idempotency, state validation, audit, locks, integrity checks. | SQLite transactions, uniqueness constraints, movement/audit scaffolding, and immutability triggers exist in local repositories. Master-data upserts validate required text and warehouse existence before writing. Every public local repository/service method now checks an actor and granular permission before touching data. Invitations redeem atomically (principal, grants, verifier, audit). Encrypted backup/restore validates format, version, factory identity, and decrypted payload before a single transactional replace with immutability triggers dropped and recreated; any failure rolls back. Restore clears local credentials because they are deliberately excluded. | PARTIAL | `mobile/test/local_security_test.dart` covers direct-call denial, cross-factory/inactive principals, invitation replay/expiry/revocation, corrupt/wrong-factory/unsupported/interrupted restore rollback, and secret exclusion. Period locks and cross-device atomicity remain incomplete; an offline device still cannot detect a server-side legacy token revocation, and a device owner can tamper with the local database/APK. |
| QA-01 | Full suite, analysis, format, APK build; device test only if available. | Latest run (2026-12-04): `dart format --set-exit-if-changed lib test` reported `Formatted 136 files (0 changed)`; `flutter analyze` reported `No issues found!`; `flutter test --concurrency=1` passed **314 tests** with 5 device-only skips, including the one-screen password/confirmation dialog with reveal toggles, the `production_order_components` restore regression, and the schema-table classification guard. `flutter build apk --release --dart-define=GOOGLE_DRIVE_ENABLED=true --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=CG5VnoLWMnpANGcOSucRZZwPOCMwFi6QhcHYV6Xn5BQ= --dart-define=ENTITLEMENT_ISSUER_ID=platform-admin` succeeded: `mobile/build/app/outputs/flutter-apk/app-release.apk` (69,216,270 bytes, SHA-256 `7538DA85CEAA9F691392CDDC4FA3E1B4CE7E39D801FC37B275023FE200373CCE`). Earlier unsigned/older-hash artifacts are historical. | IMPLEMENTED_AND_TESTED (source, automated tests, and configured test-release build; live/device pending) | Real Android device-A/device-B restore, Google Console/account grant, live Drive upload/restore, and production-keystore rollout were not performed. No Git staging, commit, push, reset, clean, or stash was used for this phase. |

## Work performed after the initial audit

- Added local SQLite schema v5 migration. Existing WATER rows move, with all
  recorded fields retained, into `excluded_legacy_expenses`; active expenses
  are copied without WATER into the rebuilt constrained table.
- Removed WATER from supported local expense categories, summary outputs,
  active expense listings, UI choices, and English/Arabic labels.
- Updated SQLite workflow/migration tests to require rejection of new WATER
  entries and preservation/exclusion of historical WATER rows.
- Added SQLite schema v6: last-purchase-cost current/history records,
  production material issues, measured production waste, production cost
  snapshots, and loss-recovery columns on monthly profit periods, with
  immutability triggers on posted cost/waste records.
- Added LPC maintenance to purchase receipts and date-bounded LPC lookup;
  material issues and waste valuation reject missing prices instead of
  substituting one.
- Added `LocalFinanceRepository`: shipment-based COGS, expense completeness,
  qualifying-waste deduction, monthly result, accumulated-loss carry-forward,
  finalization, reopening with a mandatory audited reason, and draft refresh
  after finalization/reopening.
- Wired the monthly summary and finalize/reopen controls into
  `LocalOperationsScreen`, with English/Arabic labels.
- Updated the v3/v4 migration tests to rewind the schema to a real v5 shape so
  the new v6 migration is exercised.
- Added an offline-session path: only when a saved token exists, the app caches
  the last server-verified profile in `StorageService`, reuses it if the server
  is unreachable, and marks the session with `isOfflineSession`. A reachable
  server refreshes the cache; a 401 clears token and profile. Logout clears both.
- Added a global offline banner and an owner-home fallback that keeps local
  operations and master data reachable instead of showing only a network error.
- Added validated local master-data upserts for categories, units, warehouses,
  locations, products, suppliers, and customers, plus a ledger-derived
  `inventoryBalances()` projection. Added the owner `LocalMasterDataScreen`
  (Products / Suppliers / Customers / Setup / Stock) without seeding units,
  categories, conversions, or routes, with English and Arabic labels.
- Added tests for offline startup, cache refresh, 401 sign-out, profile
  round-trip, master-data repository behavior, and the master-data UI.
- Added local purchasing UI and repository listing: multi-line purchase orders,
  ordered/received/remaining quantities, receipt into a selected active
  location, and explicit rejection of over-receipt or an invalid location.
  Fixed order-status calculation to read updated lines inside the transaction,
  so a fully received order now closes instead of remaining partially received.
- Added purchasing repository and widget tests covering partial/complete
  receipt, location balances, over-receipt rollback, and the owner workflow.
- Hardened receipt posting by re-reading order lines and re-checking duplicate
  references and remaining quantities inside the transaction; added regression
  tests for multiple partial receipts, duplicate references, and one-valid/
  one-invalid-line rollback.
- Added ledger-derived `productionReport()` and active-only `wasteReport()`
  queries, then completed the consolidated owner `LocalReportsScreen` with
  Stock, Production, Waste, Purchasing, Sales, and Monthly tabs.
- Monthly reports show recorded expenses, missing-expense indicators, and
  explicit unavailable states for incomplete COGS, monthly result, and profit.
  Sales reports show ordered/shipped/remaining quantities and posted shipment
  revenue. Production scrap is never merged into measured raw-material waste.
- Added report repository and widget tests for empty states, ledger balances,
  scrap-versus-waste separation, reversed-waste exclusion, missing-versus-zero
  expenses, incomplete COGS/profit, shipment summaries, and English/Arabic RTL.

## Account and subscription implementation (2026-11-02)

Implemented in this checkout:

- Added additive SQLite schema v7: `platform_accounts`, `subscription_periods`,
  `platform_entitlements`, `platform_audit_events`, `platform_admin_settings`,
  `owner_accounts`, `applied_entitlements`, and `auth_sessions`, with lookup
  indexes and update/delete immutability triggers. v7 creation is idempotent so
  older downgrade-style migration tests still reopen safely.
- Added a platform-administrator experience: unlock with the pinned signing key
  plus an administrator passphrase, dashboard summary, searchable/filterable
  account list, account details, create, activate, suspend, renew, package
  reissue, subscription history, and administrative audit history.
- Added automatic expiry derived from the inclusive subscription end date. That
  phase shipped with a configurable default that was raised to the owner-approved
  three calendar days on 2026-11-04 (see the continuation section). Expiry is
  evaluated on admin list/details/dashboard loads, on owner startup, and on
  resume; the admin audit records `SUBSCRIPTION_AUTO_EXPIRED` once per period
  revision without a button press.
- Added renewal as a separate period: previous periods remain in history, the
  account returns to active, suspension is cleared only by explicit renewal,
  duplicate date ranges are rejected, and invalid ranges are rejected.
- Added suspension with a mandatory reason and audit record. Suspension is
  distinguishable from date-driven expiry and never deletes factory rows.
- Added signed/encrypted provisioning and entitlement packages: Ed25519 over
  canonical JSON, AES-256-GCM under a separate transfer passphrase, PBKDF2
  password verifiers, account/factory/email binding, issuer pinning, format
  version checks, monotonic revision checks, and replay rejection.
- Added owner first-time provisioning and offline login. Successful provisioning
  creates the local factory profile and owner principal, grants owner
  permissions, records an applied package, and stores a random session token in
  platform secure storage with only its hash in SQLite. Relaunch restores the
  session without asking for the password; logout revokes it.
- Added owner subscription status/gating and renewal/suspension import screens in
  English and Arabic. When the verified state is expired or suspended, the home
  body shows an explanation, subscription dates, last-verified time, and the
  package-import action instead of protected local navigation.
- Added `mobile/test/account_subscription_test.dart` with 42 tests covering the
  policy boundary, account validation, activation, auto-expiry, suspension,
  renewal/history, offline relaunch, stale/replay/tamper/wrong-account/
  wrong-factory/invalid-issuer/invalid-signature rejection, role separation,
  immutable records, and acceptance journeys A–E.

Verification (this environment, 2026-11-02):

- `flutter test test/account_subscription_test.dart` — 42 tests passed.
- `flutter test` — 131 tests passed.
- `flutter analyze` — no issues.
- `git diff --check` — no whitespace errors; Git reported only existing
  LF→CRLF working-copy advisories.
- `flutter build apk --debug --dart-define=ENTITLEMENT_ISSUER_PUBLIC_KEY=<development-key>`
  — exit code 0; produced
  `mobile/build/app/outputs/flutter-apk/app-debug.apk` (231,223,293 bytes). The
  development signing seed was generated outside the repository and is not
  committed.
- No production database and no database-dependent Django command was used.

Known limitations:

- No production issuer-key custody/rotation procedure, no real Android device
  run, and no Google Drive/OAuth relay exist in this environment. The transfer
  is manual by design; offline devices do not receive remote updates until a
  package is imported.
- At that point the older business repositories did not yet enforce actor/
  permission checks on every method; the 2026-11-04 continuation closed that gap
  at the data boundary.
- No approved read-only post-suspension policy beyond the status screen exists.
  The implementation blocks protected navigation and preserves all data; it does
  not invent selective read-only access.
- Expense, purchasing, production, and other existing modules were not rewritten.

## Security, identity, catalog, and backup continuation (2026-11-04)

Implemented in this checkout:

- Changed the approved offline grace to exactly three calendar days
  (`SubscriptionPolicy.defaultOfflineGraceDays = 3` and
  `EntitlementConfig.offlineGraceDays` default `3`). Grace remains a stateless
  daily derivation from the stored inclusive end date, so relaunch, failed
  import, or a device-clock change cannot restart it; suspension still takes
  precedence and a newer verified renewal restores access. The subscription
  card and both localization maps show the grace state and remaining days.
- Added repository-boundary authorization in `local_authorization.dart` and
  `local_permissions.dart`. Every public method of the local business,
  inventory, finance, customer-catalog, identity, and backup services resolves
  an actor (explicit, interactive holder, or test-only fallback) and checks the
  required grant. Missing context, an unknown/inactive principal, a principal
  from another factory, or a missing grant is rejected. The owner holds the
  `owner.full_access` wildcard; employees receive granular codes only; customers
  receive only `catalog.view`.
- Extended, rather than replaced, `local_principals`/`permission_grants` and
  added schema v8 with `local_credentials`, `local_invitations`, and
  `local_login_attempts`. `LocalIdentityService` issues single-use 24-hour
  revocable invitations with an explicit permission list, rejects escalation to
  the owner wildcard, identity administration, or platform authority, writes a
  PBKDF2 verifier and grants atomically, records audit events, and throttles
  local login to five failures per subject per rolling ten minutes.
- Added `LocalCustomerCatalogRepository` and `PublishedCatalogItem`, which
  expose only `published = 1 AND active = 1` products and only the
  customer-safe fields (id, SKU, name, category, base unit, published price).
  No ordering, cart, quotation, checkout, delivery, or payment feature was
  added.
- Added `LocalBackupService`, a versioned encrypted backup/restore format. The
  allow-listed relational payload is sealed with AES-256-GCM/PBKDF2; credentials,
  invitations, login attempts, sessions, platform/owner account tables,
  subscription/entitlement tables, and sync tables are excluded. Restore reads
  the header, checks format/schema version and factory identity, and decrypts
  before writing; the replace then runs in one transaction with immutability
  triggers dropped and recreated. Failure rolls back, and the current database
  is unchanged. Local sign-in credentials are cleared by restore because they
  are deliberately not backed up.
- Added issuer rotation overlap through
  `ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS`: the owner build accepts packages
  signed by the current or configured previous pinned key, while administrator
  unlock still requires the seed for the current key.
- Replaced the Android release debug-signing fallback: `android/app/build.gradle.kts`
  reads `android/key.properties` only when present and leaves the release build
  unsigned otherwise. `key.properties`, `*.keystore`, and `*.jks` remain
  ignored.
- Added `mobile/test/local_security_test.dart` covering direct-call
  authorization, granular employee and customer denials, cross-factory and
  inactive principals, invitation lifecycle and escalation, login throttling,
  catalog-field isolation, the encrypted backup contract, secret exclusion,
  successful restore, corrupt/wrong-passphrase/unsupported/wrong-factory cases,
  explicit cross-factory confirmation, interrupted-restore rollback, credential
  clearing, unique file naming, permission denial, and issuer rotation.
- Added a 12-test three-day grace group to
  `mobile/test/account_subscription_test.dart`.

## Final offline completion (2026-11-05)

Completed in this checkout:

- **Owner team UI.** `OwnerTeamScreen` manages local employee/customer accounts,
  permissions, activation/deactivation, invitation creation, and revocation via
  `LocalIdentityService` (`principals()`, `setPrincipalActive()`,
  `updatePrincipalPermissions()`). Escalation and owner-account mutation are
  rejected by the service, not only hidden by the UI.
- **Local employee flow.** `LocalAccountLoginScreen` signs employees in against
  SQLite; `EmployeeLocalHomeScreen` and `EmployeeLocalOrderScreen` expose
  production orders and guarded progress/result/material/waste/receipt/
  completion actions.
- **Local customer flow.** `CustomerCatalogScreen` shows only published/active
  products, published prices, and the approved factory contact projection. No
  excluded customer feature was added.
- **Backup UI.** `OwnerBackupScreen` creates encrypted backups with a passphrase,
  stores uniquely named local `.mfb` files, lists/selects/imports them, validates
  before restore, requires explicit confirmation, and reports success/failure.
  A local copy is always kept even when Drive upload is selected.
- **Drive file workflow.** Google Identity Services `AuthorizationClient`
  authorization through a local Flutter plugin, Drive v3 `drive.file`
  list/upload/download/delete, SHA-256 verification, one bounded 401 recovery,
  and honest errors are implemented behind injectable adapters and tested with
  mocks/fakes. It is not real-time database synchronization and no success is
  claimed without a live test.

Remaining steps (honest status):

1. Supply a Google Cloud project, enabled Drive API, Android OAuth client bound
   to the release package name and SHA-1, an OAuth consent screen with
   `drive.file` and authorized test accounts, then build with
   `GOOGLE_DRIVE_ENABLED=true` and run the live background silent-token,
   upload/list/download/restore, and disconnect test on a real device. No
   redirect URI, Web client, or refresh token is required. The default build
   intentionally reports Drive as not configured.
2. Verify the completed Android Storage Access Framework `.mfb` transfer
   (export/import, 2026-11-06) on real hardware: the fake-adapter unit tests
   pass, but no device is connected and the emulator lacks the hypervisor
   driver, so the real system picker has not been exercised here.
3. Supply production signing-key custody/recovery/rotation material outside the
   repository, generate the production keystore, and run a real two-device
   provisioning/renewal/suspension acceptance test. The release build remains
   unsigned without `android/key.properties`.
4. Implement an approved product/line BOM and route configuration workflow with
   owner-supplied quantities. Do not infer the fiber route or BOM quantities.
5. Add a purchasing receipt correction/reversal UI and finalized-period control
   parity across every local screen.
6. Decide the financial treatment of sellable/recyclable leftovers before
   implementing it.
7. Decide any post-suspension read-only policy; the current implementation
   blocks protected navigation and preserves data.
8. Retire or clearly demote the preserved legacy HTTP login/screens after
   device acceptance. Ordinary local factory operations no longer require them.
9. Reconcile remaining documentation wording that describes the old API-first
   client as current behavior.

No Django runtime, production database, or original-project file was accessed
for this audit or implementation.
