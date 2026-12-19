#!/usr/bin/env python3
"""Fail closed unless the configured connection is Agoré's TLS session/direct endpoint."""
import os
import re
import sys
from urllib.parse import urlsplit, parse_qsl, urlencode, urlunsplit, unquote


def validate(url):
    ref = "ixoqeiyjhnfyhmhpptnw"
    p = urlsplit(url)
    host = p.hostname or ""
    user = unquote(p.username or "")
    direct = host in (f"db.{ref}.supabase.co", f"db.{ref}.supabase.com") and user == "postgres"
    pool = re.fullmatch(r"[a-z0-9.-]+\.pooler\.supabase\.com", host) and user == f"postgres.{ref}"
    if p.scheme not in ("postgres", "postgresql") or not (direct or pool) or p.port != 5432:
        raise ValueError("Use the matching Agoré session pooler or direct endpoint on port 5432.")
    if not p.password or p.path != "/postgres" or p.fragment:
        raise ValueError("Expected postgres database and password.")
    params = dict(parse_qsl(p.query, keep_blank_values=True))
    if set(params) - {"sslmode"}:
        raise ValueError("Unsupported connection URL parameters.")
    if params.get("sslmode", "require") not in ("require", "verify-full", "verify-ca"):
        raise ValueError("TLS is required.")
    params.setdefault("sslmode", "require")
    return urlunsplit((p.scheme, p.netloc, p.path, urlencode(params), ""))


if __name__ == "__main__":
    try:
        print(validate(os.environ["AGORE_BACKUP_DB_URL"]))
    except Exception:
        print("Invalid Agoré database connection; use the TLS session pooler URI.", file=sys.stderr)
        sys.exit(1)
