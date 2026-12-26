# Repository Migration and Recovery

**Repository:** https://github.com/ebrahimqlini/Manufacturing-ERP-system

**Purpose:** replace the historical Django repository tree with the verified Paper Factory ERP Flutter application and its supporting license server.

## Git publication

- Default branch: `main`
- Migration branch: `migration/paper-factory-erp-clean-repository`
- Migration snapshot commit: `74432ea`
- Final published `main` commit at report creation: `e722c8042d8b635a028b230dc722f9ef12b516de`
- Follow-up report commit: `e722c80` (`docs(repo): add migration and recovery report`)
- Migration commit message: `chore(repo): replace legacy Django project with Paper Factory ERP`
- Git history: preserved; this is a normal commit on top of the existing repository history, without force-push or history rewrite.

The migration branch was created from the existing remote `main` and contains the one coherent migration commit that removes the legacy Django tree and adds the current ERP source.

## Repository structure

```text
mobile/
  lib/
  test/
  integration_test/
  android/
  ios/
  linux/
  macos/
  windows/
  plugins/
  tool/
  artifacts/
license_server_v2/
  app/
  alembic/
  tests/
  .env.example
  production.env.example
docs/
README.md
.gitignore
```

## Old Django content removal

The migration removes Django-only source and templates from the current branch tree, including:

- `api/`, `catalog/`, `config/`, `core/`, `costing/`, `inventory/`, `manufacturing/`, `purchasing/`, `reports/`, `sales/`, and `templates/`.
- `manage.py`, `requirements.txt`, and `db.sqlite3`.
- Historical Django setup, implementation, audit, and tracking documentation that is not part of the Flutter/license-server release tree.

The historical files remain available in earlier Git commits and are not removed from repository history.

## Included and excluded data

Included:

- Flutter application source and platform projects.
- Mobile database migration, backup/restore, licensing, secure storage, and App Update source.
- Flutter tests and Android unit/instrumented tests.
- FastAPI license-server source, migrations, configuration examples, and tests.
- Selected architecture and release/recovery evidence.
- Safe test fixtures and public-key/trust configuration templates.

Excluded:

- Real `.env` and machine-local configuration.
- Android signing keystores, `key.properties`, and signing passwords.
- License-server private Ed25519 signing keys.
- License-server database, logs, runtime PID files, backups, and virtual environments.
- Factory SQLite databases and customer/factory data.
- Actual `.mfb` backup files and backup passwords.
- Device leases, registration state, sessions, credentials, tokens, and user data.
- Flutter build output, `.dart_tool`, Gradle caches, IDE state, and generated ephemeral platform output.
- The APK binary from ordinary Git storage; it is distributed only through the GitHub Release asset.

## Security review

The staged public snapshot was reviewed for:

- Private-key PEM blocks.
- GitHub and cloud API token formats.
- Real `.env` files.
- Android signing material.
- SQLite, database, backup, and `.mfb` files.
- Files larger than the GitHub 50 MB threshold.

No private key, real environment file, signing keystore, database, backup, APK binary, or matching cloud/API token was staged.

The license-server test suite contains synthetic/private-key-marker test data only; this is test fixture text and not a usable private signing key.

## Verification evidence

The repository includes:

- `mobile/artifacts/phase10/PHASE10_UPGRADE_READINESS_REPORT.md`
- `mobile/artifacts/phase11-rc/PHASE11_RELEASE_CANDIDATE_REPORT.md`
- `mobile/artifacts/phase12/PROJECT_CONTEXT_AND_SAFETY_AUDIT.md`
- `mobile/artifacts/phase12/PHASE12_UPGRADE_AND_RESTORE_COMPATIBILITY.md`
- `mobile/artifacts/phase12/PHASE12_DEVICE_IN_PLACE_UPGRADE_REPORT.md`
- `mobile/test/phase12_portable_backup_restore_test.dart`

Phase 12 isolated portable-backup tests passed for:

- V18 fixture to portable v2 `.mfb` export.
- Import/decryption into V23.
- Relationship preservation and foreign-key/integrity checks.
- Wrong-password and corrupted-ciphertext rejection.
- Foreign-key restore rollback and safe retry.

The actual user phone backup was not uploaded or directly included in repository or test evidence.

## Release

- Release: https://github.com/ebrahimqlini/Manufacturing-ERP-system/releases/tag/erp-v1.0.3%2B4-verified-phase12
- APK asset: https://github.com/ebrahimqlini/Manufacturing-ERP-system/releases/download/erp-v1.0.3%2B4-verified-phase12/app-licensetest-release.apk
- Package: `com.paperfactory.erp.paper_factory_mobile.licensetest`
- Version: `1.0.3+4`
- APK SHA-256: `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E`
- Signing certificate SHA-256: `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11`

The attached asset was downloaded and its SHA-256 matched the source candidate and the release digest.

## Workspace preservation

The original local checkout was not reset, cleaned, checked out, stashed, committed, or force-updated. The migration was assembled in a separate Git worktree. No existing application source, local database, artifact, or untracked file in the original workspace was discarded.
