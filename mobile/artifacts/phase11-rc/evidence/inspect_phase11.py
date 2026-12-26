#!/usr/bin/env python3
"""Read-only Phase 11 APK inspection and parity comparison.

Compares the Phase 11 release candidate against the installed-original baseline
APK and the verified Phase 9 APK. Does not modify any APK or connect to a device.
"""

from __future__ import annotations

import hashlib
import json
import re
import struct
import zipfile
from collections import Counter
from pathlib import Path


MOBILE = Path(__file__).resolve().parents[3]
ROOT = MOBILE.parent
HERE = Path(__file__).resolve().parent
APKS = {
    "original": MOBILE / "artifacts/parity-original-baseline/base.apk",
    "phase9": MOBILE / "artifacts/phase9-verified/app-licensetest-release.apk",
    "phase11": MOBILE / "artifacts/phase11-rc/app-licensetest-release.apk",
}

CONFIG_NEEDLES = [
    "manufacturing-erp-license-server",
    "https://paperfactory-license.shares.zrok.io",
    "MCowBQYDK2VwAyEAybg615WO2qG15dAi2chIdUFAVz0nqx+7fsMUAAfPZfw=",
    "35c09f37151d7168ba17ae35dbbbed07aacc0dbf10b9365c5d2be2d7291fa64f",
    "ed25519:35c09f37151d7168ba17ae35dbbbed07",
    "PRAGMA user_version = 23",
    "ALTER TABLE production_orders ADD COLUMN production_line",
    "paperfactory.lease.envelope.v1",
    "paperfactory.factory.binding.v1",
    "paperfactory.license.revoked.v1",
]


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def category(name: str) -> str:
    if name == "AndroidManifest.xml":
        return "manifest"
    if re.fullmatch(r"classes\d*\.dex", name):
        return "dex"
    if name.startswith("lib/") and name.endswith(".so"):
        return "native_libraries"
    if name.startswith("assets/flutter_assets/"):
        return "flutter_assets"
    if name.startswith("assets/dexopt/"):
        return "baseline_profiles"
    if name == "resources.arsc" or name.startswith("res/"):
        return "android_resources"
    if name.startswith("META-INF/"):
        return "meta_inf"
    return "other"


def dex_header(data: bytes) -> dict:
    (
        file_size,
        header_size,
        _endian,
        _link_size,
        _link_off,
        _map_off,
        string_ids_size,
        _string_ids_off,
        type_ids_size,
        _type_ids_off,
        proto_ids_size,
        _proto_ids_off,
        field_ids_size,
        _field_ids_off,
        method_ids_size,
        _method_ids_off,
        class_defs_size,
        _class_defs_off,
        _data_size,
        _data_off,
    ) = struct.unpack_from("<20I", data, 32)
    return {
        "magic": data[:8].decode("ascii", errors="replace").rstrip("\0"),
        "checksum": data[8:12].hex(),
        "signature": data[12:32].hex(),
        "file_size": file_size,
        "header_size": header_size,
        "string_ids_size": string_ids_size,
        "type_ids_size": type_ids_size,
        "proto_ids_size": proto_ids_size,
        "field_ids_size": field_ids_size,
        "method_ids_size": method_ids_size,
        "class_defs_size": class_defs_size,
        "sha256": sha256_bytes(data),
    }


def inspect_apk(path: Path) -> dict:
    full_bytes = path.read_bytes()
    entries: dict[str, dict] = {}
    duplicate_names: list[str] = []
    category_counts: Counter[str] = Counter()
    libapp_strings: dict[str, list[str]] | None = None
    dex_headers: dict[str, dict] = {}
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        duplicate_names = sorted(name for name, count in Counter(names).items() if count > 1)
        for name in names:
            data = z.read(name)
            info = z.getinfo(name)
            entries[name] = {
                "size": info.file_size,
                "compressed_size": info.compress_size,
                "compress_type": info.compress_type,
                "crc32": f"{info.CRC:08x}",
                "sha256": sha256_bytes(data),
                "category": category(name),
            }
            category_counts[category(name)] += 1
            if re.fullmatch(r"classes\d*\.dex", name):
                dex_headers[name] = dex_header(data)
            if name == "lib/arm64-v8a/libapp.so":
                libapp_strings = [
                    m.group(0).decode("ascii", errors="replace")
                    for m in re.finditer(rb"[\x20-\x7e]{5,}", data)
                ]
    config_hits: dict[str, dict] = {}
    if libapp_strings is not None:
        unique_strings = list(dict.fromkeys(libapp_strings))
        for needle in CONFIG_NEEDLES:
            hits = [s for s in unique_strings if needle in s]
            config_hits[needle] = {
                "occurrence_count": len(hits),
                "sample": hits[0][:500] if hits else None,
            }
    return {
        "path": path.relative_to(ROOT).as_posix(),
        "size": len(full_bytes),
        "sha256": sha256_bytes(full_bytes),
        "zip_entry_count": len(entries),
        "duplicate_entry_names": duplicate_names,
        "category_counts": dict(sorted(category_counts.items())),
        "entries": entries,
        "dex_headers": dex_headers,
        "embedded_config_libapp_arm64": config_hits,
    }


def compare(a: dict, b: dict) -> dict:
    ea, eb = a["entries"], b["entries"]
    added = sorted(set(eb) - set(ea))
    removed = sorted(set(ea) - set(eb))
    changed = sorted(n for n in set(ea) & set(eb) if ea[n]["sha256"] != eb[n]["sha256"])
    return {
        "from": a["path"],
        "to": b["path"],
        "added_entries": added,
        "removed_entries": removed,
        "unchanged_entry_count": len(set(ea) & set(eb)) - len(changed),
        "changed_entries": [
            {
                "name": n,
                "category": eb[n]["category"],
                "from_size": ea[n]["size"],
                "to_size": eb[n]["size"],
                "from_sha256": ea[n]["sha256"],
                "to_sha256": eb[n]["sha256"],
            }
            for n in changed
        ],
    }


def main() -> None:
    inspected = {label: inspect_apk(path) for label, path in APKS.items()}
    result = {
        "note": "Read-only static inspection. No device/ADB operations and no APK modifications.",
        "apks": inspected,
        "comparisons": {
            "phase9_to_phase11": compare(inspected["phase9"], inspected["phase11"]),
            "original_to_phase11": compare(inspected["original"], inspected["phase11"]),
            "original_to_phase9": compare(inspected["original"], inspected["phase9"]),
        },
    }
    out = HERE / "apk_comparison.json"
    out.write_text(json.dumps(result, indent=2), encoding="utf-8")

    print(f"wrote {out.relative_to(ROOT).as_posix()} ({out.stat().st_size} bytes)")
    for label, info in inspected.items():
        print(
            f"{label}: size={info['size']} sha256={info['sha256']} "
            f"entries={info['zip_entry_count']} categories={info['category_counts']}"
        )
        for dex_name, header in info["dex_headers"].items():
            print(
                f"  {dex_name}: sha256={header['sha256']} classes={header['class_defs_size']} "
                f"methods={header['method_ids_size']} strings={header['string_ids_size']}"
            )
        missing = [n for n, h in info["embedded_config_libapp_arm64"].items() if h["occurrence_count"] == 0]
        print(f"  embedded config needles missing: {missing}")
    for key, diff in result["comparisons"].items():
        print(
            f"{key}: added={len(diff['added_entries'])} removed={len(diff['removed_entries'])} "
            f"changed={len(diff['changed_entries'])} unchanged={diff['unchanged_entry_count']}"
        )
        for item in diff["changed_entries"]:
            print(f"  changed {item['category']}: {item['name']} ({item['from_size']} -> {item['to_size']})")


if __name__ == "__main__":
    main()
