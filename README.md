# Paper Factory ERP

Paper Factory ERP is an offline-first manufacturing ERP application for factory operations. It uses local SQLite storage on the Android device and provides owner, employee, customer, inventory, purchasing, production, sales, finance, costing, reporting, backup, and lease/licensing workflows.

The primary application is under [`mobile/`](mobile/). The optional lease license server is under [`license_server_v2/`](license_server_v2/).

## Repository contents

- `mobile/` - Flutter application, Android native channels, local database, backup/restore, licensing client, and tests.
- `license_server_v2/` - FastAPI license server, signed lease issuance, device enrollment/revalidation, app release metadata, Alembic migrations, and server tests.
- `docs/` - Architecture and licensing documentation.
- `mobile/artifacts/` - Selected release verification evidence and compatibility reports. Verified APK binaries are release assets, not ordinary source-control blobs.

## Offline-first behavior

Business writes are stored in SQLite on the device. Repositories enforce local authorization and transaction boundaries. WorkManager can create an encrypted local snapshot after journaled business events. Google Drive upload is optional and is not a real-time multi-device database synchronization protocol.

The application retains factory data on subscription expiry or suspension. Clock-integrity, secure session, lease, and device-binding behavior is enforced outside the business backup payload.

## Backup and restore

Portable `.mfb` files use the `manufacturing-erp-local-backup` format:

- AES-256-GCM encrypts the relational JSON payload.
- PBKDF2-HMAC-SHA256 derives the KEK from a dedicated Backup Password.
- A random 32-byte DEK is wrapped under the KEK.
- The envelope contains random salt/nonces, iteration count, wrapped DEK, ciphertext, and GCM tags.
- Restore validates format, schema, factory identity, envelope shape, password/tag integrity, payload checksum, table allow-list, and foreign keys before committing.
- Restore replaces only allow-listed business/audit tables. It intentionally excludes credentials, sessions, owner/subscription state, sync state, and licensing/device secrets.

See [`docs/OFFLINE_FIRST_ARCHITECTURE.md`](docs/OFFLINE_FIRST_ARCHITECTURE.md) and the selected verification reports under `mobile/artifacts/`.

## Development prerequisites

### Flutter

- Flutter and Dart matching `mobile/pubspec.yaml`
- Android SDK/NDK and Gradle toolchain
- Flutter platform plugins under `mobile/plugins/`

Install dependencies and run the app:

```powershell
cd mobile
flutter pub get
flutter test
flutter run
```

The Android package and release configuration require machine-local signing configuration. Never commit a keystore, `key.properties`, or signing password.

Build syntax is documented in `mobile/tool/build_release.ps1`. The script requires externally supplied trust/build defines and signing configuration.

### License server

Use the safe templates:

- `license_server_v2/.env.example`
- `license_server_v2/production.env.example`

Never commit `.env`, the private Ed25519 signing key, server database, or server runtime logs. The server must receive private signing material only through server-side secure storage or protected files.

```powershell
cd license_server_v2
python -m venv .venv
.\\.venv\\Scripts\\Activate.ps1
pip install -r requirements.txt
copy .env.example .env
pytest
```

Configure real server values in a machine-local `.env`; `LICENSE_SERVER_PRIVATE_KEY_PATH` must point to the externally protected private key.

## Tests

Flutter:

```powershell
cd mobile
flutter test
```

The isolated Phase 12 portable backup fixture is:

- `mobile/test/phase12_portable_backup_restore_test.dart`

License server:

```powershell
cd license_server_v2
pytest
```

## Release verification

The verified `.licensetest` APK release baseline is:

- Package: `com.paperfactory.erp.paper_factory_mobile.licensetest`
- Version: `1.0.3+4`
- SHA-256: `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E`
- Signing certificate SHA-256: `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11`

Relevant reports:

- `mobile/artifacts/phase11-rc/PHASE11_RELEASE_CANDIDATE_REPORT.md`
- `mobile/artifacts/phase12/PHASE12_UPGRADE_AND_RESTORE_COMPATIBILITY.md`
- `mobile/artifacts/phase12/PHASE12_DEVICE_IN_PLACE_UPGRADE_REPORT.md`

The APK itself is distributed through the GitHub Release asset, not committed as a normal source blob.

## Security

Do not commit real credentials, live license-server private keys, Android signing material, SQLite databases, `.mfb` backups, factory/customer data, device leases, sessions, or machine-specific `.env` files.
