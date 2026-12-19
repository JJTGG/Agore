#!/usr/bin/env python3
"""Validate an extracted recovery bundle entirely offline."""
import hashlib
import json
from pathlib import Path
import sys


def digest(p):
    h = hashlib.sha256()
    with p.open("rb") as f:
        while b := f.read(1024 * 1024):
            h.update(b)
    return h.hexdigest()


def files(root):
    items = {}
    for p in sorted(root.rglob("*")):
        if p.is_symlink():
            raise ValueError("Unexpected symbolic link")
        if p.is_file() and p.name != "checksums.json":
            items[p.relative_to(root).as_posix()] = digest(p)
    return items


def check(root):
    required = ["roles.sql","schema.sql","data.sql","history_schema.sql","history_data.sql",
                "managed-schema-diff.sql","managed-schema-reference.sql","source-counts.json","storage-inventory.json","storage-manifest.json",
                "recovery-metadata.json","checksums.json"]
    for item in required:
        if not (root / item).is_file():
            raise ValueError("Missing bundle component")
    if json.loads((root / "checksums.json").read_text()) != files(root):
        raise ValueError("Bundle checksum mismatch")
    inventory = json.loads((root / "storage-inventory.json").read_text())
    manifest = json.loads((root / "storage-manifest.json").read_text())
    if len(inventory) != len(manifest):
        raise ValueError("Incomplete object inventory")
    index = {(entry["bucket"], entry["name"]): entry for entry in inventory}
    if len(index) != len(inventory):
        raise ValueError("Duplicate inventory entries")
    for item in manifest:
        src = index.pop((item["bucket"], item["name"]))
        if any(item[k] != v for k, v in src.items()):
            raise ValueError("Manifest differs from source inventory")
        name = item["file"]
        if len(name) != 64 or any(c not in "0123456789abcdef" for c in name):
            raise ValueError("Invalid object file identifier")
        p = root / "storage-objects" / name
        if p.stat().st_size != item["bytes"] or digest(p) != item["sha256"]:
            raise ValueError("Storage object integrity failure")
    if index:
        raise ValueError("Missing storage objects")
    print(f"Encryption round-trip and checksum validation passed ({len(manifest)} objects).")


if __name__ == "__main__":
    try:
        mode = sys.argv[1]
        root = Path(sys.argv[2])
        if mode == "write":
            (root / "checksums.json").write_text(json.dumps(files(root), sort_keys=True))
        elif mode == "verify":
            check(root)
        else:
            raise ValueError("Unknown command")
    except Exception:
        print("Recovery bundle validation failed.", file=sys.stderr)
        sys.exit(1)
