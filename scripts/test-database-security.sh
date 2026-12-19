#!/usr/bin/env bash
set -euo pipefail

if [[ -z "${TEST_DATABASE_URL:-}" ]]; then
  echo "TEST_DATABASE_URL must point to a disposable PostgreSQL 17 test database." >&2
  exit 2
fi

if ! command -v psql >/dev/null 2>&1; then
  echo "psql is required to run the database security fixture." >&2
  exit 2
fi

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec01-sec02-profile-membership-privileges.sql

first_log=$(mktemp)
second_log=$(mktemp)
cleanup() {
  rm -f "$first_log" "$second_log"
}
trap cleanup EXIT

# The first transaction demotes one of two admins and holds the parent-row
# lock. The second transaction then tries to delete the other admin. It must
# wait, re-count after the first commit, and reject the last-admin removal.
psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  >"$first_log" 2>&1 <<'SQL' &
BEGIN;
SET LOCAL ROLE service_role;
UPDATE public.conversation_members
SET role = 'member'
WHERE conversation_id = '10000000-0000-0000-0000-000000000004'
  AND user_id = '00000000-0000-0000-0000-000000000001';
\echo FIRST_ADMIN_DEMOTION_LOCK_HELD
SELECT pg_sleep(2);
COMMIT;
SQL
first_pid=$!

for attempt in {1..100}; do
  if grep -q 'FIRST_ADMIN_DEMOTION_LOCK_HELD' "$first_log"; then
    break
  fi
  if ! kill -0 "$first_pid" 2>/dev/null; then
    wait "$first_pid" || true
    cat "$first_log" >&2
    echo "The first last-admin concurrency transaction failed." >&2
    exit 1
  fi
  sleep 0.05
done

if ! grep -q 'FIRST_ADMIN_DEMOTION_LOCK_HELD' "$first_log"; then
  kill "$first_pid" 2>/dev/null || true
  wait "$first_pid" || true
  cat "$first_log" >&2
  echo "The first transaction did not acquire the expected lock in time." >&2
  exit 1
fi

set +e
psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  >"$second_log" 2>&1 <<'SQL'
BEGIN;
SET LOCAL ROLE service_role;
DELETE FROM public.conversation_members
WHERE conversation_id = '10000000-0000-0000-0000-000000000004'
  AND user_id = '00000000-0000-0000-0000-000000000002';
COMMIT;
SQL
second_status=$?
set -e

wait "$first_pid"

if [[ "$second_status" -eq 0 ]] || ! grep -q 'AGORE_LAST_GROUP_ADMIN' "$second_log"; then
  cat "$second_log" >&2
  echo "Concurrent last-admin removal was not rejected by the database guard." >&2
  exit 1
fi

remaining_admins=$(psql "$TEST_DATABASE_URL" --no-psqlrc --tuples-only --no-align \
  --command "SELECT count(*) FROM public.conversation_members WHERE conversation_id = '10000000-0000-0000-0000-000000000004' AND role = 'admin' AND left_at IS NULL")

if [[ "$remaining_admins" != "1" ]]; then
  echo "Expected exactly one active group admin after concurrent operations; found $remaining_admins." >&2
  exit 1
fi

echo "Concurrent last-admin demotion/removal test passed."

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/storage-realtime-access.sql

# Run the atomic group-creation fixture last because it recreates its own
# minimal public-table schema in this disposable database.
# The direct-conversation fixture owns a separate minimal schema and applies
# the direct-conversation plus follow/block migrations. Run it before SEC-03,
# which intentionally runs last because it recreates the minimal public schema.
psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec04-atomic-direct-conversation.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec05-active-social-write-policies.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec06-active-messaging-storage-writes.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec07-active-account-settings-notifications.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec09-report-submission.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec10-privileged-moderation.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec11-social-visibility.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec13-data-plane-mfa.sql

psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec17-media-integrity.sql

# Run the atomic group-creation fixture last because it recreates its own
# minimal public-table schema in this disposable database.
psql "$TEST_DATABASE_URL" --no-psqlrc --set ON_ERROR_STOP=1 \
  --file tests/database/sec03-atomic-group-creation.sql
