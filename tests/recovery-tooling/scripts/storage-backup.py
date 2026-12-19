#!/usr/bin/env python3
"""Read-only Supabase object export. No object names or secrets in job output."""
import hashlib
import json
import os
from pathlib import Path
import sys
import urllib.error
import urllib.parse
import urllib.request

PROJECT_URL = "https://ixoqeiyjhnfyhmhpptnw.supabase.co"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise RuntimeError("Unexpected Storage redirect")


def validated_path(bucket, name):
    if not isinstance(bucket, str) or not isinstance(name, str):
        raise ValueError("Invalid Storage object identifier")
    if not bucket or "/" in bucket or bucket in (".", "..") or any(
        not s or s in (".", "..") or any(ord(c) < 32 for c in s)
        for s in [bucket, *name.split("/")]
    ):
        raise ValueError("Unsupported object path; manual recovery required")
    return urllib.parse.quote(bucket, safe="") + "/" + urllib.parse.quote(name, safe="/")


def export_objects(inventory, target, secret, opener=None):
    if not secret or "\n" in secret or "\r" in secret:
        raise ValueError("Missing or invalid Storage credential")
    opener = opener or urllib.request.build_opener(NoRedirect())
    target.mkdir(mode=0o700, parents=True, exist_ok=False)
    manifest = []
    seen = set()
    for obj in inventory:
        bucket, name = obj["bucket"], obj["name"]
        path = validated_path(bucket, name)
        filename = hashlib.sha256(json.dumps([bucket, name], ensure_ascii=False,
                                               separators=(",", ":")).encode()).hexdigest()
        if filename in seen:
            raise ValueError("Duplicate Storage inventory entry")
        seen.add(filename)
        headers = {"apikey": secret, "Accept-Encoding": "identity"}
        if not secret.startswith("sb_secret_"):
            headers["Authorization"] = "Bearer " + secret
        req = urllib.request.Request(PROJECT_URL + "/storage/v1/object/authenticated/" + path,
                                     headers=headers, method="GET")
        digest = hashlib.sha256()
        size = 0
        with opener.open(req, timeout=60) as response, (target / filename).open("xb") as out:
            if response.status != 200 or response.geturl() != req.full_url:
                raise RuntimeError("Unexpected Storage response")
            while chunk := response.read(1024 * 1024):
                out.write(chunk)
                size += len(chunk)
                digest.update(chunk)
        expected_size = obj.get("size")
        if expected_size is not None and size != int(expected_size):
            raise ValueError("Storage object size mismatch; repeat with writes paused")
        manifest.append({**obj, "file": filename, "sha256": digest.hexdigest(), "bytes": size})
    return manifest


def main():
    inventory_file, bundle = Path(sys.argv[1]), Path(sys.argv[2])
    inventory = json.loads(inventory_file.read_text())
    manifest = export_objects(inventory, bundle / "storage-objects",
                              os.environ["AGORE_STORAGE_SERVICE_KEY"])
    (bundle / "storage-manifest.json").write_text(json.dumps(manifest, ensure_ascii=False))
    print(f"Storage export validated: {len(manifest)} objects.")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        # The exception can contain object names, URLs or response metadata.
        print("Storage export failed; no sensitive request detail was logged.", file=sys.stderr)
        sys.exit(1)
