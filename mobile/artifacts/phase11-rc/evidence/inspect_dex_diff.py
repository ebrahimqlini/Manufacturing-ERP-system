#!/usr/bin/env python3
"""Read-only DEX class/method parity check using Android build-tools dexdump.

Extracts classes.dex/classes2.dex into a temporary directory, runs dexdump, and
compares class descriptors and method name/type entries for the baseline APKs
and the Phase 11 release candidate. No device access and no APK modification.
"""

from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

MOBILE = Path(__file__).resolve().parents[3]
APKS = {
    "original": MOBILE / "artifacts/parity-original-baseline/base.apk",
    "phase9": MOBILE / "artifacts/phase9-verified/app-licensetest-release.apk",
    "phase11": MOBILE / "artifacts/phase11-rc/app-licensetest-release.apk",
}
DEXDUMP = (
    Path(os.environ["LOCALAPPDATA"])
    / "Android/Sdk/build-tools/36.0.0/dexdump.exe"
)


def parse_dex(dexdump: Path, dex_path: Path) -> dict:
    header_r = subprocess.run([str(dexdump), "-f", str(dex_path)], capture_output=True)
    header_text = header_r.stdout.decode("utf-8", errors="replace")
    header = {}
    for line in header_text.splitlines():
        m = re.match(
            r"^(magic|checksum|signature|file_size|string_ids_size|"
            r"type_ids_size|proto_ids_size|field_ids_size|method_ids_size|"
            r"class_defs_size)\s*:\s*(.*)$",
            line.strip(),
        )
        if m and m.group(1) not in header:
            header[m.group(1)] = m.group(2).strip()

    dump_r = subprocess.run([str(dexdump), str(dex_path)], capture_output=True)
    text = dump_r.stdout.decode("utf-8", errors="replace")
    classes: set[str] = set()
    methods: set[tuple[str, str, str]] = set()
    in_methods = False
    cur_class = None
    pending_name = None
    for line in text.splitlines():
        if line.startswith("  Class descriptor  : "):
            m = re.search(r"'([^']*)'", line)
            cur_class = m.group(1) if m else None
            if cur_class:
                classes.add(cur_class)
            in_methods = False
            pending_name = None
        elif line.startswith("  Direct methods") or line.startswith("  Virtual methods"):
            in_methods = True
            pending_name = None
        elif re.match(
            r"^  (Static fields|Instance fields|Interfaces|Source file|Annotations|Class #)",
            line,
        ):
            if not line.startswith("  Class #"):
                in_methods = False
            pending_name = None
        elif in_methods and line.strip().startswith("name") and ":" in line:
            m = re.search(r"name\s*:\s*'([^']*)'", line)
            if m:
                pending_name = m.group(1)
        elif in_methods and line.strip().startswith("type") and ":" in line:
            m = re.search(r"type\s*:\s*'([^']*)'", line)
            if m and pending_name is not None and cur_class:
                methods.add((cur_class, pending_name, m.group(1)))
                pending_name = None
    return {
        "sha256": hashlib.sha256(dex_path.read_bytes()).hexdigest(),
        "header": header,
        "classes": classes,
        "methods": methods,
    }


def main() -> None:
    import zipfile

    temp_dir = Path(tempfile.mkdtemp(prefix="phase11_dex_"))
    try:
        results: dict[str, dict[str, dict]] = {}
        for label, apk in APKS.items():
            results[label] = {}
            with zipfile.ZipFile(apk) as z:
                for dex_name in ("classes.dex", "classes2.dex"):
                    out = temp_dir / f"{label}_{dex_name}"
                    out.write_bytes(z.read(dex_name))
                    results[label][dex_name] = parse_dex(DEXDUMP, out)
                    info = results[label][dex_name]
                    print(
                        f"{label} {dex_name}: sha256={info['sha256']} "
                        f"classes={len(info['classes'])} methods={len(info['methods'])} "
                        f"header={info['header']}"
                    )

        for source, target in (("phase9", "phase11"), ("original", "phase11")):
            for dex_name in ("classes.dex", "classes2.dex"):
                a = results[source][dex_name]
                b = results[target][dex_name]
                added_classes = sorted(b["classes"] - a["classes"])
                removed_classes = sorted(a["classes"] - b["classes"])
                added_methods = sorted(b["methods"] - a["methods"])
                removed_methods = sorted(a["methods"] - b["methods"])
                print(f"\n=== {source} -> {target} {dex_name}")
                print(f"classes add {len(added_classes)} remove {len(removed_classes)}")
                for item in added_classes:
                    print(f"  +C {item}")
                for item in removed_classes:
                    print(f"  -C {item}")
                print(f"methods add {len(added_methods)} remove {len(removed_methods)}")
                for cls, name, typ in added_methods:
                    print(f"  +M ({cls}, {name}, {typ})")
                for cls, name, typ in removed_methods:
                    print(f"  -M ({cls}, {name}, {typ})")
    finally:
        shutil.rmtree(temp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
