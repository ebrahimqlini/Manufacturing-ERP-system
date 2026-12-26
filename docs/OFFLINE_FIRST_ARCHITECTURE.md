# Offline-First Factory Application: Architecture and Delivery Plan

## Baseline and preservation

- Source of truth: `G:\Back_end Python\Django_Projects\Manufacturing ERP system`
- Source branch and HEAD at copy time: `main`, `cc65df66790300caf845ea8a8d4042ede65d4355`
- Source worktree at copy time: 87 modified tracked paths, 17 untracked paths, no staged changes.
- Independent working copy: `G:\Back_end Python\Django_Projects\Manufacturing ERP system Offline First`
- Copy verification: Robocopy copied 6,579 directories and 13,555 files (3.205 GiB), with no failures. The copy contains `.git`, ignored local configuration, the existing virtual environment, build output, and untracked work. Its branch, HEAD, and Git status matched the source immediately after copying.
- All work for this architecture is restricted to the independent copy. The source checkout is not a work directory.

## Existing implementation inventory

The Django project is a mature server-backed ERP, not a local-first application. Its models, services, APIs, permissions, migrations, tests, and decision records are the reference for established factory behavior. The Flutter app is an authenticated API client with Arabic/English UI and owner, employee, and customer routes. It currently has no local business database, durable offline mutation journal, or Drive client.

Reusable Django behavior includes:

- Shared catalog, product-specific unit conversions, and append-only stock ledger; shortages and negative stock are rejected by domain services.
- Configurable BOMs and routings, production-order snapshots, partial material issues, production progress/results, waste evidence, and finished-goods receipts.
- Purchase receipts with posting-time LPC snapshots; customer orders and shipments with historical direct-material COGS snapshots.
- Costing and monthly management-profit periods, explicit missing-data states, audited reversals, finalization/reopen workflows, period locks, and loss carry-forward.
- Server-derived owner, operational employee, and customer authorization. API permissions and domain-service checks are authoritative today; client-side navigation alone is not equivalent.

The port must treat Django models, service functions, migration history, decisions, and PostgreSQL tests as specifications. It must not recreate PostgreSQL-only row/advisory locks or triggers in SQLite by name and claim equivalent cross-device behavior.

## Target application

One Flutter application contains four experiences:

1. **Owner** — full local factory operations, profile, catalog publication, staff invitations/permissions, reports, backup, synchronization, recovery, and subscription status.
2. **Employee** — only explicitly granted local modules/actions; permission checks belong in the local service/data boundary as well as navigation.
3. **Customer** — a separate public catalog cache and published factory contact details only. Customer data never includes the operational database or its key.
4. **Platform administrator** — no public role choice and no embedded privileged credential. In a no-server deployment this is an offline entitlement-signing authority, not a remotely connected service that can search all devices.

### Hard limits of a no-server design

- A local role or permission can be altered by someone controlling/rooting the device or modifying its database/application. Device-local checks reduce accidental exposure but cannot provide server-grade enforcement.
- A device that is offline cannot receive immediate permission revocation. A previously downloaded decryption key/data cannot be recalled remotely.
- Google Drive OAuth authenticates access to Drive; it does not establish factory membership or make a device a trusted authority.
- A manually signed entitlement can authenticate an activation record, but without a trusted clock, secure hardware attestation, and online authority, local trial expiry and subscription enforcement cannot be made fully tamper-proof. The device-clock rollback vector is now mitigated by the persisted observation floor (`SubscriptionClockIntegrity`), but reinstall, application patching, application-data clearing, or a rooted device remain possible; see the clock-integrity section below.
- Without a server, platform administration cannot query subscription records across factories. Owners must export an activation request and deliver it to Ibrahim through an agreed out-of-band channel; after independently verifying payment, an external signing tool produces a signed entitlement for the owner to import. The signing key must be generated and held outside this repository and APK. A signed entitlement's public verification key may be pinned in the app. No production signing key or payment instructions are provisioned by this design.
- Without an atomic compare-and-swap Drive update or trusted coordinator, a read-version-then-upload sequence has a race. Owner/employee coordination reduces but does not eliminate concurrent writes. Conflicting artifacts and pending journals must be retained for explicit recovery; the app must never claim conflict-free, real-time synchronization.

These are architectural limitations, not implementation details that can be solved by hiding a button or adding another local role.

## Local persistence mapping

SQLite is the device's operational store. It is not a replacement central database. Django migrations are historical evidence and are not directly replayed as Flutter migrations.

| Django domain / entities | Local persistence boundary | Invariants to preserve |
|---|---|---|
| `core.FactoryProfile`, `core.EmployeeProfile` | `factory_profile`, `employee_profiles` | One factory profile; no payroll fields; owner-only editing. |
| Django users/groups/permissions, `invitations` | `local_principals`, `role_grants`, `permission_grants`, `employee_invitations` | No role self-elevation; invitation validation; deny by default. Offline revocation limitation is visible. |
| `catalog.ProductCategory`, `UnitOfMeasure`, `Product`, `ProductUnitConversion` | `product_categories`, `units`, `products`, `product_unit_conversions` | Stable identifiers, unique SKU, exact conversions, published catalog allow-list separate from private rows. |
| `inventory.Warehouse`, `StorageLocation`, `StockMovement`, ledger entries | `warehouses`, `storage_locations`, `stock_movements`, `stock_ledger_entries` | Append-only postings, unique idempotency/source keys, atomic transfers/reversals, no negative stock. |
| `manufacturing` BOMs, routings, orders, requirements, operations, progress, results, waste/reviews, receipts | Separate normalized tables under a manufacturing repository | Preserve snapshots, stable submission keys, caps, usable-leftover distinction, evidence and reversal links. |
| `purchasing.Supplier`, purchase orders/lines/receipts | Separate normalized purchasing tables | Partial receipts, immutable posting snapshots, LPC updated only by successfully posted genuine receipts. |
| `sales.Customer`, delivery locations, sales orders/lines, shipments/lines | Separate sales tables plus a customer-safe catalog projection | Customer isolation, destination snapshots, no duplicate shipments, sales-price snapshots. |
| `costing.RawMaterialPrice`, costing periods/entries, waste evidence | Separate costing tables | Last Purchase Cost; persisted direct-material costs; exact precision; costing period controls. |
| `costing.MonthlyExpense`, profit periods, COGS lines, loss history | Separate profit tables | Water absent; tax is a separately entered amount (zero is distinct from missing); expense/scrap deducted once; loss carry-forward and period integrity. |
| Reports and dashboard projections | Derived local queries/services | No independent shadow totals; match the persisted source rows and approved report rules. |
| Cross-cutting offline state | `sync_journal`, `sync_state`, `audit_events`, migration metadata | Durable local writes, stable operation IDs, retry idempotency, base-version tracking, retained conflicts. |

### Storage representation

- Money, rates, and quantities must never use SQLite `REAL` or Dart `double`. Store canonical decimal strings (or checked scaled integers only where a fixed scale is formally invariant) and perform calculations using decimal arithmetic with explicit rounding.
- Business dates use `YYYY-MM-DD`. Instants use UTC ISO-8601 with an explicit `Z`; user-facing month/day boundaries use the configured factory timezone.
- IDs retain an origin namespace and stable business identifier so two devices cannot collide by allocating the same local integer primary key.
- Every posted transaction is a single SQLite transaction including its ledger entries, audit data, and sync-journal record.
- Schema migrations are ordered, versioned, transactional where SQLite permits, and recorded in `PRAGMA user_version`. Before a schema migration, retain a recoverable encrypted backup. On any migration or integrity-check failure, keep the old database and present recovery; never recreate/empty it automatically.
- A durable sync operation has an immutable operation UUID, entity/source identity, payload/schema version, origin device, baseline remote revision, state, and error/retry metadata. The journal and local business mutation commit atomically.

## Google Drive design and verified constraints

### File separation

- Private factory artifact: one versioned encrypted operational snapshot (with schema/version metadata) and a separate export of pending operation sets when conflict recovery requires it.
- Published customer catalog: a distinct customer-safe artifact containing only explicitly approved product fields, factory public contact details, catalog version, and publication timestamp. Never include the private database or its key.
- Recovery artifacts: keep exactly one current encrypted snapshot locally and in Drive, and never remove the existing valid cloud copy until a replacement upload passes SHA-256 verification. Retention is bounded by the owner's Drive quota; upload success is not a backup-restoration test.

### Authorization and key handling

- Start with Google's least-privilege `drive.file` scope, which limits access to files created by or explicitly opened with the app. The owner and each employee must authenticate to Google and be explicitly granted access to the private file; customer access is to the separately published catalog only.
- An OAuth consent screen, Google Cloud project, enabled Drive API, and Android OAuth client configuration (package name/signing certificate fingerprints) are deployment prerequisites. No such project/client configuration is present in this source copy. Verification/review requirements depend on the final scopes and audience and must be confirmed in the owning Google Cloud project.
- Do not embed service-account keys, OAuth client secrets, refresh tokens, Drive tokens, the Backup Password, or the plain backup DEK. Portable envelope v2 stores only a random salt and an authenticated wrapped DEK; the KEK is re-derived from the separately delivered Backup Password. Derived DEK/KEK/salt may be cached in platform secure storage for unattended snapshots, but the password itself is never persisted. Never place a plain dataset key beside the ciphertext in Drive.
- A customer catalog can be read without Drive OAuth only if the owner explicitly publishes/shares it using a supported public-link arrangement and verifies that sharing setting. Otherwise, customers need an authorized download mechanism, which this no-server design does not supply.

### Implemented encrypted-backup file flow (updated 2026-11-30)

The implemented Drive capability is deliberately narrower than synchronization.
Earlier device-bound backup wording is superseded by the portable envelope v2
described below:

- `GoogleDriveAuthGateway` uses Google Identity Services `AuthorizationClient`
  through the local `drive_auth_android` Flutter plugin. Silent authorization
  uses `applicationContext` and holds no token in this app; a resolution
  requirement becomes `AUTH_REQUIRED` with no UI in the background. Interactive
  consent only starts from the attached foreground Activity. A 401 clears the
  rejected token once and retries silently. Explicit disconnect calls
  `revokeAccess()`, revoking all app scopes and clearing cached tokens.
- `GoogleDriveApi` uses the least-privilege `drive.file` scope and implements
  list, multipart upload, media download, and delete in a dedicated app folder.
  It verifies SHA-256 on upload and download and maps 401/403/404/429/5xx/network
  failures to honest error codes. It never uploads the raw SQLite database.
- `DriveBackupService` orchestrates the already-encrypted `.mfb` document. A
  successful upload is reported only after a checksum match, and the old Drive
  file is deleted only afterwards. Consent and disconnect are started from one
  owner-only settings row, not from the backup screen; Drive is gated by
  `GOOGLE_DRIVE_ENABLED` (default false) and reports "not configured" honestly
  without it. No refresh token, client secret, custom URI scheme, code exchange,
  or backend is involved. Exactly one current cloud copy is retained: the old
  file is deleted only after the replacement passes the Drive-reported SHA-256
  comparison.
- Portable backup v2: the relational payload is sealed with a random DEK under
  AES-256-GCM; the DEK is wrapped under a KEK derived from a dedicated Backup
  Password via PBKDF2-HMAC-SHA256 and a random salt. Salt, nonces, algorithm
  identifiers, iteration count, wrapped DEK, and tags are in the envelope. A
  second device needs only the file plus that password. `BackupKeyService`
  caches derived material only for unattended local snapshots; password changes
  rewrap the same DEK and force republication. Legacy v1 files carry no portable
  material and are explicitly labelled non-portable.
- `DriveRestoreService` lists the current cloud backup, downloads it to a
  non-`.mfb` temporary file with checksum verification, inspects envelope shape
  and factory identity before prompting, validates/decrypts with the Backup
  Password before any write, requires explicit replace confirmation, adopts the
  portable key material, runs the existing transactional restore, and cleans the
  temporary file in `finally`. Any failure leaves the database unchanged.
- `AutoSyncScheduler` requests a WorkManager one-off task after every journaled
  business event and registers the scheduled snapshot every 24 hours with no
  network constraint. `AutoSyncService` reads all tables in one SQLite read
  transaction, always writes the canonical encrypted `.mfb` snapshot locally
  first, then attempts the optional Drive upload only when configured and
  connected. A Drive failure is reported as `ERROR`, never as success: pending
  journal rows stay `PENDING`. An `authRequired` failure records
  `last_error = 'authRequired'` and does **not** queue a 15-minute retry; other
  transient failures get one deferred retry on any network (Wi-Fi or mobile
  data). The previous verified remote file is retained until a replacement
  passes checksum verification.
- This is one-device snapshot sync, not a merge protocol, not conflict-free
  multi-device replication, and not a central server. Local backup/restore still
  never depends on Drive.

### User-facing `.mfb` file transfer via the Storage Access Framework (2026-11-06)

- `LocalBackupStorage` keeps the canonical, never-overwritten encrypted copies
  in the app's private documents `backups/` directory.
- `MainActivity` exposes the `paperfactory/backup_saf` MethodChannel: exports
  open the system "Save to" picker (`ACTION_CREATE_DOCUMENT`), imports open the
  system document picker (`ACTION_OPEN_DOCUMENT`).
- The destination is always user-selected; the platform picker itself asks for
  confirmation before an existing file may be replaced, so the app never
  overwrites anything silently. A cancelled picker returns `null` and the UI
  reports an honest cancellation while keeping the local copy untouched.
- The channel carries only the encrypted backup text. Plaintext database files,
  passphrases, private keys, refresh tokens, and sessions never flow through
  it. Validation (format, version, factory identity, integrity, passphrase)
  and the restore confirmation remain in the existing `LocalBackupService`
  pipeline.
- `BackupTransferService` + `BackupTransferAdapter` keep this logic testable
  without a device; `UnavailableBackupTransferAdapter` reports unavailability
  honestly on platforms without the channel rather than faking success.

### Conflict detection and recovery

1. Read the remote file's ID, `version`/head revision metadata, checksum where available, and local baseline.
2. If the remote baseline differs before sync, do not apply a stale upload. Download/decrypt/validate/stage the remote data and compare it with local pending operations.
3. Apply remote state only in a local transaction after schema, identity, integrity, and idempotency checks. Preserve pending local operations.
4. Upload via resumable transfer for larger/interrupted mobile uploads. Re-read remote metadata after upload. If the file changed unexpectedly or the outcome is uncertain, preserve both candidate artifacts and require explicit recovery; do not retry an unconditional overwrite.
5. Keep versioned recovery checkpoints and provide explicit restore/export choices.

Google's Drive v3 `files.update` reference exposes file metadata/content update and revision information, but does not document an atomic expected-revision/compare-and-swap update parameter. `version` and `headRevisionId` are useful detection signals, not an atomic lock. Thus this protocol detects many conflicts but cannot prove that a concurrent change cannot race between the check and upload. A single-writer/handoff workflow is the safest operational policy until a trusted coordinator or documented conditional update is available.

Google's published Drive limits at design time include 1,000,000 quota units/project/minute, 325,000 quota units/user/project/minute, and a 1 TB/project/day egress quota; method costs vary (for example `files.get` 5, `files.list` 100, download 200, update 50 units). Google also documents a 400,000,000 quota-unit daily billing threshold under its current model. These limits and billing terms may change; they are not a guarantee of free, unlimited storage or availability. Each user's own Drive storage quota applies.

Sources: [Drive upload types](https://developers.google.com/drive/api/guides/manage-uploads), [Drive API limits](https://developers.google.com/drive/api/guides/limits), [Drive OAuth scopes](https://developers.google.com/drive/api/guides/api-specific-auth), [files.update](https://developers.google.com/drive/api/reference/rest/v3/files/update).

## Subscription and administrator protocol

- The trial duration is exactly 14 days from first activation on a device/factory binding. Persist start and expiry instants plus an append-only subscription history; restarting the app does not reset them.
- A payment reference or screenshot is a review claim, never an activation. The owner exports a subscription request. Ibrahim verifies payment independently and produces a signed entitlement out of band. The app verifies the signature against a pinned public key before appending activation history.
- The private signing key is not in this project, mobile app, or Drive. Provisioning, backup, rotation, and loss/revocation procedures for that key must be controlled separately.
- Offline enforcement can preserve local data and provide read-only subscription/recovery access after expiry. Clock rollback is now defended by a persisted, monotonic observation floor in the platform secure store (`SubscriptionClockIntegrity`), and backward jumps beyond a tolerance are flagged and audited. The floor itself is not hardware-backed and lives on the same device, so reinstall, a rooted OS, application patching, or clearing the application data still cannot be reliably detected without a trusted service or hardware root.
- Payment amount, recipient telephone, wallet number, and legal tax rates are deliberately not invented. They require owner/platform configuration before release.

### Implemented provisioning and entitlement exchange (2026-11-02)

The implementation uses **Option B: manually exchanged signed and encrypted packages**. There is no server, Drive relay, OAuth client, or simulated synchronization in the account/subscription path.

1. **Chosen mechanism.** The platform administrator creates an owner account on a separate administrator device, then exports a package; the owner imports it on the factory device. Renewal and suspension use the same package channel.
2. **Why it works without a paid backend.** Both devices only need local SQLite and secure storage. The package is ordinary text that can be delivered through any existing channel the owner and administrator already use (for example messaging or file transfer).
3. **Stored on the administrator device.** Platform accounts, subscription periods, issued-entitlement history, audit events, and the administrator credential verifier live in SQLite. The Ed25519 signing seed lives only in platform secure storage and is never written to SQLite, logs, audit rows, or packages.
4. **Transferred to the customer device.** A versioned `PEERP1.` text package containing a signed entitlement payload (account, factory, owner, dates, status, revision, kind, issuer) and, for first activation only, a PBKDF2 password verifier. The package is encrypted with AES-256-GCM under a transfer passphrase delivered separately.
5. **How the customer device verifies authenticity.** The build pins the issuer public key (`ENTITLEMENT_ISSUER_PUBLIC_KEY`). The device verifies the canonical-JSON Ed25519 signature, the issuer ID, the package format/version, account/factory/email binding, revision monotonicity, and package replay before applying anything. A missing pinned key makes both administration and import refuse to operate.
6. **How renewals reach the device.** The administrator records a new subscription period and issues a new package with a higher revision. The owner imports it from the subscription screen; access is restored only after successful verification.
7. **How expiration reaches the device.** Expiration is derived from the last verified inclusive end date plus the owner-approved offline grace of exactly 3 calendar days (build-configurable through `SUBSCRIPTION_OFFLINE_GRACE_DAYS`, default 3). It does not need a button, an administrator connection, or a background server. The end date itself and the three following calendar days are protected; the fourth day is expired. Suspension always takes precedence over the grace window.
8. **When the customer remains offline.** The device keeps the last verified entitlement and enforces its dates locally on launch/resume. No remote suspension or renewal is claimed to have arrived until a valid package is actually imported.
9. **When the customer never reconnects.** The device eventually reports the subscription expired and blocks protected screens, while preserving all factory rows, employees, inventory, reports, and history. There is no deletion path for expired/suspended accounts.
10. **Security limits that remain.** A device owner who controls the OS or application files can tamper with local data, roll back the clock, patch the APK, or reuse an old backup. The design prevents ordinary account/subscription forgery and package replay, but cannot provide server-grade revocation or trusted-time enforcement without a trusted online authority or hardware root.

### Final closure corrections (2026-11-06)

- **Customer exemption.** A customer has no factory subscription, payment, or internal-factory relationship. Customer navigation no longer consults the factory subscription gate, and `LocalCustomerCatalogRepository` uses `LocalAuthorizationService.requireCustomerPublicAccess()`, which keeps the principal/permission/factory checks but deliberately skips the subscription lock. Published catalog items, published prices, and public factory information therefore remain available while the factory subscription is expired, in grace, suspended, or renewed. Owner and employee protection is unchanged.
- **Employee fail-closed default.** Owner-device subscription data remains the local source of truth for the owner and employees on that device. Employee screens use `FactorySubscriptionAccess.isLockedForEmployee()`, which returns locked when the device has no verifiable factory entitlement record instead of assuming the factory is active.
- **Multi-device employee enforcement remains BLOCKED.** The Django project has no subscription model, subscription endpoint, or central subscription authority; `.py` sources contain no subscription/entitlement implementation. `core.FactoryProfile` is a single-factory row, API permissions only check Django role membership, and the documented provisioning protocol is a manually transferred offline signed package with no server, Drive relay, or synchronization in the account/subscription path. A separate employee phone therefore cannot learn the owner's current suspension/renewal state from the existing backend. Resolving this requires new infrastructure: a trusted, always-online subscription authority (or a server-side verifier of the signed packages) with factory-scoped employee enrollment, authenticated protected endpoints that consult the server on every request, package submission/rotation handling, and deployment/hosting ownership. Until that explicit decision is made, multi-device employee enforcement is not claimed and must not be treated as released.
- **Disconnected-device limit.** A device that never receives a newer signed suspension package cannot learn about that suspension locally. Expiry and the inclusive three-day grace are still derived from the last verified end date with the guarded clock; renewal restores access only after a valid package is imported. This is an unavoidable limit of the no-server design, not a substitute for server authority.

### Implemented security and data-boundary controls (2026-11-04)

- **Three-day grace.** `SubscriptionPolicy.defaultOfflineGraceDays` and `EntitlementConfig.offlineGraceDays` are both `3`. Grace is a stateless daily derivation from the stored end date, so a relaunch, a failed import, or a device-clock change cannot restart or extend it. A verified suspension overrides grace immediately; a newer valid renewal restores access and appends a new period without deleting earlier periods.
- **Clock-integrity guard.** `SubscriptionClockIntegrity` (see its own section below) persists a monotonic observation floor in the platform secure store, and every guarded subscription evaluation uses `max(wall clock, floor)` as "now". A wall-clock rollback beyond a six-hour tolerance is flagged as suspected manipulation, opens one audit episode (`SUBSCRIPTION_CLOCK_BACKWARD`), and can no longer extend access: expiry is computed from the floor, so rewinding into the paid period or the grace window buys nothing back. The guard never grants time; only a newer verified package can extend a subscription.
- **Repository authorization.** Every public method of the local business, inventory, finance, customer-catalog, identity, and backup services resolves an actor and checks granular permission grants at the data boundary. There is no permissive default: an unresolved actor is rejected. The owner principal holds `owner.full_access`; employees receive only assignable granular codes; customers receive only `catalog.view`. A principal whose `factory_id` differs from the provisioned `factory_profile.factory_id` is rejected.
- **Local identity.** Schema v8 adds `local_credentials`, `local_invitations`, and `local_login_attempts`. Invitations are single-use, expire after exactly 24 hours, are revocable, and carry an explicit permission list that cannot include the owner wildcard or identity administration. Passwords use the existing PBKDF2-HMAC-SHA256 verifier. Login is throttled to five failures per subject per rolling ten minutes. These controls are device-local; they do not resist an owner who can modify the APK or database.
- **Customer catalog.** `LocalCustomerCatalogRepository` returns only `published = 1` and `active = 1` products through a `PublishedCatalogItem` projection with no cost, stock, supplier, employee, or internal-note fields. Customer sessions cannot call the internal master-data, inventory, production, finance, or report methods.
- **Encrypted backup/restore.** `LocalBackupService` exports an allow-listed relational payload in portable envelope v2: AES-256-GCM under a random DEK, with that DEK wrapped under a KEK derived from the dedicated Backup Password (PBKDF2-HMAC-SHA256, random salt). Format/version/factory/schema metadata are explicit; credentials, invitations, login attempts, sessions, platform/owner account tables, subscription tables, and sync tables are excluded. Restore inspects the envelope before prompting, validates header/version/factory and decrypts before touching the database, then replaces rows children-first/parents-first in one transaction with immutability triggers temporarily dropped and recreated. Failure rolls back and leaves current data unchanged. Legacy v1 device-bound files are explicitly non-portable.
- **Issuer rotation.** The owner build can pin an additional previous issuer key through `ENTITLEMENT_ISSUER_PUBLIC_KEY_PREVIOUS`; packages signed by either pinned key are accepted during a planned rotation, and the previous key is ignored when not configured. No private seed is ever compiled into the app. Generation, custody, two-person recovery, rotation, and compromise handling are documented in [docs/SIGNING_KEY_CUSTODY.md](docs/SIGNING_KEY_CUSTODY.md) without any secret material.
- **Release signing.** The Android release build reads `android/key.properties` only when present; without it the release build is unsigned instead of silently using the debug key. `key.properties`, `*.keystore`, and `*.jks` are ignored by Git. HTTPS remains the platform default for release builds, and Android app backups are disabled.

### Implemented clock-integrity guard (2026-11-06)

`mobile/lib/services/subscription_clock_integrity.dart` treats the device wall
clock as **plausible evidence, not trusted fact**, without claiming any
tamper-proof local time:

- **Monotonic observation floor.** `observe()` records the highest wall-clock
  instant ever seen on the device under the secure-store key
  `subscription_clock_integrity_v1` — outside SQLite, outside backups, outside
  any exported or restored payload. A guarded evaluation never uses a "now"
  earlier than that floor, so rolling the clock back cannot extend a
  subscription or the three grace days. Small backward corrections within a
  six-hour tolerance are absorbed silently; larger backward jumps open a
  suspicion episode.
- **Episode accounting.** Each new suspicion episode increments a persisted
  counter and writes one `SUBSCRIPTION_CLOCK_BACKWARD` owner audit row with the
  observed wall clock, the floor, the effective "now", and the count. The
  episode closes on the first honest observation afterwards, so a repeated
  manipulation is counted separately while one long suspected stretch is
  counted once.
- **Verified-package evidence.** A verified entitlement package's signed
  `issued_at` is trusted as evidence only when it is plausible against the
  clock (≤ now + 48 hours). Implausible future stamps are counted and ignored;
  they never move time. Evidence never advances "now" by itself — rollback
  protection rests on the floor, and access extensions come only from newer
  verified packages.
- **UI.** `OwnerSession` carries `clockBackwardSuspected`, and
  `SubscriptionStatusCard` shows a localized note
  (`subscriptionClockSuspected`, English and Arabic) when a rewind was
  detected. It is a display-only flag: it never changes access decisions.
- **Residual limits (explicit, not claimed away).** The floor lives on the same
  device, in the secure store. Clearing application data clears the floor
  together with all factory data and requires the administrator to re-issue
  provisioning — an external reconstruction, not silently extended access.
  There is no hardware clock source and no trusted online time authority, so
  no tamper-proof-time claim is made; see the limitation statements above.

## Authentication and permissions

- Keep roles bound to authenticated identity or verified invitation; a selection on onboarding is not authorization.
- Local services enforce explicit owner/employee/customer permissions and return no private repository handles to customer screens.
- Customer self-registration remains limited to the public catalog/contact workflow. Customers do not receive operational files, keys, stock quantities, suppliers, manufacturing, expenses, or financial data.
- Google/Facebook sign-in are not implemented or configured in the current app. Adding them requires provider project/client configuration and still does not establish factory membership by itself.
- Local permission changes take effect on that device immediately. A remote device can only learn revocation after synchronization; already-downloaded plaintext/key access cannot be recalled offline.

## File-level implementation sequence

1. **Foundation and migration safety**
   - Add Flutter SQLite abstraction, schema migrations, exact decimal conventions, device identity, encrypted backup/export primitives, and tests for upgrade/rollback/corrupt DB handling.
   - Add normalized local repositories and transactional service ports in dependency order: catalog/UOM, stock ledger, purchasing/LPC, manufacturing, sales/shipments, costing/profit.
2. **Identity and role enforcement**
   - Add local principals, owner provisioning, signed employee invitations, explicit permission grants, customer isolation, and platform-admin entitlement verification.
   - Wire guards into service/repository operations and role navigation; test bypass attempts, not only hidden UI.
3. **Offline workflows**
   - Replace API-only screen dependencies with local repositories; journal all accepted writes atomically; preserve current visual design and localization.
   - Make current owner, employee, and customer screens work with no Django process.
4. **Drive backup/sync and catalog**
   - Add OAuth/Drive adapter behind an interface, private encrypted snapshot exchange, conservative conflict preservation, backup/restore, and separately published catalog.
   - Require Google Cloud/OAuth/client configuration and two authorized Drive identities for integration acceptance. Without those, run fake-adapter contract tests only and label live Drive tests blocked.
5. **Trial/subscription**
   - Add device-bound 14-day local trial, payment-verification state, signed-entitlement import/verification, expiry read-only behavior, and limitations/help UI.
   - Never ship a signing private key. Activation integration remains blocked until key custody, payment recipient/configuration, and out-of-band delivery procedures are provisioned.
6. **Verification**
   - Unit/integration tests cover business invariants, SQLite transactions/migrations, role isolation, journal retry/conflicts, backup recovery, trial rules, and the customer-safe catalog.
   - Compare factory calculations against the existing Django/PostgreSQL suite. Exercise Drive and real-device flows only with configured OAuth identities and test artifacts. Preserve all test fixtures outside production.

## Delivery status

The design is still a delivery plan, not a completed offline-first product. The local SQLite schema is at version 8 and includes catalog/location tables, local principals and permissions, an append-only inventory ledger, sync/audit scaffolding, monthly expense/profit-period scaffolding, purchasing, local production/sales document tables, last-purchase-cost history, measured material waste, immutable production-cost snapshots, the v7 platform-account/subscription/entitlement/session/audit tables, and the v8 local credential/invitation/login-attempt tables. The app opens this database at startup and provides local persistence through `Provider`.

The local business repository supports draft/released production orders with explicitly supplied operation snapshots, sequential progress, material issues, measured material waste, production results, finished-goods receipts tied to those results, sales-order confirmation, partial shipments, stock deductions, monthly expenses, shipment-based COGS from persisted cost snapshots, and monthly loss carry-forward. Document and ledger writes share SQLite transactions; quantities and prices are persisted as decimal strings. Expense summaries distinguish absent expense records from confirmed zero and report tax separately. Owner reports read stock, production/scrap, measured waste, purchasing, sales shipments, and monthly results from persisted rows. Water is not an active category under the later owner-approved decision; schema v5 preserves legacy water expense rows in an excluded archive, not in current listings or calculations.

Important boundaries remain: there is no approved BOM/routing source or owner BOM-configuration workflow, so production operation lists must still be supplied from an approved route and the local code does not invent a route. COGS and monthly profit are shown only when local cost, expense, and qualifying-waste inputs are complete; otherwise the reports expose unavailable states and blockers. Receipt-correction UI and finalized-period controls parity across every local screen remain incomplete. Owner provisioning and subscription/session services enforce owner/administrator role separation, and the legacy business repositories now also require an actor/permission guard on every public call.

There are local employee/customer invitation tables, repository-enforced permissions, a customer-safe published catalog projection with approved factory contact details, portable encrypted backup/restore with an owner UI, worker/customer local login throttling, and local employee/customer screens that use SQLite only. The owner team screen manages local accounts, permissions, activation, and invitations. The owner backup screen reports the canonical automatic `.mfb` snapshot, manages the dedicated Backup Password (password and confirmation in one dialog, with a reveal toggle on every field and inline mismatch/short-password feedback), restores the local file, labels legacy v1 files non-portable, and restores the current Drive backup after validation and explicit confirmation; arbitrary path picking was not reintroduced. Google Drive is an encrypted backup-file destination and restore source behind injectable auth/API adapters (Google Identity Services `AuthorizationClient`, `drive.file`, SHA-256 integrity, list/upload/download) with foreground-only consent; it is not real-time database synchronization. `sync_journal`/`sync_state` are driven by `AutoSyncScheduler`/`AutoSyncService`: every journaled event writes a canonical local portable snapshot and optionally uploads the same file to Drive, replacing the previous cloud copy only after checksum verification. Without `GOOGLE_DRIVE_ENABLED` the app still performs local automatic snapshots and Drive reports "not configured" instead of pretending to connect. Owner subscription evaluations are guarded by the persisted clock-integrity floor described above. The preserved legacy API login and legacy employee/customer screens still exist, but ordinary local owner/employee/customer workflows do not require HTTP. A live Drive test and a real device-A/device-B acceptance run remain external actions. See [docs/REQUIREMENTS_TRACEABILITY.md](docs/REQUIREMENTS_TRACEABILITY.md) for audited status and next actions.

No Drive OAuth project or client IDs, Android Google signing-fingerprint registration, customer catalog sharing policy, production entitlement signing-key custody, payment recipient details, or authorized multi-device test accounts are present in the copied repository. The signed-package implementation exists and is tested, but a production issuer key and a device-level acceptance run are still required before claiming a live customer rollout.

## Master completion audit (2026-10-29)

The requirements traceability document records the actual Flutter/SQLite
implementation, test evidence, incomplete requirements, and blocked external
configuration. During the audit, local expense handling was corrected to match
the approved water-removal decision: new water entries are rejected and v5
migrates prior water rows into a preserved but excluded archive. No Django
runtime or production database is required for local workflows; the remaining
API dependencies are documented as incomplete work, not as offline features.
