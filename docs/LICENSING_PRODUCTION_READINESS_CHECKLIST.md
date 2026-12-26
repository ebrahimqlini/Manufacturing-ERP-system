# Licensing Production Readiness Checklist

Date: 2026-12-14
Status: **NOT production-ready.** Code is largely complete; operational setup and real-device end-to-end verification are not.

Legend: **DONE** (code complete and tested), **ENV** (environment/owner-supplied), **DECISION** (requires explicit owner approval), **VERIFY** (must be tested on real hardware/server).

## 1. Code-complete items (DONE)

- [x] Ed25519 Lease verification over exact canonical bytes, before JSON parsing.
- [x] KID derivation `ed25519:` + 32 hex chars and pin enforcement.
- [x] Server public-key SHA-256 pin enforcement with fail-closed defaults.
- [x] Issuer, schema/version, algorithm, factory ID, device fingerprint and expiry validation.
- [x] Inclusive end date, 3-day grace (exclusive boundary), 14-day offline cap, equality denied.
- [x] Secure, versioned Lease storage of the exact envelope (never in SharedPreferences).
- [x] Single guarded clock observation per decision; Policy B (suspicion never denies a valid Lease).
- [x] Corrupt clock state and storage failures fail closed.
- [x] Unified `SubscriptionAuthority` and release-proof enforcement (`resolveLeaseRequired`).
- [x] Activation, subscription status and revalidation UI.
- [x] Revalidation reuses the existing device identity; missing/invalidated key is an explicit recovery failure.
- [x] Failed activation/revalidation preserves the previous Lease.
- [x] Server enrollment/challenge/validation contracts implemented (Phase 4B).

## 2. Build-time trust configuration (ENV)

- [ ] `LEASE_SERVER_URL` (HTTPS production URL).
- [ ] `SERVER_PUBLIC_KEY_PEM` (server Ed25519 public key).
- [ ] `SERVER_PUBLIC_KEY_SHA256` (hex SHA-256 pin).
- [ ] `LEASE_SERVER_KEY_ID` (`ed25519:` + 32 hex).
- [ ] `LEASE_FACTORY_ACCOUNT_ID` (immutable factory identity).
- [ ] `LEASE_ISSUER` = `manufacturing-erp-license-server`.
- [ ] Release build produced with all of the above and reviewed.

## 3. Server operational setup (ENV)

- [ ] Ed25519 signing key generated on the server host (`license_server_v2/keys/` currently missing).
- [ ] Signing key securely backed up; custody procedure followed (`docs/SIGNING_KEY_CUSTODY.md`).
- [ ] Bootstrap platform administrator created (server DB currently has 0 admins).
- [ ] Factory account created with an immutable username.
- [ ] Subscription period created with the approved dates and `max_devices`.
- [ ] Enrollment token issued to the factory through an approved channel.
- [ ] Server reachable over HTTPS (zrok or equivalent); origin/cookie settings configured.
- [ ] Server database backed up independently of the factory app.

## 4. Android and device verification (VERIFY)

- [ ] JVM device-key encoding tests executed.
- [ ] Instrumented Keystore tests executed on an API 24+ device/emulator.
- [ ] StrongBox-capable device verified if supported hardware is a target.
- [ ] Key non-exportability, sign/verify round-trip, delete/recreate and error codes verified.
- [ ] Fingerprint from the real 65-byte Keystore point matches the server-registered value.

## 5. End-to-end acceptance (VERIFY)

- [ ] Fresh install → activation with a real token → Lease stored.
- [ ] Airplane mode startup → offline authorization until the signed expiry.
- [ ] Exact boundary: expiry, grace end and 14-day limit each deny.
- [ ] Revalidation while online → new Lease replaces the old one.
- [ ] Failed revalidation preserves the old Lease.
- [ ] Server suspension / device revocation observed on the next online validation.
- [ ] Clock rollback cannot extend access; forward jump cannot be reversed.
- [ ] Corrupt clock/secure storage produces a clear recovery screen.
- [ ] Owner, employee and customer login; password reset; invitations; logout.
- [ ] Drive backup/restore and portable backup compatibility with existing files.

## 6. Device replacement and recovery (ENV + DECISION)

- [ ] Define whether a new device enrollment auto-revokes the old device (currently not).
- [ ] Define device-limit and replacement approval policy.
- [ ] Document lost-device procedure (admin revoke + new enrollment token).
- [ ] Document reinstall / restored-backup procedure (Keystore key is device-local).
- [ ] Confirm administrators can issue tokens and revoke devices operationally.

## 7. Owner policy decisions (DECISION)

- [ ] Approval of the release-only enforcement with development fallback (currently the migration rule).
- [ ] Whether revalidation-window threshold (3 days) is the desired UX trigger.
- [ ] Whether backward-jump suspicion should remain audit-only or affect UI messaging beyond the current note.
- [ ] Whether the legacy manual entitlement and license-server code should be deleted after real Lease provisioning exists.
- [ ] Customer access remains outside subscription protection (current architecture).

## 8. Release gate

A release may be considered production-ready only when sections 2–5 are complete and verified end-to-end on real hardware against the real server. Until then, the app must not be described or shipped as production-ready.
