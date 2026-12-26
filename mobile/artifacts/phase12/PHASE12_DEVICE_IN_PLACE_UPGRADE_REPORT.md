# Phase 12 — Controlled In-Place Android Upgrade Report

**Date:** 2026-12-26
**Device:** Samsung Galaxy A03s, serial `R9YRB0QGPWJ`, Android 13/API 33
**Package:** `com.paperfactory.erp.paper_factory_mobile.licensetest`
**Result:** **SUCCESS — IN-PLACE UPGRADE COMPLETED**

## 1. Pre-install verification

### Connected device

The ADB device list reported exactly one target in authorized device state:

```text
R9YRB0QGPWJ            device product:a03snnxx model:SM_A037F device:a03s
```

The expected serial matched exactly.

### Installed package before upgrade

The package existed under the exact expected package ID:

```text
package:com.paperfactory.erp.paper_factory_mobile.licensetest
```

Before upgrade:

- `versionName=1.0.2`
- `versionCode=3`
- `apkSigningVersion=2`
- `firstInstallTime=2026-12-21 22:56:52`
- `lastUpdateTime=2026-12-24 23:31:42`
- Android UID: `10292`

The installed base APK was read only as a public package APK for signer verification. Its SHA-256 was:

```text
A3903CFE39D601887BDE0D1901129E9E2DA56096EA3BB87EFC5FE515BCF2204D
```

This matched the supplied protected original baseline hash.

### Candidate APK

Candidate path:

```text
G:\Back_end Python\Django_Projects\Manufacturing ERP system Offline First\mobile\artifacts\phase11-rc\app-licensetest-release.apk
```

Candidate SHA-256:

```text
654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E
```

This exactly matched the expected candidate hash.

Candidate metadata:

- Package: `com.paperfactory.erp.paper_factory_mobile.licensetest`
- Version name: `1.0.3`
- Version code: `4`
- APK signing scheme: v2

### Signing verification

The installed original APK signer was verified with:

```text
apksigner verify --verbose --print-certs
```

The installed signer certificate SHA-256 was:

```text
C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11
```

The candidate signer certificate SHA-256 was identical:

```text
C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11
```

Both APKs reported one RSA signer, 2048-bit, and APK Signature Scheme v2. All fixed identity checks passed.

## 2. Installation command and result

Exact command:

```text
adb -s R9YRB0QGPWJ install -r "G:\Back_end Python\Django_Projects\Manufacturing ERP system Offline First\mobile\artifacts\phase11-rc\app-licensetest-release.apk"
```

Result:

```text
Performing Streamed Install
Success
```

No alternate install options were used.

## 3. Post-install verification

The package remained installed under the same package ID:

```text
package:com.paperfactory.erp.paper_factory_mobile.licensetest
```

After upgrade:

- `versionName=1.0.3`
- `versionCode=4`
- `apkSigningVersion=2`
- `firstInstallTime=2026-12-21 22:56:52`
- `lastUpdateTime=2026-12-26 21:38:35`
- Android UID: `10292`

The first-install timestamp and UID remained unchanged. The application code path changed as part of Package Manager replacement, and `lastUpdateTime` changed to the upgrade timestamp.

The upgraded installed base APK SHA-256 was:

```text
654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E
```

This matched the candidate APK. The upgraded installed APK also verified with the expected signing certificate SHA-256:

```text
C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11
```

## 4. In-place-update evidence

Evidence that the package was updated in place:

- Before and after package ID were identical.
- The original UID remained `10292`.
- The original first-install timestamp remained `2026-12-21 22:56:52`.
- The package's `lastUpdateTime` changed to `2026-12-26 21:38:35`.
- Version changed from code 3/name `1.0.2` to code 4/name `1.0.3`.
- The package remained registered and was not disabled.
- The installed upgraded base APK SHA-256 matched the candidate APK.
- The installed upgraded signer certificate matched the original and candidate.

## 5. Safety confirmations

The following operations were not performed:

- No `adb uninstall`.
- No application uninstall.
- No application data or cache clear.
- No private database access or extraction.
- No backup restoration.
- No backup file modification, rename, move, or deletion.
- No license server change.
- No lease or registration change.
- No APK rebuild or modification.
- No application launch.
- No live backup/restore workflow was initiated.

No Git cleanup or destructive Git operation was performed.

## 6. Remaining action

The application was updated successfully and remains on the device. The actual `.mfb` backup was not validated or restored during this phase.

The user may proceed only under the separate manual recovery workflow:

1. Keep the original `.mfb` backup.
2. Open the updated application manually.
3. Navigate to the existing owner backup/restore screen.
4. Select the existing backup file.
5. Enter the backup password locally.
6. Confirm and verify restored factory data.
7. Verify lease/device binding independently.
