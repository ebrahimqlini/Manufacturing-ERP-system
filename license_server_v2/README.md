# Manufacturing ERP License Server (v2)

Independent license/subscription authority for the Manufacturing ERP Offline
First application. Phase 2 adds secure platform-admin authentication on top of
the Phase 1 schema and endpoints. Phase 3 adds admin-only factory account and
subscription period management. Phase 3A corrects renewal latest-ID semantics,
status/date consistency, stored-vs-effective status reporting, and
initial subscription write serialization (superseded in Phase 4B by
cross-process SQLite write transactions). Phase 4 adds server-side
licensing: single-use device enrollment tokens, ECDSA P-256 proof-of-possession
device binding, subscription-aware validation, and signed offline leases with
the 3-day grace period and 14-day offline limit. Phase 4B hardens the crypto
(Android-compatible device keys), cross-process write serialization, public
endpoint rate limiting and temporary-record retention.

- Framework: FastAPI (Python 3.12)
- Address: `127.0.0.1:8443`
- Database: its own SQLite file under `data/` (never the factory database)
- Schema: versioned with Alembic (`alembic upgrade head`)
- Lease signing: Ed25519 (`cryptography`), private key on disk and server-only,
  generated only through an explicit CLI command
- Device identity: ECDSA P-256 / `secp256r1` + SHA-256, DER signatures
- Admin auth: Argon2id passwords, hashed opaque sessions, CSRF + Origin checks
- Factory/subscription management: platform-admin only, fully audited
- Licensing: device enrollment, challenge-response proof of possession, signed
  offline leases (server is authoritative only during validation)
- Writes: SQLite `BEGIN IMMEDIATE` transactions; public endpoints are
  database-rate-limited

## Layout

```text
license_server_v2/
├── app/
│   ├── asgi.py                 # Uvicorn entry point
│   ├── main.py                 # application factory, CORS, security headers
│   ├── config.py               # environment-driven settings
│   ├── db.py                   # engine/session + migration-aware startup
│   ├── migrations.py           # programmatic Alembic upgrade
│   ├── models.py               # 12 domain tables
│   ├── schemas.py              # API schemas + factory/subscription/lease validation
│   ├── cli.py                  # local admin bootstrap + key generation (no HTTP)
│   ├── routers/
│   │   ├── health.py
│   │   ├── public_key.py
│   │   ├── devices.py          # Phase 4 device enroll/challenge/validate
│   │   ├── admin_auth.py
│   │   ├── admin_factories.py  # Phase 3 factory administration
│   │   ├── admin_subscriptions.py
│   │   └── admin_devices.py    # Phase 4 enrollment-token/device administration
│   ├── security/
│   │   ├── passwords.py        # Argon2id + password policy
│   │   ├── tokens.py           # opaque tokens, SHA-256 hashing
│   │   └── dependencies.py     # session/admin/role/CSRF/Origin guards
│   └── services/
│       ├── audit.py
│       ├── bootstrap.py
│       ├── rate_limit.py        # login attempt throttling
│       ├── sessions.py
│       ├── subscriptions.py    # period presentation/overlap/renewal helpers
│       ├── devices.py          # ECDSA fingerprints, challenges, cleanup
│       ├── device_rate_limit.py # DB-backed public endpoint counters
│       ├── transactions.py     # BEGIN IMMEDIATE write serialization
│       ├── leases.py           # grace/offline rules, canonical payload, signing
│       └── keys.py             # Ed25519 lease-key load/generate/kid
├── alembic/                    # versioned migrations
│   └── versions/
├── tests/
├── alembic.ini
├── requirements.txt
├── pytest.ini
├── .env.example
├── .gitignore
├── README.md
└── run.ps1
```

## Setup

```powershell
cd "G:\Back_end Python\Django_Projects\Manufacturing ERP system Offline First\license_server_v2"
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
Copy-Item .env.example .env
```

The database is migrated automatically at startup. To migrate manually:

```powershell
.\.venv\Scripts\python.exe -m alembic upgrade head
```

A database created before Alembic (Phase 1 baseline) must be adopted once, not
recreated:

```powershell
.\.venv\Scripts\python.exe -m alembic stamp 0001_initial
.\.venv\Scripts\python.exe -m alembic upgrade head
```

No code path runs `create_all` or drops/recreates the database.

## Create the first admin (local CLI only)

There is no public registration endpoint and no default credential. Run this
on the server machine; the password prompt does not echo:

```powershell
.\.venv\Scripts\python.exe -m app.cli bootstrap-admin
```

Optionally pre-supply the username (`--username owner`); the password is always
prompted. Bootstrap succeeds only while zero admin accounts exist. The password
must be at least 12 characters, contain a letter and a digit, and must not
contain the username. Only the username is printed; passwords and hashes never
are.

## Generate the signing key (local CLI only)

The Ed25519 lease-signing key pair is created by an explicit operator action. It
is never generated by the application at startup, never rotated silently, and
the private key is never served, logged, or accepted as an environment value.

```powershell
# Creates keys/license_signing_private.pem and keys/license_signing_public.pem
.\.venv\Scripts\python.exe -m app.cli generate-signing-key

# Only to rotate a key deliberately; this invalidates previously issued leases.
.\.venv\Scripts\python.exe -m app.cli generate-signing-key --force
```

- Existing files are refused without `--force`; `--force` replaces both files.
- A non-secret `keys/signing_key.json` metadata file records the `key_id`,
  algorithm, fingerprint and creation time. No private material is written
  there.
- On POSIX the private key is restricted to owner read/write (`0600`).
- Generation writes a `signing_key.generated` audit event containing only
  public metadata. Back up the private key securely; losing it means a new key
  and a new `key_id`.
- The `key_id` (`kid`) is `ed25519:` plus the first 32 hex characters of
  SHA-256 over the raw 32-byte public key. It is returned by
  `GET /api/v1/public-key` together with the full SHA-256 fingerprint.
- If both a configured public key and a private key exist, they must match; a
  mismatch makes the public-key endpoint return `503 configured: false`.

## Run

```powershell
.\run.ps1
```

or:

```powershell
.\.venv\Scripts\python.exe -m uvicorn app.asgi:app --host 127.0.0.1 --port 8443
```

## Endpoints

### Public

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/v1/health` | Service status + live database check (`503` when unreachable) |
| GET | `/api/v1/public-key` | Lease-signing (Ed25519) algorithm, `key_id`, SHA-256 fingerprint and public PEM |
| POST | `/api/v1/devices/enroll` | Bind a device public key using a single-use enrollment token |
| POST | `/api/v1/devices/challenges` | Request a single-use proof-of-possession challenge |
| POST | `/api/v1/devices/validate` | Prove possession, re-check eligibility, receive a signed lease |

### Admin authentication

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/admin/auth/login` | Authenticate, set HttpOnly session cookie, return CSRF token |
| GET | `/api/v1/admin/auth/me` | Safe profile of the current admin |
| POST | `/api/v1/admin/auth/logout` | Revoke the current session and clear the cookie |
| POST | `/api/v1/admin/auth/change-password` | Verify current password, hash the new one, revoke other sessions |

### Factory accounts (platform admin only)

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/admin/factories` | Create a factory account |
| GET | `/api/v1/admin/factories` | List accounts (`page`, `page_size`, `status`, `search`) |
| GET | `/api/v1/admin/factories/{factory_id}` | Retrieve one account |
| PATCH | `/api/v1/admin/factories/{factory_id}` | Update permitted fields |
| POST | `/api/v1/admin/factories/{factory_id}/activate` | Set status `active` |
| POST | `/api/v1/admin/factories/{factory_id}/deactivate` | Set status `suspended` |
| DELETE | `/api/v1/admin/factories/{factory_id}` | Delete only when no history exists |
| GET | `/api/v1/admin/factories/{factory_id}/subscriptions` | Subscription history |

### Subscription periods (platform admin only)

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/admin/subscriptions` | Create a period for an existing factory |
| GET | `/api/v1/admin/subscriptions` | List (`factory_account_id`, `status`, pagination) |
| GET | `/api/v1/admin/subscriptions/{subscription_id}` | Retrieve one period |
| POST | `/api/v1/admin/subscriptions/{subscription_id}/renew` | Append a later period |
| POST | `/api/v1/admin/subscriptions/{subscription_id}/cancel` | Cancel a scheduled/active period |

### Device administration (platform admin only)

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/admin/factories/{factory_id}/enrollment-tokens` | Issue a single-use enrollment token (raw token returned once) |
| GET | `/api/v1/admin/factories/{factory_id}/enrollment-tokens` | List tokens with `active`/`used`/`expired`/`revoked` status (no raw token) |
| POST | `/api/v1/admin/enrollment-tokens/{token_id}/revoke` | Revoke an unused token |
| GET | `/api/v1/admin/factories/{factory_id}/devices` | List registered devices with registration/last-validation metadata |
| GET | `/api/v1/admin/factories/{factory_id}/devices/{device_id}` | View one device |
| POST | `/api/v1/admin/factories/{factory_id}/devices/{device_id}/revoke` | Revoke a device (history preserved) |

All admin write requests require the session cookie **and** the `X-CSRF-Token`
header **and** an exact allowed `Origin`/`Referer`. Every admin response is
`Cache-Control: no-store`.

## Factory account lifecycle

- **Username**: trimmed and casefolded, 3–32 characters (`a-z`, `0-9`, `.`,
  `_`, `-`; starts with a letter or digit). Stored normalized, unique in the
  database, and immutable after creation. A create request derives the internal
  `account_code` as `USERNAME.upper()`; it is not exposed by the API.
- **Email**: trimmed and lowercased, format-validated, unique when present.
  Stored in the existing `owner_email` column.
- **Status at creation**: any status already defined by the schema
  (`pending`, `active`, `suspended`, `expired`, `closed`); defaults to
  `pending`.
- **Activation/deactivation**: activate sets `active`; deactivate sets
  `suspended`. Both are audited with the previous and new status.
- **Deletion**: destructive deletion is refused (`409`) as soon as the account
  has any subscription, device, validation or audit history. Because creation
  itself is audited, API-created accounts should always be deactivated rather
  than deleted. A legacy account with no history may still be deleted.
- No owner login, password or factory-owner authentication exists in this
  phase.

## Subscription lifecycle and renewal rules

The existing `subscription_periods` table supports `scheduled`, `active`,
`expired` and `cancelled`. Phase 3 uses those values without inventing new
ones.

- **Creation**: the factory must exist; `ends_on` must be strictly after
  `starts_on`; `max_devices >= 1`. Dates are inclusive: a period ending today
  is still active. When `status` is omitted, it is derived at write time from
  the dates in UTC (`expired` if the end is in the past, `scheduled` if the
  start is in the future, otherwise `active`). When `status` is supplied, it
  must match the date-derived status exactly; contradictory combinations
  (for example `active` before the start or after the end, or `scheduled` for
  a period that already started) are rejected with `400`.
- **Stored vs effective status**: every subscription response includes both
  fields. `status` is the stored write-time/administrative snapshot and may
  remain `active` after `ends_on`; `cancelled` is a terminal administrative
  state. `effective_status` is derived from the inclusive dates as of the
  current UTC date at read time (`cancelled` is preserved). Future licensing
  code must use `effective_status` or the dates directly, never `status`
  alone. The list endpoint's `status` filter still filters the stored snapshot.
- **Overlap**: a new non-cancelled period may not intersect an existing
  non-cancelled period for the same factory (`409`). Cancelled periods remain
  as history but no longer reserve their window.
- **Renewal**: the supplied `subscription_id` must be the latest non-cancelled
  period for that factory. If a newer non-cancelled period exists, the request
  is rejected with `409` naming the latest renewable period; another row is
  never substituted. Cancelled periods cannot be renewed. Expired periods may
  be renewed, but the renewal is never backdated: the earliest allowed start is
  the later of the day after the source's `ends_on` and today (UTC). An
  explicit later `starts_on` is allowed. The new `ends_on` must be after the
  new start. The previous rows are never modified. Plan and device limit
  default to the source period's values unless supplied, and the renewal audit
  records `renewed_from_id` and `previous_ends_on` from that same source.
- **Cancellation**: cancels a period whose effective status is `scheduled` or
  `active` by setting `cancelled`. Dates and plan are preserved. A period that
  is expired by date is historical and cannot be cancelled even if its stored
  status is still `active`; a cancelled period cannot be renewed or cancelled
  again. Suspension is **not** supported because the schema has no `suspended`
  subscription status; cancellation is the supported terminal transition.
- **Concurrency**: subscription create, renew and cancel run inside an explicit
  SQLite `BEGIN IMMEDIATE` write transaction; overlap and latest-period checks
  are repeated after the write lock is acquired. A competing request receives
  `409`, and a SQLite `database is locked` error is translated to `409` rather
  than a generic `500`. The same write transaction is shared with device
  enrollment/validation and factory status changes, so these resources cannot
  interleave half-applied state. See “Write serialization and commit order”.
- **History**: `GET /api/v1/admin/factories/{factory_id}/subscriptions` returns
  periods newest-first, and the list endpoint can filter by factory or stored
  status.
- The three-day grace period and fourteen-day offline lease are **not**
  implemented here. No licenses are signed, no devices are registered and no
  payments are processed in this phase.

## Licensing: enrollment, proof of possession, leases

Phase 4 is the server-side licensing core. It is deliberately **not** a factory
login system: there is no public endpoint that lets a caller claim an account.
The caller proves either possession of a valid single-use enrollment token or
possession of a previously registered device private key.

### Trust model (short version)

1. A platform admin issues a short-lived, single-use enrollment token for one
   factory.
2. The device generates an **ECDSA P-256 (`secp256r1`)** key pair locally
   (Android Keystore in the future Flutter phase) and uploads only its public
   key with that token.
3. The server computes the fingerprint from the canonical public point, stores
   it with a partial global unique index, and never trusts a client-supplied
   device identifier.
4. For each validation the device requests a server challenge and signs it with
   ECDSA P-256 / SHA-256 (DER signature). The server verifies the signature
   against the stored public key.
5. Only then does the server resolve the factory, re-check dates/status/limits,
   and sign a lease with its own **Ed25519** private key.

Device authentication and lease signing deliberately use different algorithms:
ECDSA P-256 is available in Android Keystore on every supported API level,
whereas Ed25519 device keys are not. The two key types are never
interchangeable.

No client-supplied account id, status, expiry, device id or clock is trusted.

### Enrollment tokens

- Created by an authenticated platform admin: `POST
  /api/v1/admin/factories/{factory_id}/enrollment-tokens`. The body may set
  `expires_in_minutes`; otherwise `LICENSE_SERVER_ENROLLMENT_TOKEN_TTL_MINUTES`
  (default 60) applies. The expiry is capped at 24 hours.
- The raw token is 32 random bytes encoded as URL-safe Base64
  (`secrets.token_urlsafe(32)`) and is returned **exactly once**, at creation.
  Only its SHA-256 hash is stored. List/revoke responses never return it.
- A token is bound to one factory, is single-use, and becomes `used` on
  successful enrollment. It can be revoked before use. Status is derived as
  `revoked` → `used` → `expired` → `active`.
- Consumption is a conditional database update
  (`used_at IS NULL AND revoked_at IS NULL AND expires_at > :now`) that must
  affect exactly one row. If a competing writer consumed or revoked it first,
  the request gets `409`/`401` instead of creating a second device.
- Issuance, use, revocation and rejection are audited with token ids and safe
  reasons; the raw token and its hash are never written to audit details.
- Enrollment is allowed for a factory that is `active` and has an `active`,
  `grace`, or `future` subscription. A future subscription may pre-enroll
  devices but cannot validate a lease until its start date. The subscription
  `max_devices` limit is enforced at enrollment.
- Used, revoked and expired tokens are retained for
  `LICENSE_SERVER_ENROLLMENT_TOKEN_RETENTION_DAYS` (default 7) so administrators
  can still see recent history, then deleted opportunistically by the next
  enrollment/challenge request. A valid, unused, unexpired token is never
  deleted by cleanup.

### Device fingerprint and binding

- A device's identity is `sha256:` + the lowercase hex SHA-256 of the
  **canonical uncompressed P-256 public point**
  `0x04 || X || Y` (65 bytes). Only ECDSA P-256 / `secp256r1` public keys are
  accepted; wrong curves, non-EC keys, private keys, malformed PEM and points
  that are not on P-256 are rejected with `400 invalid_public_key`.
- `authorized_devices.device_identifier` is globally unique **for key-bound
  rows** (`public_key_pem IS NOT NULL`) through a partial unique index.
  Re-enrolling the same key returns `409 device_already_registered` (same
  factory) or `409 device_conflict` (another factory). A conflicting write is
  rolled back.
- Legacy pre-Phase-4 rows may hold arbitrary, duplicated client-chosen
  identifiers and no public key. The partial index intentionally leaves them
  untouched so the migration is additive and cannot fail on historical data.
  They can never pass challenge validation because they have no public key.
- The server stores the canonical SPKI PEM public key, fingerprint, label,
  platform, app version, `first_seen_at`, `last_seen_at` and
  `last_validated_at`. It never stores a private key.

### Challenge-response (exact bytes signed)

1. `POST /api/v1/devices/challenges` with `{"device_fingerprint": "sha256:…"}`.
2. The server returns `challenge_id`, `message_to_sign`, `expires_at`,
   `device_algorithm = "ECDSA-P256-SHA256"` and `signature_encoding = "DER"`.
   The challenge value is a cryptographically random nonce generated with
   `secrets.token_urlsafe(32)`. Lifetime is
   `LICENSE_SERVER_CHALLENGE_TTL_SECONDS` (default 120).
3. The device signs the **UTF-8 bytes of the ASCII string**

   ```text
   manufacturing-erp-license-challenge:v1:<challenge_value>
   ```

   with its **non-exportable ECDSA P-256 device private key** using SHA-256 and
   DER signature encoding, then sends the signature Base64URL-encoded without
   padding.
4. `POST /api/v1/devices/validate`:
   ```json
   {
     "device_fingerprint": "sha256:…",
     "challenge_id": "…",
     "signature": "base64url-no-padding",
     "app_version_code": 123
   }
   ```
5. The server rebuilds the same message from the stored challenge, verifies the
   ECDSA signature against the stored public key, and consumes the challenge
   only after a valid signature. Consumption is a conditional update
   (`consumed_at IS NULL AND expires_at > :now`) that must affect exactly one
   row. Expired, reused, malformed, unknown or device-mismatched challenges are
   rejected. An invalid signature does **not** consume the challenge, so the
   device may retry within its TTL.

Challenges are single-use per device; a challenge for device A cannot be used
by device B. Consumed and expired challenges are deleted by the next
enrollment/challenge request, so the table stays bounded.

### Signed lease contract

A successful validation returns:

```json
{
  "schema_version": 1,
  "algorithm": "Ed25519",
  "key_id": "ed25519:…",
  "payload": { "...": "signed lease object" },
  "canonical_payload_b64": "base64url-no-padding",
  "signature": "base64url-no-padding",
  "lease_expires_at": "2026-12-26T10:00:00Z"
}
```

The signed payload contains, at minimum:

| Field | Meaning |
|---|---|
| `schema` | `manufacturing-erp-license-lease` |
| `schema_version` | `1` (versioned format) |
| `algorithm` | `Ed25519` |
| `issuer` | Configured issuer string |
| `kid` | Key id of the signing key |
| `factory_account_id`, `factory_username` | Server-resolved factory identity |
| `subscription_period_id` | The exact period that authorized the lease |
| `device_fingerprint` | `sha256:…` of the bound key |
| `issued_at`, `validated_at` | UTC server timestamps (`Z`, second precision) |
| `subscription_starts_on`, `subscription_ends_on` | Inclusive UTC dates |
| `grace_ends_at` | End of the 3-day grace period, UTC |
| `lease_expires_at` | Earlier of grace end and validation + 14 days |

**Canonical form:** the payload is serialized as deterministic JSON
(`sort_keys=True`, separators `(",", ":")`, UTF-8, `ensure_ascii=False`). The
signature is Ed25519 over exactly those bytes. `canonical_payload_b64` is the
Base64URL (no padding) encoding of the same bytes, provided so clients can
re-hash/re-verify without re-implementing canonicalization. All timestamps are
timezone-aware UTC and serialized with a trailing `Z`.

Clients must:

1. Fetch `GET /api/v1/public-key` and verify `algorithm == "Ed25519"` and that
   `key_id`/`public_key_fingerprint_sha256` match the trusted value.
2. Reconstruct the canonical payload bytes (or decode
   `canonical_payload_b64`) and verify the signature.
3. Reject a payload whose `kid` is unknown, whose `device_fingerprint` does not
   match the local key, or whose `lease_expires_at` is in the past according to
   the signed server timestamps.

### Grace period and offline limit

- Subscription dates are inclusive: a period ending on 2026-01-08 is valid
  through that whole UTC day.
- **3-day grace period:** a period that has ended is still allowed to obtain a
  new lease for three full UTC days. Grace ends at
  `(ends_on + 4 days) 00:00:00Z`. At exactly that instant it is expired.
- **14-day offline limit:** a lease can never extend more than 14 days from a
  successful validation.
- **Lease expiry** = `min(grace_end, validated_at + 14 days)`. A fresh
  subscription therefore yields a 14-day lease; a subscription near or inside
  grace yields a shorter lease that stops at the grace boundary.
- A lease is never issued before `subscription_starts_on`, after cancellation,
  after the grace boundary, or for a suspended/closed/pending factory.
- Grace and offline limits are distinct: grace is about the *subscription*
  ending; 14 days is about how long the device may remain offline after a
  successful validation.

### Validity decision order

For each validation the server:

1. Identifies the device by registered public-key fingerprint (unknown → `401`).
2. Rejects a revoked device (→ `403`).
3. Validates and consumes the challenge/proof.
4. Re-checks the factory status on every request.
5. Evaluates all subscription periods by **dates**, not the stored snapshot:
   `active` wins; otherwise the nearest `grace` period; otherwise a `future`
   period (no lease) or the latest expired period. Cancelled periods are never
   eligible.
6. Re-checks `max_devices` against active enrolled devices.
7. Signs and returns the lease, recording the validation and audit metadata.

Validation records store the factory, device, period, outcome (`issued` /
`denied`), safe reason code, timestamps, app version and `key_id`. Rejections
never return internal account data.

### Write serialization and commit order

SQLite serializes writers once a write transaction holds the RESERVED lock.
Python's `sqlite3` driver does not begin such a transaction for `SELECT`, so a
plain read-check-write sequence is **not** atomic across connections. Every
security-sensitive mutation therefore runs inside
`app.services.transactions.write_transaction()`, which issues an explicit
`BEGIN IMMEDIATE` before the first read (`PRAGMA busy_timeout` bounds the wait).

Guarantees:

- Single-use enrollment tokens and challenges are enforced by conditional
  `UPDATE ... WHERE ... IS NULL` statements that must affect exactly one row,
  as a final guard even if code bypasses the helper.
- The authoritative `utcnow()` is captured **after** `BEGIN IMMEDIATE`, so a
  request that waited behind another writer cannot accept a token/challenge
  that expired while it waited.
- Device-count checks, device creation and token consumption are one atomic
  transaction. `max_devices` can never be exceeded, including under concurrent
  enrollments from multiple threads or processes.
- Factory status, subscription create/renew/cancel, device revocation and
  device enrollment share the same write transaction. There is no window in
  which an enrollment sees a factory as active while a simultaneous
  deactivation has already committed, or vice versa: commits are totally
  ordered, and each later request observes the earlier commit.
- A lock that cannot be acquired within `LICENSE_SERVER_SQLITE_BUSY_TIMEOUT_MS`
  (default 5000) becomes a controlled `409 write_conflict`, not a `500`.
  `IntegrityError` on the unique fingerprint becomes `409 device_conflict`.

Scope and limits:

- This protects multiple processes on the same SQLite file, provided every
  writer uses `write_transaction` (or an equivalent `BEGIN IMMEDIATE`).
- An external writer that ignores these rules can still interleave reads; the
  conditional updates remain the final defense for single-use rows.
- It is **not** a distributed lock. Do not put the database on a filesystem
  without reliable byte-range locking (some network shares).
- SQLite still allows only one writer at a time. Throughput on very small
  hardware is bounded by write duration, not by this design.

### Public endpoint abuse protection

`/devices/enroll`, `/devices/challenges` and `/devices/validate` are public, so
each is protected by a database-backed fixed-window counter keyed by the
transport peer address (`public_endpoint_rate_limits`). The increment is a
single atomic `INSERT ... ON CONFLICT DO UPDATE`, shared by all processes and
persisted across restarts. Exceeding the limit returns
`429 {"reason": "rate_limited"}` with `Retry-After` equal to the window.

- `LICENSE_SERVER_DEVICE_RATE_LIMIT_WINDOW_SECONDS` (default 60)
- `LICENSE_SERVER_DEVICE_ENROLL_RATE_LIMIT` (default 20)
- `LICENSE_SERVER_DEVICE_CHALLENGE_RATE_LIMIT` (default 60)
- `LICENSE_SERVER_DEVICE_VALIDATE_RATE_LIMIT` (default 120)

Windows older than one hour are deleted opportunistically; the table therefore
holds at most one row per source/endpoint for the current window plus at most
one hour of history. No request body, token, signature or key material is
stored. Forwarded headers are deliberately ignored; behind a trusted reverse
proxy, configure it to rewrite the peer address or extend the limiter
explicitly. A database-lock conflict while incrementing a counter also returns
a controlled `409`, never an uncontrolled `500`.

### Controlled error reasons

Public device endpoints return `{"detail": {"reason": "...", "message": "..."}}`:

| Reason | HTTP | Meaning |
|---|---|---|
| `invalid_enrollment_token` | 401 | Unknown token |
| `enrollment_token_expired` | 401 | Token past expiry |
| `enrollment_token_used` | 409 | Token already consumed |
| `enrollment_token_revoked` | 401 | Token revoked |
| `invalid_public_key` | 400 | Not a valid ECDSA P-256 public PEM |
| `device_already_registered` | 409 | Same key, same factory |
| `device_conflict` | 409 | Same key registered elsewhere |
| `device_limit_reached` | 409 | Subscription device limit |
| `enrollment_token_conflict` | 409 | Token could not be consumed atomically |
| `factory_pending` / `factory_suspended` / `factory_closed` | 403 | Account not eligible |
| `unknown_device` | 401 | Fingerprint not registered |
| `device_revoked` | 403 | Device revoked by an admin |
| `invalid_challenge` | 401 | Missing/unknown/wrong-device challenge |
| `challenge_expired` | 401 | Challenge TTL elapsed |
| `challenge_reused` | 401 | Challenge already consumed |
| `invalid_proof` | 401 | Signature did not verify |
| `no_subscription` | 403 | No subscription periods |
| `subscription_not_started` | 403 | Future period only |
| `subscription_cancelled` | 403 | Period cancelled |
| `subscription_expired` | 403 | Beyond the grace period |
| `signing_not_configured` | 503 | No usable private key on the server |
| `write_conflict` | 409 | Competing SQLite write; retry |
| `rate_limited` | 429 | Public endpoint request budget exhausted |

### Revocation

- Revoking a device sets `status = revoked` and `revoked_at`; the row and all
  history are preserved. A revoked device cannot request a challenge or receive
  a new lease.
- Revocation is **not** an immediate offline kill switch. A lease already
  stored on a device remains usable until its signed `lease_expires_at`, at
  most 14 days, and only if it was obtained before revocation. There is no
  background push channel.
- Revoking an enrollment token prevents its future use; it does not revoke
  devices enrolled with it.
- Device/token administration is platform-admin only and audited.

### Concurrency and deployment scope

- Enrollment, challenge consumption, lease writes, device revocation and
  factory/subscription changes are serialized with SQLite `BEGIN IMMEDIATE`
  write transactions (see above), including across multiple server processes
  using the same database file. There is no process-local `threading.Lock` in
  the security path.
- Conditional single-use updates and the device-count check are the final
  database-level guards; the transaction makes the read-check-write sequence
  consistent.
- The server is authoritative only while it is reachable. A device that stays
  offline keeps using its signed lease until `lease_expires_at`; the server
  cannot shorten it retroactively.
- **In-flight semantics:** a validation that has already commit-ordered before
  a revocation/cancellation may still return its lease. That lease is valid
  until its signed expiry; the next validation sees the new state. There is no
  retroactive invalidation and no push channel.
- A device may have at most one lease request in flight per challenge; a
  challenge is consumed exactly once even if the device retries concurrently.

### Clock and offline limitations

- All server timestamps are generated in UTC; the device clock is never
  trusted for issuance.
- Clients should compare `lease_expires_at` against a server-derived "now"
  captured during validation, not the wall clock alone. A user who rolls the
  device clock back can extend local usability up to the signed expiry; a user
  who rolls it forward may reject a valid lease early. Neither can forge a new
  lease without the server.
- Protection against long-term offline use is the signed 14-day ceiling, not
  clock tamper detection. Strong clock-rollback detection requires trusted time
  or secure hardware counters, which are future work.
- zrok/reverse-proxy exposure does **not** authenticate devices. HTTPS and the
  signed leases are the security boundary; the proxy is transport only.

## Database migrations

| Revision | Content |
|---|---|
| `0001_initial` | Phase 1 baseline (7 domain tables + Alembic version table) |
| `0002_admin_auth` | Admin sessions, login attempts, admin auth columns |
| `0003_factory_subscriptions` | Additive `factory_accounts.username` + unique indexes on `username` and `owner_email` |
| `0004_license_validation` | Additive device public key/fingerprint/last-validation columns, **partial** unique device-fingerprint index (`public_key_pem IS NOT NULL`), `license_validation_records.key_id`, `device_enrollment_tokens`, `device_challenges`, `public_endpoint_rate_limits` |

`username` is nullable so pre-Phase-3 factory rows survive without invented
values; every account created through the API has one. SQLite unique indexes
permit multiple `NULL` usernames/emails. The downgrade only drops the new
columns/tables/indexes and is safe on a temporary/backup database; the real
database is not downgraded. The Phase 4 migration is additive and does not
rewrite existing factory, subscription, device or validation rows. The
fingerprint uniqueness index is **partial**, so pre-Phase-4 devices with
duplicate/NULL-key identifiers upgrade without data loss while every newly
enrolled key remains globally unique. The real license database is never opened
by tests; migration and `alembic check` runs use temporary databases only.

## Audit events

Every Phase 3 state change is recorded through the existing `record_audit`
service with `actor_type=admin`, the acting `actor_id`, entity type/id,
`occurred_at`, and safe JSON details:

- `factory.created`
- `factory.updated` (changed field names only)
- `factory.activated`, `factory.deactivated`
- `factory.deleted` (legacy no-history accounts only)
- `subscription.created`
- `subscription.renewed`
- `subscription.cancelled`

Audit details never include passwords, password/token hashes, session tokens,
CSRF tokens, signing keys, device private keys, raw enrollment tokens or raw
challenge signatures. Audit writes are best-effort: a failed audit insert is
logged as a warning and does not roll back the business transaction, so a
persistent audit outage can leave a gap. Audit rows are not tamper-evident.

### Phase 4 audit events

- `signing_key.generated` (key id, algorithm, fingerprint, creation time only)
- `device.enrollment_token_issued`, `device.enrollment_token_used`
- `device.enrollment_token_revoked`, `device.enrollment_token_rejected`
- `device.enrolled`, `device.revoked`
- `license.lease_issued`
- `license.validation_denied` (safe reason code only)

Validations are also stored in `license_validation_records` with outcome,
reason, timestamps, period, device, app version and key id. No raw secret is
stored in either place.

## Tests

```powershell
.\.venv\Scripts\python.exe -m pytest
```

Tests use isolated temporary SQLite databases and cover migrations, bootstrap,
Argon2id hashing, login/lockout, sessions, cookies, CSRF/Origin/CORS, audit
logging, factory CRUD/validation/pagination/immutability/deletion protection,
subscription creation/dates/history/renewal/overlap/cancellation, exact
latest-ID renewal semantics, expired-period non-backdating, stored vs effective
status, status/date consistency, concurrent create/renew serialization, Phase 3
authorization/CSRF/Origin/public-surface checks, safe audit details, the
`0002 → 0003` upgrade with data preservation, and the temporary downgrade.

Phase 4 adds Ed25519 generation/persistence/kid/fingerprint, canonical JSON and
signature verification (tampering, wrong key, unknown kid, missing key), grace
and 14-day boundary arithmetic, enrollment-token one-time use/expiry/revocation,
device fingerprint uniqueness and conflict rejection, challenge expiry/reuse/
wrong-device/invalid-proof handling, subscription validity decisions, signed
lease issuance, device-limit enforcement, revocation, safe error reasons,
missing-signing-key `503`, and the additive `0003 → 0004` upgrade plus temporary
downgrade.

Phase 4B adds:

- ECDSA P-256 / SHA-256 device crypto: canonical 65-byte uncompressed point
  fingerprint, DER signatures, wrong-curve/non-EC/private-key/malformed-point
  rejection, and explicit separation from Ed25519 lease signing.
- `BEGIN IMMEDIATE` transaction behavior: commit/rollback, independent
  connections and a separate OS process contending for the lock, controlled
  `409` instead of `500`, and busy-timeout handling.
- Concurrent same-token and same-challenge consumption, exact `max_devices`
  boundaries with three simultaneous enrollments, and cross-resource races
  (enrollment vs factory deactivation, validation vs subscription cancellation,
  validation vs device revocation, enrollment vs token revocation) asserting a
  consistent commit order. The equality boundary (enrolled devices ==
  `max_devices`) still permits leases.
- Authoritative time captured after lock acquisition (a token that expires while
  the request waits is rejected).
- Database-backed rate limits: per-endpoint/per-source budgets, `429` +
  `Retry-After`, invalid requests still counted, window rollover, restart
  persistence, and old-window cleanup.
- Temporary-record cleanup: consumed/expired challenges, used/revoked token
  retention windows, and protection of valid unused tokens.
- Migration safety: legacy duplicate/NULL-key device identifiers upgrade
  without data loss, the partial unique index still rejects duplicate
  key-bound fingerprints, downgrade removes the rate-limit table, and
  `alembic check` confirms ORM metadata matches the migration history.

The suite currently contains **284 passing tests** (0 skipped). Run it with the
exact command above; no test touches `data/license_server.sqlite`.

## Implemented vs future client scope

Implemented in Phase 4 (server only):

- Ed25519 lease signing key generation, loading, public endpoint and signing.
- Single-use enrollment tokens and platform-admin device management.
- ECDSA P-256 device key binding, SHA-256 fingerprints and proof-of-possession.
- Subscription-aware validation, 3-day grace, 14-day offline lease ceiling.
- Signed lease contract, audit and validation history.
- SQLite write-transaction serialization and database-backed public rate limits.

**Not** implemented yet (deliberately out of scope for Phase 4):

- Flutter/Dart client, Android Keystore key generation, UI and local lease
  storage/enforcement. The client must generate ECDSA P-256 keys in Keystore
  (`EC`/`secp256r1`, SHA-256, DER), not Ed25519.
- Automatic lease refresh scheduling, background sync and clock-rollback
  detection.
- Factory owner login, admin roles, multi-admin management and key rotation
  workflows beyond the explicit `--force` CLI.
- Payment processing or MFA.
- Cross-host/distributed rate limiting or a lock manager beyond one SQLite file.

### Required Flutter/Android behavior (future client phase)

The server protocol is usable only if the client follows these rules:

- Generate a **non-exportable EC key pair in Android Keystore** using
  `KeyProperties.KEY_ALGORITHM_EC` with curve `secp256r1` (P-256). Do **not**
  use Ed25519: Android Keystore exposes Ed25519 neither as a key type nor as a
  `Signature` algorithm on the supported range (effective `minSdk` is 24).
- Upload only the public key as standard SPKI PEM. Private key material must
  never leave Keystore or be sent to the server.
- Sign exactly the UTF-8 bytes of `message_to_sign` with **SHA-256** and
  **DER** encoding, then Base64URL-encode without padding.
- Pin the server's Ed25519 public key and verify `key_id`, canonical payload
  bytes and signature before trusting any lease field.
- Store the lease in app-private storage/Secure Storage. On network failure,
  keep using the current unexpired lease; do not delete it or mint one locally.
  Do not treat the device wall clock as authoritative for issuance.

## Reverse proxy / zrok (future phase)

zrok is **not** integrated in Phase 4. When HTTPS is terminated in front of the
localhost service:

- Set `LICENSE_SERVER_COOKIE_SECURE=true`.
- Set `LICENSE_SERVER_ALLOWED_ORIGINS` to the exact public HTTPS origin; never
  add wildcards.
- Keep the upstream bind on `127.0.0.1`.
- Only enable proxy-header handling in Uvicorn when the proxy is trusted and
  reachable exclusively from localhost; otherwise client addresses (and thus
  rate limiting) can be spoofed.
- Keep the admin cookie path restricted to `/api/v1/admin`; do not expose the
  auth cookie to unrelated paths.
- zrok is transport only: it does not authenticate devices and must not be
  treated as an access-control boundary.

## Security limitations (Phase 4)

- No MFA, no self-service password recovery (recovery is an offline operator
  action, deliberately not a public endpoint).
- One bootstrap admin only; admin management, roles and permissions are future
  phases (a reusable `require_platform_admin` dependency exists).
- CSRF tokens are session-bound and delivered to the admin UI in JSON at login.
- Account disable/enable has no HTTP workflow yet; disabling directly in the
  database immediately invalidates all sessions.
- Public device rate limiting is per SQLite file, not cross-host; forwarded
  headers are not trusted, so a trusted reverse proxy must rewrite the peer
  address or the limiter must be extended.
- Subscription overlap is enforced in the API inside a SQLite
  `BEGIN IMMEDIATE` write transaction; SQLite has no range constraint. Device
  enrollment/challenge/revocation/validation and factory status changes use the
  same transaction. This protects multiple processes on the same database file,
  but not external writers that bypass the application.
- The stored `status` column is a write-time/administrative snapshot and is
  not automatically moved to `expired` as time passes; licensing uses the dates
  directly and reports `effective_status` on subscription responses.
- Suspension of a subscription is not representable with the current status
  enum; cancellation is used instead.
- Revocation cannot reach an offline device until that device validates again
  or its signed lease expires. There is no push/online kill switch.
- A device that rolls its own clock backwards can use an unexpired signed lease
  longer than intended (up to its signed expiry); rolling forward can reject a
  valid lease early. Neither permits forging a new lease. Hardware-backed clock
  trust is future work.
- Key rotation is manual (`generate-signing-key --force`); old leases signed by
  a replaced key become unverifiable once the public endpoint serves the new
  key. A formal multi-key rotation/overlap window is future work.
- No Flutter/Android client, payment processing or owner/factory login exists in
  this phase.
