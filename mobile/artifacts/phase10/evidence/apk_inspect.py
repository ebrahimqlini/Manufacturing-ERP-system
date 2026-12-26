import hashlib
import json
import os
import re
import sys
import zipfile

APKS = {
    "original": r"mobile/artifacts/parity-original-baseline/base.apk",
    "phase8": r"mobile/artifacts/phase8-verified/app-licensetest-release.apk",
    "phase9": r"mobile/artifacts/phase9-verified/app-licensetest-release.apk",
}
NEEDLES = [
    "production_line",
    "production_lines",
    "production_material_waste",
    "production_material_issues",
    "production_cost_snapshots",
    "last_purchase_cost_history",
    "cashbox",
    "submission_key",
    "platform_admin_settings",
    "No local database migration",
    "Refusing to downgrade",
    "schemaVersion",
    "boms",
    "purchase_orders_v20",
    "created_at",
    "local_database.dart",
    "paperfactory/device_key",
    "paperfactory/app_update",
    "paperfactory/backup_saf",
    "paperfactory/workmanager",
    "flutter_secure_storage",
]

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def safe_strings(data):
    return [m.group(0).decode("ascii", "replace") for m in re.finditer(rb"[\x20-\x7e]{5,}", data)]

out = {"apks": {}}
all_strings = {}
for label, path in APKS.items():
    z = zipfile.ZipFile(path)
    names = z.namelist()
    info = {
        "path": path,
        "size": os.path.getsize(path),
        "sha256": sha256_file(path),
        "entry_count": len(names),
        "entries": [],
    }
    for zi in z.infolist():
        info["entries"].append({
            "name": zi.filename,
            "size": zi.file_size,
            "compressed_size": zi.compress_size,
            "crc": zi.CRC,
        })
    entry_strings = {}
    for zi in z.infolist():
        if zi.file_size > 60000000:
            continue
        data = z.read(zi.filename)
        if zi.filename.endswith(".so") or zi.filename.endswith(".dex") or "assets/flutter_assets" in zi.filename or zi.filename == "AndroidManifest.xml":
            strings = safe_strings(data)
            entry_strings[zi.filename] = strings
    matches = {}
    for needle in NEEDLES:
        hits = []
        for entry_name, strings in entry_strings.items():
            for s in strings:
                if needle in s:
                    hits.append({"entry": entry_name, "text": s[:500]})
                    if len(hits) >= 20:
                        break
            if len(hits) >= 20:
                break
        matches[needle] = {"count_sample": len(hits), "samples": hits[:10]}
    info["needle_matches"] = matches
    # Focused libapp tables/strings.
    libapp_name = next((n for n in names if n.endswith("libapp.so")), None)
    if libapp_name:
        libapp = z.read(libapp_name)
        lib_strings = safe_strings(libapp)
        info["libapp_entry"] = libapp_name
        info["libapp_size"] = len(libapp)
        info["libapp_sql_samples"] = [s for s in lib_strings if "CREATE TABLE" in s or "ALTER TABLE" in s or "PRAGMA" in s][:80]
        info["libapp_migration_samples"] = [s for s in lib_strings if "migration" in s.lower() or "schemaVersion" in s or "user_version" in s][:80]
    out["apks"][label] = info
    all_strings[label] = entry_strings

# Compare zip entry manifests and sizes.
base = out["apks"]["original"]
for other in ("phase8", "phase9"):
    o = out["apks"][other]
    base_map = {e["name"]: e for e in base["entries"]}
    other_map = {e["name"]: e for e in o["entries"]}
    added = sorted(set(other_map) - set(base_map))
    removed = sorted(set(base_map) - set(other_map))
    changed = sorted(n for n in set(base_map) & set(other_map)
                     if base_map[n]["size"] != other_map[n]["size"] or base_map[n]["crc"] != other_map[n]["crc"])
    o["compare_to_original"] = {"added": added, "removed": removed, "changed": changed}

# Compare string sets in libapp.so and classes*.dex.
for other in ("phase8", "phase9"):
    base_entries = all_strings["original"]
    other_entries = all_strings[other]
    diff = {}
    for name in sorted(set(base_entries) | set(other_entries)):
        a = set(base_entries.get(name, []))
        b = set(other_entries.get(name, []))
        if a != b:
            diff[name] = {
                "only_original_count": len(a - b),
                "only_other_count": len(b - a),
                "only_original_sample": sorted(a - b)[:40],
                "only_other_sample": sorted(b - a)[:40],
            }
    out["apks"][other]["string_diff_vs_original"] = diff

out_path = "mobile/artifacts/phase10/evidence/apk_inspection.json"
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(out, f, indent=2, ensure_ascii=False)
print("wrote", out_path)
for label in ("original", "phase8", "phase9"):
    i = out["apks"][label]
    print(label, i["size"], i["sha256"], i["entry_count"])
    if "compare_to_original" in i:
        c = i["compare_to_original"]
        print("  added", len(c["added"]), c["added"][:15])
        print("  removed", len(c["removed"]), c["removed"][:15])
        print("  changed", len(c["changed"]), c["changed"][:20])
    if "string_diff_vs_original" in i:
        for k, v in i["string_diff_vs_original"].items():
            print("  stringdiff", k, v["only_original_count"], v["only_other_count"])
