# Phase 11 Release Candidate Report

**Date:** 2026-12-26
**Repository:** `G:\Back_end Python\Django_Projects\Manufacturing ERP system Offline First`
**Application ID:** `com.paperfactory.erp.paper_factory_mobile.licensetest`
**Candidate:** `mobile/artifacts/phase11-rc/app-licensetest-release.apk`
**Version:** `versionName 1.0.3`, `versionCode 4`
**Final verdict:** **RELEASE CANDIDATE VERIFIED — READY FOR SEPARATE REVIEW**

> **Phone safety:** No ADB command was executed in Phase 11. Nothing was installed, updated, uninstalled, launched, cleared, read from, or written on the Samsung SM-A037F or any other device. Device upgrade testing remains a separate phase requiring explicit authorization.

---

## 1. Initial Project State

- **Git HEAD:** `cc65df6`
- **Git status before Phase 11:** `344` porcelain entries — `98` modified tracked files and `246` untracked paths (`mobile/artifacts/phase11-rc/evidence/git_status_before.txt`).
- Existing substantial worktree changes were preserved. No reset, clean, checkout, restore, stash, stage, or commit operation was performed.
- The `mobile/artifacts/` tree already appeared as an untracked path before Phase 11; all new evidence and the candidate APK were kept inside `mobile/artifacts/phase11-rc/`.
- Baseline APK hashes were recalculated before the change and matched the supplied values:
  - Original baseline: `A3903CFE39D601887BDE0D1901129E9E2DA56096EA3BB87EFC5FE515BCF2204D` (`69,610,922` bytes)
  - Verified Phase 9: `2B1170315E10A05E44601630CFF0EDA811635569D9CC2A9CA71A5F585893B20C` (`69,660,418` bytes)
- Existing build output before the Phase 11 build (`mobile/build/app/outputs/flutter-apk/app-licensetest-release.apk`) also matched the verified Phase 9 SHA-256.
- Authoritative Android version metadata was identified as **`mobile/pubspec.yaml` line 19**:
  - Before: `version: 1.0.2+3`
  - SHA-256 before: `D66B99073CD5B3F4EB46BD443650D954C80A367BB136479861FD0CC36B3FA0E6`
  - Full before copy retained at `mobile/artifacts/phase11-rc/evidence/pubspec.yaml.before.txt`.
- Supporting configuration inspection:
  - `mobile/android/app/build.gradle.kts` maps `versionCode = flutter.versionCode` and `versionName = flutter.versionName` (no independent literals).
  - `mobile/android/local.properties` is generated and gitignored; before the build it contained `flutter.versionName=1.0.2`, `flutter.versionCode=3`.
  - `mobile/lib/config/license_config.dart` contains separate legacy constants (`appVersionCode = 1`, `appVersionName = '1.0.0'`); it is not the Android package version authority and was intentionally left unchanged under the strict scope.
  - `mobile/pubspec.lock` was already modified before Phase 11 (`LastWriteTime` 02:32, before the version edit/build at 20:47–20:51); it was not modified by this work.
- This baseline was recorded in `evidence/pre_change_baseline.txt`.

---

## 2. Phase 10 Findings Relevant to Release Preparation

The actual Phase 10 report (`mobile/artifacts/phase10/PHASE10_UPGRADE_READINESS_REPORT.md`) was read before implementation. Relevant findings and how Phase 11 addresses them:

| Phase 10 finding / condition | Phase 11 treatment |
|---|---|
| Verdict was **CONDITIONAL GO** for the `.licensetest` lineage; original DB v18 → phase 8 v22 → phase 9/current source v23 migration and rollback/idempotency were directly verified. | Candidate is built from the unchanged current v23 source; no database or migration change is authorized or made. |
| Condition 1: bump release version above `1.0.2+3` because App Updates requires `serverVersionCode > installedVersionCode`. | `pubspec.yaml` is changed to `1.0.3+4`; APK reports `versionName=1.0.3`, `versionCode=4` (> installed 3). |
| Condition 2: preserve installed signing identity and package ID. | Built as `.licensetest` with the existing `key.properties` test-release signing config; signer certificate SHA-256 and package ID exactly match original and Phase 9. |
| Condition 3: controlled on-device upgrade/backup smoke test deferred to separate authorization. | **Not performed**; explicitly retained under `NOT VERIFIED — REQUIRES DEVICE TEST`. |
| Condition 4: Android OS backup remains disabled (`allowBackup=false`); app-level encrypted backup/recovery is the recovery path. | Manifest/permissions and all application resources are unchanged; OS backup remains disabled. |
| Phase 10 static parity established identical package/signer/manifest/permissions across original, phase 8 and phase 9, and 601 ZIP entries with zero additions/removals. | Phase 11 is compared against both original and Phase 9; the only Phase 9 → Phase 11 ZIP entry difference is `AndroidManifest.xml`, and only `versionCode`/`versionName` change inside it. |

---

## 3. Exact Version File Changed

**Only one production source file was changed:**

`mobile/pubspec.yaml`

```diff
--- pubspec.yaml.before
+++ pubspec.yaml
@@ -17,5 +17,5 @@
 # In Windows, build-name is used as the major, minor, and patch parts
 # of the product and file versions while build-number is used as the build suffix.
-version: 1.0.2+3
+version: 1.0.3+4
```

- `git diff --no-index --numstat` between the retained before-copy and current file: `1 insertion, 1 deletion` (`1`/`1`).
- SHA-256 after edit and after build: `4A0A874EC487474B131AF7C59A4951E04CCE1EA5EA3C1BAF391057C12A3BDF88C`
- Exact diff record: `evidence/version_change_diff.txt`.
- No other line, dependency, comment, or configuration in `pubspec.yaml` changed in Phase 11.
- No other production source file was edited manually or by the build. Generated/gitignored build helpers are listed in Section 5 and `evidence/generated_files_audit.txt`.

### Before / after version metadata

| Metadata | Before | After | Authority |
|---|---:|---:|---|
| Pubspec version | `1.0.2+3` | `1.0.3+4` | `mobile/pubspec.yaml` |
| Android `versionName` | `1.0.2` | `1.0.3` | Gradle `flutter.versionName` from pubspec |
| Android `versionCode` | `3` | `4` | Gradle `flutter.versionCode` from pubspec |
| Generated `local.properties` | `versionName=1.0.2`, `versionCode=3` | `versionName=1.0.3`, `versionCode=4` | Build-generated, gitignored |

The target `1.0.3+4` matches the repository's `major.minor.patch+build` convention and satisfies Phase 10's strict `versionCode > 3` requirement. No conflicting authoritative version definition exists in the current release configuration.

---

## 4. Exact Source Files Changed

**Production source delta for Phase 11:**

1. `mobile/pubspec.yaml` — single line changed from `version: 1.0.2+3` to `version: 1.0.3+4`.

**No changes were made to:**

- Dart application logic, UI, layouts, themes, design tokens, localization, database, migrations, licensing/lease logic, secure storage, WorkManager, App Updates, or Android manifest source.
- Dependencies or dependency versions.
- Android Gradle release/signing/flavor configuration or keys.
- Backend or `license_server_v2`.
- Existing test files.

**New evidence / deliverable files only under `mobile/artifacts/phase11-rc/`:**

- `app-licensetest-release.apk` (new release candidate)
- `PHASE11_RELEASE_CANDIDATE_REPORT.md` (this report)
- `evidence/*` (inspection scripts, logs, comparison JSON/text; see Section 14)

**Generated / ignored tool outputs (not production source):**

- `mobile/android/local.properties` regenerated with the new version fields (gitignored).
- `mobile/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java` refreshed by Flutter with the same existing 10-plugin list (gitignored generated helper).
- `mobile/android/.gradle/**`, `mobile/build/**`, IDE ephemeral lock files, and existing build output APK regenerated/replaced by build tools.
- Full audit: `evidence/generated_files_audit.txt`.

A modification-time scan of `mobile/lib` and `mobile/android/app/src` since the build start found only the generated plugin registrant; no UI, theme, l10n, business-logic, database, or service source file was written.

---

## 5. Exact Build Command and Result

### Build toolchain and configuration

- Flutter `3.47.8` stable / Dart `3.13.7` (same verified toolchain).
- Android SDK/build-tools `36.0.0`.
- Release flavor: **`licensetest`**.
- Release signing: external `mobile/android/key.properties`; release build is signed with the existing test-release key, not a debug key.
- Repository release wrapper inspected: `mobile/tool/build_release.ps1` dot-sources `mobile/tool/lease_release_defines.example.ps1` and runs `flutter build apk --release --flavor licensetest $leaseDefines`.
- The five lease trust defines in the example script match the values embedded in the verified Phase 9 APK.
- Phase 11 was built from `mobile/` by running the equivalent explicit command with those same five `--dart-define` values and the unchanged external signing configuration. The wrapper script itself was not edited.

### Exact build invocation

The command recorded verbatim in `evidence/build_result.txt` was:

```text
flutter build apk --release --flavor licensetest --dart-define=LEASE_ISSUER=manufacturing-erp-license-server --dart-define=LEASE_SERVER_URL=https://paperfactory-license.shares.zrok.io --dart-define=SERVER_PUBLIC_KEY_PEM=-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAybg615WO2qG15dAi2chIdUFAVz0nqx+7fsMUAAfPZfw=\n-----END PUBLIC KEY----- --dart-define=SERVER_PUBLIC_KEY_SHA256=35c09f37151d7168ba17ae35dbbbed07aacc0dbf10b9365c5d2be2d7291fa64f --dart-define=LEASE_SERVER_KEY_ID=ed25519:35c09f37151d7168ba17ae35dbbbed07
```

No `--dart-define` for Google Drive, legacy entitlement, or backend API was added. No `flutter clean` was run and no dependency change was made.

### Build timing and result

- **Start (local, UTC+02:00):** `2026-12-26T20:48:15.6767103+02:00`
- **End (local, UTC+02:00):** `2026-12-26T20:51:31.3918456+02:00`
- **Duration:** ~195.7 seconds (~3m 16s)
- **Exit code:** `0`
- **Gradle task:** `assembleLicensetestRelease` completed in 188.7s
- **Build output:** `√ Built build\app\outputs\flutter-apk\app-licensetest-release.apk (66.4MB)`
- Full transcript: `evidence/build_output.txt`; command/status record: `evidence/build_result.txt`.

Non-fatal build-tool warnings appeared (Java native-access/Gradle warnings and the existing Flutter warning that plugins apply Kotlin Gradle Plugin). They did not fail the build and produced no source or APK parity anomaly. No unrelated code change was made in response.

### New APK artifact

| Property | Value |
|---|---|
| Path | `mobile/artifacts/phase11-rc/app-licensetest-release.apk` |
| Size | `69,660,414` bytes |
| SHA-256 | `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E` |
| Copy source | `mobile/build/app/outputs/flutter-apk/app-licensetest-release.apk` (same SHA-256 before copy) |
| Output timestamp | 2026-12-26 20:51:27 local |

The Phase 9 APK, Phase 8 APK, and original APK were not overwritten or modified.

---

## 6. Signing Verification

Command run with Android build-tools `36.0.0`:

```text
apksigner.bat verify --verbose --print-certs mobile/artifacts/phase11-rc/app-licensetest-release.apk
```

**Result:** exit code `0`; `Verifies`.

| Check | Original APK | Phase 9 APK | Phase 11 candidate |
|---|---|---|---|
| Verification | Verifies | Verifies | **Verifies** |
| Signature Scheme v2 | true | true | **true** |
| v1 / v3 / v3.1 / v4 | false | false | false |
| Signers | 1 | 1 | **1** |
| Certificate SHA-256 | `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11` | same | **`C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11`** |
| Certificate DN | `CN=Factory Release Testing, OU=QA, O=Paper Factory, L=Local, ST=Local, C=US` | same | **same** |
| Key algorithm / size | RSA / 2048 | RSA / 2048 | **RSA / 2048** |

Evidence: `evidence/apksigner_phase11.txt` (stderr contains only Java native-access warnings in `evidence/apksigner_phase11.err`); baseline outputs are in `mobile/artifacts/phase10/evidence/apksigner_{original,phase9}.txt`.

`zipalign.exe -c -v 4` also reported `Verification successful` for the candidate.

---

## 7. Package and Manifest Verification

### Identity and Android metadata (`aapt dump badging`)

From `evidence/aapt_badging_phase11.txt`:

| Property | Phase 11 candidate | Expected / comparison |
|---|---|---|
| Application ID | `com.paperfactory.erp.paper_factory_mobile.licensetest` | Exact match to original and Phase 9 |
| `versionCode` | `4` | Strictly greater than installed/original `3`; matches intended `+4` |
| `versionName` | `1.0.3` | Matches intended version |
| `minSdkVersion` | `24` | Same as original/Phase 9 |
| `targetSdkVersion` | `36` | Same |
| `compileSdkVersion` | `36` | Same |
| Native ABIs | `arm64-v8a`, `armeabi-v7a`, `x86_64` | Same |
| Launch activity | `com.paperfactory.erp.paper_factory_mobile.MainActivity` | Same |
| Application label | `Manufacturing ERP` | Same |

### Manifest comparison

- Phase 11 binary `AndroidManifest.xml`: `13,360` bytes, SHA-256 `A6B51C1FB0175CE229D2E02B236C71F6FF79D6CEAA021CAF5A19416B79CB72F8`.
- Original and Phase 9 binary manifest: `13,360` bytes, SHA-256 `231361F76527B4582B28F7380AEB4738A45DF2477AE7D3308E3C3A6844D68352` (identical to each other).
- `aapt dump xmltree ... AndroidManifest.xml` diff against **Phase 9** and against **original** contains only two attribute substitutions:

```diff
- A: android:versionCode(0x0101021b)=(type 0x10)0x3
+ A: android:versionCode(0x0101021b)=(type 0x10)0x4
- A: android:versionName(0x0101021c)="1.0.2" (Raw: "1.0.2")
+ A: android:versionName(0x0101021c)="1.0.3" (Raw: "1.0.3")
```

Evidence: `evidence/manifest_xmltree_phase11.txt`, `evidence/manifest_diff_vs_phase9.txt`, `evidence/manifest_diff_vs_original.txt`, and Phase 10 baseline dumps.

Because the complete manifest tree diff is limited to those two attributes:

- **Permissions:** unchanged (zero diff for both comparisons). Permissions remain: `INTERNET`, `REQUEST_INSTALL_PACKAGES`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SHORT_SERVICE`, `WAKE_LOCK`, `ACCESS_NETWORK_STATE`, `RECEIVE_BOOT_COMPLETED`, and the flavor dynamic-receiver permission.
- **Providers/authorities:** unchanged, including `androidx.core.content.FileProvider` authority `com.paperfactory.erp.paper_factory_mobile.licensetest.apk_provider` (`exported=false`, `grantUriPermissions=true`), image-picker provider, and AndroidX Startup provider.
- **Background components:** unchanged, including WorkManager foreground/job services, initialization provider, boot/reschedule receiver, and diagnostics receiver.
- **Application configuration:** unchanged, including `android:allowBackup="false"` and absence of backup agent/data-extraction rules or cleartext override.
- **SDK / ABI / exported-component settings:** unchanged.

Evidence: `evidence/aapt_permissions_phase11.txt`, empty `evidence/permissions_diff_vs_phase9.txt` and `evidence/permissions_diff_vs_original.txt`, plus `evidence/aapt_badging_phase11.txt` and `evidence/badging_diff_vs_phase9.txt`.

### Package Manager in-place update eligibility (static)

Statically, the candidate satisfies the in-place update conditions against the installed `.licensetest` baseline:

- same application ID;
- same signing certificate (`c09e2fcf...30b11`) and v2 signing scheme;
- `versionCode 4 > 3`;
- same min/target SDK and supported ABIs;
- unchanged manifest/application configuration apart from version attributes;
- release (non-debuggable) build with unchanged permissions.

**Actual Package Manager install/update is not verified** because no device command or install was permitted in Phase 11. See Section 12.

---

## 8. Comparison with Original Installed APK

| Property | Original baseline | Phase 11 candidate |
|---|---:|---:|
| Size | `69,610,922` bytes | `69,660,414` bytes |
| SHA-256 | `a3903cfe39d601887bde0d1901129e9e2da56096ea3bb87efc5fe515bcf2204d` | `654ea6cb7fcf7077fe5e31b10849d3a400a3050492ceaff2d78421d050293a2e` |
| ZIP entries | `601` | `601` |
| Added entries | — | `0` |
| Removed entries | — | `0` |
| Unchanged entries | — | `592` |
| Changed entries | — | `9` (all classified below) |

### Changed entries vs original (all expected, inherited from Phase 9 except manifest version)

| ZIP entry | Change | Classification |
|---|---|---|
| `AndroidManifest.xml` | Only `versionCode 3→4`, `versionName 1.0.2→1.0.3` | **EXPECTED DIFFERENCE — Phase 11 version metadata** |
| `classes.dex` | `dexdump` class/method diff: **+26 classes, +79 methods, 0 removed**, all under `com.baseflow.permissionhandler.*` (permission_handler plugin). DEX header `string_ids_size` `51,145→51,391`, `class_defs_size` `6,955→6,981`, `method_ids_size` `57,895→58,001`. | **EXPECTED DIFFERENCE — inherited Phase 9 dependency/plugin integration; byte-identical to Phase 9** |
| `classes2.dex` | No DEX class or method definitions added/removed by `dexdump`; header `string_ids_size` `45,006→45,008`, `method_ids_size` `60,106→60,107`. `GeneratedPluginRegistrant` (in `classes2.dex`) gains `PermissionHandlerPlugin` / `permission_handler` references. | **EXPECTED DIFFERENCE — inherited Phase 9 plugin registration update; byte-identical to Phase 9** |
| `lib/arm64-v8a/libapp.so` | Same size (`9,241,480`), content changed; contains current Dart/AOT implementation (`PRAGMA user_version = 23`, v23 migration, current lease/DB code). | **EXPECTED DIFFERENCE — inherited Phase 9 application build; byte-identical to Phase 9** |
| `lib/armeabi-v7a/libapp.so` | Size `10,207,816→10,240,584`, content changed; same inherited v23 implementation. | **EXPECTED DIFFERENCE — inherited Phase 9 build; byte-identical to Phase 9** |
| `lib/x86_64/libapp.so` | Same size (`9,503,624`), content changed; same inherited v23 implementation. | **EXPECTED DIFFERENCE — inherited Phase 9 build; byte-identical to Phase 9** |
| `assets/dexopt/baseline.prof` | Size `1,367→1,364`, regenerated baseline profile. | **EXPECTED DIFFERENCE — inherited Phase 9 build-generated artifact; byte-identical to Phase 9** |
| `assets/dexopt/baseline.profm` | Same size (`153`), regenerated profile metadata. | **EXPECTED DIFFERENCE — inherited Phase 9 build-generated artifact; byte-identical to Phase 9** |
| `assets/flutter_assets/NOTICES.Z` | Size `102,013→102,143`; decompressed license notices `31,859→31,900` lines. Added headings include `fixnum`, `permission_handler` (plus Android/Apple/HTML/platform-interface/Windows variants), and `uuid`. | **EXPECTED DIFFERENCE — inherited Phase 9 dependency license notices; byte-identical to Phase 9** |

No other ZIP entry differs from original: all `485` Android resource entries, all remaining Flutter assets (`7` of `8`), all remaining native libraries (`9` of `12`), all `74` META-INF entries, and other entries are byte-identical.

`apk_comparison.json` records full per-entry hashes/sizes; `apk_comparison_summary.txt` records the diff summary; `dex_diff_raw.txt` records the DEX class/method comparison.

---

## 9. Comparison with Verified Phase 9 APK

| Property | Phase 9 verified | Phase 11 candidate |
|---|---:|---:|
| Size | `69,660,418` bytes | `69,660,414` bytes (`-4` bytes) |
| SHA-256 | `2b1170315e10a05e44601630cff0eda811635569d9cc2a9ca71a5f585893b20c` | `654ea6cb7fcf7077fe5e31b10849d3a400a3050492ceaff2d78421d050293a2e` |
| ZIP entries | `601` | `601` |
| Added / removed entries | — | `0` / `0` |
| Unchanged entries | — | **`600` of `601` byte-identical** |
| Changed entries | — | **`AndroidManifest.xml` only** |

### The single Phase 9 → Phase 11 entry difference

- `AndroidManifest.xml`: both entries are `13,360` bytes uncompressed; compressed size changes `3,280→3,279`; SHA-256 changes `231361f7...d68352` → `a6b51c1f...72f8`.
- `aapt dump xmltree` diff contains **only** the two version attributes shown in Section 7.
- File size difference of `-4` bytes is consistent with manifest recompression and realignment/re-signing; no ZIP entry was added, removed, or changed outside the manifest.

### Parity consequences

Because every other ZIP entry is byte-identical to Phase 9:

- Dart AOT application code (`libapp.so`, all three ABIs) is identical — including database v23 logic, lease/device-binding logic, App Updates logic, backup/restore logic, and embedded license configuration.
- `classes.dex` and `classes2.dex` are identical — including plugin registration and all native Android channels.
- All Flutter assets, Android resources/localization, fonts, shaders, native libraries, manifest components, permissions, and provider configuration are identical.
- DEX `dexdump` comparison confirms **0 added / 0 removed classes and 0 added / 0 removed methods** from Phase 9 to Phase 11 in both `classes.dex` and `classes2.dex`; DEX SHA-256 values are identical.

**Result:** No unexplained difference exists between Phase 9 and the Phase 11 candidate. Its ZIP entry content differs from the verified Phase 9 baseline only by version metadata (`AndroidManifest.xml`), while the APK Signing Block was necessarily regenerated to sign the changed manifest.

---

## 10. Unexpected Differences and Classification

### VERIFIED

- New APK exists at `mobile/artifacts/phase11-rc/app-licensetest-release.apk`, size `69,660,414` bytes, SHA-256 `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E`.
- Build completed with exit code `0`; exact command and timestamps recorded.
- APK signature verifies (`apksigner`: `Verifies`, v2 true); signer certificate SHA-256 is exactly `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11`, identical to original and Phase 9.
- Application ID is exactly `com.paperfactory.erp.paper_factory_mobile.licensetest`.
- `aapt` reports `versionCode=4`, `versionName=1.0.3`; `versionCode` is strictly greater than original/installed `3`.
- Manifest tree differs from original and Phase 9 only in `versionCode` and `versionName`.
- Permissions, providers/authorities, SDK levels, ABIs, launch activity, and application configuration are unchanged.
- Phase 9 → Phase 11 ZIP diff: 600/601 entries byte-identical; only `AndroidManifest.xml` changed.
- DEX classes/methods are identical to Phase 9; original → candidate DEX differences are limited to the inherited permission_handler plugin integration (`+26` classes / `+79` methods in `classes.dex`, all under `com.baseflow.permissionhandler.*`; no DEX class/method definitions added or removed in `classes2.dex`).
- The five lease trust configuration values appear identically in `lib/arm64-v8a/libapp.so` of original, Phase 9, and Phase 11; schema-v23 strings (`PRAGMA user_version = 23` and the `production_line` migration) appear in Phase 9 and Phase 11 and are absent from original. All three `libapp.so` entries are byte-identical between Phase 9 and Phase 11.
- Base original and Phase 9 APK hashes remain unchanged.
- Git status snapshot before and after is identical (`344` entries); the only tracked content change intentionally made was the authorized `pubspec.yaml` version line, and no pre-existing status entry was removed, reverted, or cleaned.

### EXPECTED DIFFERENCE

- `AndroidManifest.xml`: `versionCode 3→4` and `versionName 1.0.2→1.0.3` (intentional release metadata).
- APK size/hash changes due to manifest/version modification and re-signing.
- Original → Phase 11 differences in `classes.dex`, `classes2.dex`, baseline profiles, `NOTICES.Z`, and `libapp.so` are all inherited from the verified Phase 9 baseline and are byte-identical to Phase 9 in Phase 11.
- Generated local/tool artifacts (`local.properties`, `GeneratedPluginRegistrant.java`, `.gradle`, `build/`, ephemeral lock files) were refreshed by the build and are gitignored/non-production-source; no plugin or dependency list changed.
- Build-tool/Java/Gradle warnings in `build_output.txt` are non-fatal toolchain warnings, not APK or source changes.

### UNEXPECTED DIFFERENCE

**None.** No unexplained source, manifest, permission, provider, resource, asset, DEX, native-library, plugin, signing, or embedded-configuration difference was found.

### NOT VERIFIED — REQUIRES DEVICE TEST

The following remain intentionally outside Phase 11 because they require device mutation/authorization:

- Actual in-place Package Manager update over installed `.licensetest` original APK on the protected SM-A037F (or approved test device).
- Runtime database v18 → v23 migration on the device's real database and first-launch behavior.
- Survival/readability of lease envelope, factory binding, revocation marker, secure storage, and AndroidKeyStore device key across the in-place update.
- Runtime WorkManager task preservation/execution after update.
- App Updates download/install flow on device (including user grant of `REQUEST_INSTALL_PACKAGES` / unknown-sources and system installer confirmation).
- Backup/restore smoke test with encrypted `.mfb` and optional Drive path.
- Runtime/visual equivalence and production-flavor build/signing; static parity is not claimed as 100% runtime or visual proof.

---

## 11. UI and Business-Logic Preservation Audit

| Area | Changed in Phase 11? | Evidence |
|---|---|---|
| UI screens, layouts, colors, themes, design tokens | **No** | Before/after source diff is one line in `pubspec.yaml`; git status before/after identical; mtime scan shows no `mobile/lib` source modifications; candidate UI-bearing AOT/resource entries byte-identical to Phase 9. |
| Localization files / compiled l10n | **No** | `mobile/lib/l10n/**` untouched; all Android resources (`485` entries, including `resources.arsc`) and all Flutter assets except inherited `NOTICES.Z` unchanged from original, and all assets including `NOTICES.Z` identical to Phase 9. |
| Business logic / services | **No** | `mobile/lib/**` untouched; all `libapp.so` ABIs byte-identical to Phase 9. |
| Database schema/migrations | **No** | `mobile/lib/data/local_database.dart` SHA-256 remains `75D961F95AEAC498F678DC04A0B8606A04C1FC472007F993CD8F93C16FCF5924`; `local_business_repository.dart` remains `2B3518564183F7EEAB9225F1E10670B8B153A4788719FC2CFBB7CACF35CA36B6` (both match Phase 10). |
| Android native/Kotlin logic | **No** | All DEX entries byte-identical to Phase 9; manifest only version fields. |
| Permissions / manifest behavior | **No** | Complete `xmltree` diff only version attributes; permission diff empty. |
| Dependencies / plugin list | **No** | `pubspec.lock` mtime unchanged from pre-Phase-11; generated registrant lists same 10 plugins; DEX identical to Phase 9. |
| Test files | **No** | No tests modified or rerun. |

**Functional baseline:** Phase 9/Phase 10 full-suite result remains **578 passed, 5 skipped, 0 failed** and Phase 10 isolated migration result remains **3 passed, 0 failed**. Neither suite was rerun in Phase 11 because the candidate is a version-only build and the direct build/static parity checks above show no implementation change.

---

## 12. Remaining Risks and Limitations

1. **No device upgrade was performed.** Static compatibility and the earlier Phase 10 isolated migration tests do not replace an actual on-device in-place upgrade. Schedule the controlled upgrade/backup smoke test under separate explicit authorization.
2. **Test-release signing only.** The candidate is signed by the `.licensetest` test-release key `c09e2fcf...30b11` and targets `com.paperfactory.erp.paper_factory_mobile.licensetest`. No production-flavor APK or production-key signing was performed. Replacing the package ID or key would break in-place update/data continuity.
3. **Runtime/visual equivalence is not claimed.** Binary parity to Phase 9 for all non-manifest entries plus unchanged version-only source is strong static evidence, but runtime behavior after package update and rendering equivalence were not exercised.
4. **Server publication not performed.** The APK is ready for separate review; uploading it to the update service or publishing metadata so App Updates offers code 4 is outside this phase.
5. **Android OS backup remains disabled by design.** Recovery still depends on app-level encrypted `.mfb` backup and password handling described in Phase 10; device backup/restore was not re-tested.
6. **Frozen legacy constant left unchanged per scope.** `mobile/lib/config/license_config.dart` still carries legacy `appVersionCode = 1` / `appVersionName = '1.0.0'`. It is not the Android package version authority and Phase 11 did not modify application source to preserve strict scope. Phase 10's App Updates inspection shows update eligibility uses the package/channel and Android platform version code (`serverVersionCode > installedVersionCode`).
7. **Build-tool warnings.** Java native-access and Kotlin Gradle Plugin migration warnings were emitted by the current toolchain/plugins; the build succeeded and APK inspection found no corresponding artifact anomaly.
8. **Pre-existing worktree state.** The repository retains 344 pre-existing porcelain status entries; no status entry was removed, reverted, staged, or cleaned in Phase 11, and no destructive Git command was run.

---

## 13. Phone Safety Confirmation

- No ADB command was run in Phase 11.
- The new APK was **not installed**.
- The existing application was **not updated, uninstalled, launched, force-stopped, cleared, or modified**.
- No private app database, lease/secure-storage data, or device filesystem content was read or exported.
- Original and Phase 9 baseline APK hashes were recomputed from repository artifacts only and remain unchanged.
- Device upgrade testing is deferred to a separate explicitly authorized phase.

---

## 14. Evidence Inventory

All supporting evidence is under `mobile/artifacts/phase11-rc/evidence/`:

| File | Purpose |
|---|---|
| `pre_change_baseline.txt` | Pre-change HEAD/status/baseline hashes and authoritative version determination |
| `pubspec.yaml.before.txt` | Exact pubspec contents before Phase 11 edit |
| `version_change_diff.txt` | One-line diff and raw SHA-256 hashes of the before/after pubspec files |
| `git_status_before.txt`, `git_status_after_build.txt`, `git_status_after.txt` | Git status snapshots (`344` entries, zero diff) |
| `build_result.txt`, `build_output.txt` | Exact expanded build command, timestamps, exit code, full transcript |
| `apk_comparison.json`, `apk_comparison_summary.txt` | Full entry-level checksums, sizes, categories, embedded config scan, comparisons |
| `inspect_phase11.py` | Read-only APK inspection/comparison script used to generate the JSON |
| `inspect_dex_diff.py`, `dex_diff_raw.txt`, `dex_diff_summary.txt` | DEX class/method comparison, raw per-class/method diff, and parsed summary |
| `apksigner_phase11.txt`, `.err` | Signature verification and certificate details |
| `aapt_badging_phase11.txt`, `aapt_permissions_phase11.txt` | Package/version/SDK/ABI and permission dumps |
| `manifest_xmltree_phase11.txt`, `manifest_diff_vs_phase9.txt`, `manifest_diff_vs_original.txt` | Merged manifest tree and exact attribute diffs |
| `badging_diff_vs_phase9.txt`, `permissions_diff_vs_phase9.txt`, `permissions_diff_vs_original.txt` | Comparison diffs (permission diffs empty) |
| `embedded_config_summary.txt` | Embedded lease/schema/config string presence across original/phase 9/phase 11 |
| `generated_files_audit.txt` | Generated/ignored file classification |
| `app-licensetest-release.apk` (parent directory) | New release candidate APK |
| `PHASE11_RELEASE_CANDIDATE_REPORT.md` (parent directory) | This report |

---

## 15. Git Status Before and After

- **Before:** 344 porcelain entries (`98` modified, `246` untracked) — `evidence/git_status_before.txt`.
- **After build and artifact creation:** 344 porcelain entries (`98` modified, `246` untracked) — `evidence/git_status_after_build.txt`.
- **Final after report/evidence:** 344 porcelain entries (`98` modified, `246` untracked) — `evidence/git_status_after.txt`.
- `Compare-Object` between before and after snapshots: **0 differences**.
- Reason the Phase 11 `pubspec.yaml` one-line delta does not add a new status entry: `mobile/pubspec.yaml` was already a pre-existing modified file (HEAD had `version: 1.0.0+1`; pre-Phase-11 working tree had `1.0.2+3`; Phase 11 changed it to `1.0.3+4`). The precise delta is recorded separately in `version_change_diff.txt`.
- New files under `mobile/artifacts/phase11-rc/` sit inside the pre-existing untracked `mobile/artifacts/` tree and do not change the porcelain summary.
- No staging, committing, resetting, cleaning, checking out, restoring, or stashing was performed.

---

## 16. Final Verdict

**RELEASE CANDIDATE VERIFIED — READY FOR SEPARATE REVIEW**

- Authorized change: **`mobile/pubspec.yaml` only — `version: 1.0.2+3` → `version: 1.0.3+4`**.
- Build: **exit 0**, Flutter `3.47.8`, `.licensetest` release, same signing config and lease trust defines as the verified Phase 9 build.
- New APK: `mobile/artifacts/phase11-rc/app-licensetest-release.apk`, `69,660,414` bytes, SHA-256 `654EA6CB7FCF7077FE5E31B10849D3A400A3050492CEAFF2D78421D050293A2E`.
- Signing: **Verifies**, APK Signature Scheme v2, certificate SHA-256 `C09E2FCF53EA7A12C5F3F5367A9DCD41086719E35D7DA34665AEADEFF8B30B11` — identical to original and Phase 9.
- Package/version: `com.paperfactory.erp.paper_factory_mobile.licensetest`, `versionName=1.0.3`, `versionCode=4` (strictly newer than installed 3).
- Comparison:
  - **Original:** 601 vs 601 entries; 0 added/removed; 9 changed — all explained by version metadata or inherited verified Phase 9 application/plugin build changes.
  - **Phase 9:** 600/601 entries byte-identical; only `AndroidManifest.xml` differs, and only in the two version attributes.
- Unexpected differences: **none**.
- Report: `mobile/artifacts/phase11-rc/PHASE11_RELEASE_CANDIDATE_REPORT.md` (this file).
- Phone: **untouched; no install and no ADB command**.
- Remaining device/runtime validation is explicitly listed in Section 12 and must occur under separate authorization before broad rollout.
