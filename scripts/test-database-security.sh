#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${TEST_DATABASE_URL:-}" ]]; then
  echo "TEST_DATABASE_URL must point to a disposable PostgreSQL 17 test database." >&2
  exit 2
fi

if ! command -v psql >/dev/null 2>&1; then
  echo "psql is required to run the database security regression tests." >&2
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPOSITORY_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

psql \
  --no-psqlrc \
  --set=ON_ERROR_STOP=1 \
  "${TEST_DATABASE_URL}" \
  --file "${REPOSITORY_ROOT}/tests/database/sec01-sec02-profile-membership-privileges.sql"
