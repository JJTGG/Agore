#!/usr/bin/env bash
# Run only in the dedicated private recovery runner.
set -Eeuo pipefail
umask 077
export TZ=UTC
cd "$(dirname "$0")/.."
: "${AGORE_BACKUP_DB_URL:?Configure the database connection secret}"
: "${AGORE_STORAGE_SERVICE_KEY:?Configure the Storage credential secret}"
: "${AGORE_BACKUP_PASSPHRASE:?Configure an independently retained encryption passphrase}"
: "${RUNNER_TEMP:?Run in a disposable private runner}"
if [[ ${#AGORE_BACKUP_PASSPHRASE} -lt 32 || "$AGORE_BACKUP_PASSPHRASE" == *$'\n'* || "$AGORE_BACKUP_PASSPHRASE" == *$'\r'* ]]; then
  echo "Use a high-entropy encryption passphrase of at least 32 characters." >&2
  exit 1
fi
for bin in supabase psql gpg python3 tar sha256sum; do
  command -v "$bin" >/dev/null || { echo "Missing dependency: $bin" >&2; exit 1; }
done
scratch="$(mktemp -d "$RUNNER_TEMP/agore-capture.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
export GNUPGHOME="$scratch/gnupg"
mkdir -m 700 "$GNUPGHOME" "$scratch/bundle" "$scratch/diff"
bundle="$scratch/bundle"
log="$scratch/private.log"
db="$(python3 scripts/validate-connection.py)"
# All CLI/SQL output may contain private information. Never print it in Actions logs.
run() {
  local activity="$1"
  shift
  if ! "$@" >>"$log" 2>&1; then
    echo "Failed: $activity. Sensitive diagnostics withheld; the archive is not marked valid." >&2
    return 1
  fi
  echo "Completed: $activity"
}
sql_file() {
  local label="$1" sql="$2" out="$3"
  if ! PGOPTIONS='-c default_transaction_read_only=on' psql "$db" -X -qAt -w -v ON_ERROR_STOP=1 -c "$sql" >"$out" 2>>"$log"; then
    echo "Failed: $label (read-only query)." >&2
    return 1
  fi
}
inventory_sql="SELECT coalesce(jsonb_agg(jsonb_build_object('bucket',bucket_id,'name',name,'updated_at',updated_at,'size',CASE WHEN metadata->>'size' ~ '^[0-9]+$' THEN (metadata->>'size')::bigint ELSE NULL END) ORDER BY bucket_id,name),'[]'::jsonb) FROM storage.objects"
counts_sql="SELECT jsonb_build_object('auth_users',(select count(*) from auth.users),'profiles',(select count(*) from public.profiles),'posts',(select count(*) from public.posts),'comments',(select count(*) from public.comments),'messages',(select count(*) from public.messages),'conversations',(select count(*) from public.conversations),'conversation_members',(select count(*) from public.conversation_members),'follows',(select count(*) from public.follows),'blocks',(select count(*) from public.blocks),'reports',(select count(*) from public.reports),'storage_objects',(select count(*) from storage.objects),'storage_buckets',(select count(*) from storage.buckets),'migration_history',(select count(*) from supabase_migrations.schema_migrations))"
sql_file "database version" "SELECT current_setting('server_version_num')::integer / 10000" "$scratch/pg-major"
test "$(cat "$scratch/pg-major")" = 17 || { echo "Unexpected PostgreSQL version"; exit 1; }
sql_file "initial row counts" "$counts_sql" "$bundle/source-counts.json"
sql_file "initial Storage inventory" "$inventory_sql" "$bundle/storage-inventory.json"

# Supabase's official portable export procedure.
run "database roles" supabase db dump --db-url "$db" --role-only -f "$bundle/roles.sql"
run "database schema" supabase db dump --db-url "$db" -f "$bundle/schema.sql"
run "database rows, including managed Auth and Storage metadata" supabase db dump --db-url "$db" --data-only --use-copy -x storage.buckets_vectors -x storage.vector_indexes -f "$bundle/data.sql"
run "migration ledger schema" supabase db dump --db-url "$db" --schema supabase_migrations -f "$bundle/history_schema.sql"
run "migration ledger contents" supabase db dump --db-url "$db" --data-only --use-copy --schema supabase_migrations -f "$bundle/history_data.sql"
# Diff from a clean managed schema. This is reviewed and tested ONLY on a disposable target.
run "initialize isolated schema comparison" supabase init --workdir "$scratch/diff"
if ! supabase db diff --db-url "$db" --schema auth,storage --workdir "$scratch/diff" >"$bundle/managed-schema-diff.sql" 2>>"$log"; then
  echo "Failed: Auth/Storage managed-schema comparison. No valid archive produced." >&2
  exit 1
fi
echo "Completed: Auth/Storage managed-schema comparison"
# Preserve an additional schema-only reference for manual disaster recovery.
run "managed-schema reference" supabase db dump --db-url "$db" --schema auth,storage -f "$bundle/managed-schema-reference.sql"
run "Storage object export" python3 scripts/storage-backup.py "$bundle/storage-inventory.json" "$bundle"

# Detect observable concurrent change. A final release backup must still be
# taken while writers are quiesced; matching counts alone do not prove it.
sql_file "final row counts" "$counts_sql" "$scratch/final-counts.json"
sql_file "final Storage inventory" "$inventory_sql" "$scratch/final-inventory.json"
cmp -s "$bundle/source-counts.json" "$scratch/final-counts.json" || { echo "Row counts changed during capture; retry while writes are paused."; exit 1; }
cmp -s "$bundle/storage-inventory.json" "$scratch/final-inventory.json" || { echo "Storage inventory changed during capture; retry while writes are paused."; exit 1; }
python3 - "$bundle/recovery-metadata.json" <<'PY'
import datetime,json,sys
with open(sys.argv[1],"w") as f:
    json.dump({"project":"agore","postgres_major":17,"created_at":datetime.datetime.now(datetime.timezone.utc).isoformat(),
               "capture_type":"logical","requires_quiesced_final_capture":True},f)
PY
for f in roles.sql schema.sql data.sql history_schema.sql history_data.sql managed-schema-reference.sql source-counts.json; do
  test -s "$bundle/$f" || { echo "Required export is empty: $f"; exit 1; }
done
run "bundle checksums" python3 scripts/check-bundle.py write "$bundle"

# Only authenticated encrypted ciphertext is staged for upload. No plaintext
# or secret is copied into the repository or its artifacts.
out_dir="$RUNNER_TEMP/agore-encrypted"
mkdir -m 700 "$out_dir"
archive="$out_dir/agore-recovery.tar.gpg"
if ! tar -C "$bundle" -cf - . | gpg --batch --yes --no-tty --pinentry-mode loopback --passphrase-fd 3 --symmetric --cipher-algo AES256 --s2k-mode 3 --s2k-digest-algo SHA512 --s2k-count 65011712 --compress-algo none --output "$archive" 3<<<"$AGORE_BACKUP_PASSPHRASE" 2>>"$log"; then
  echo "Failed to encrypt archive" >&2
  exit 1
fi
mkdir -m 700 "$scratch/verified"
if ! gpg --batch --no-tty --pinentry-mode loopback --passphrase-fd 3 --decrypt "$archive" 3<<<"$AGORE_BACKUP_PASSPHRASE" 2>>"$log" | tar -C "$scratch/verified" -xf - 2>>"$log"; then
  echo "Failed to decrypt the archive for verification." >&2
  exit 1
fi
run "decrypted archive checksums" python3 scripts/check-bundle.py verify "$scratch/verified"
(cd "$out_dir" && sha256sum agore-recovery.tar.gpg > agore-recovery.tar.gpg.sha256)
echo "Encrypted archive ready. A successful isolated database restore is still required."
