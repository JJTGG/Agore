#!/usr/bin/env bash
# Verifies recovery into a disposable, network-isolated Supabase database.
# Never accepts a remote database URL.
set -Eeuo pipefail
umask 077
export TZ=UTC
cd "$(dirname "$0")/.."
: "${AGORE_BACKUP_PASSPHRASE:?Missing archive decryption secret}"
: "${RUNNER_TEMP:?Requires disposable runner}"
archive_dir="$RUNNER_TEMP/agore-encrypted"
(cd "$archive_dir" && sha256sum -c agore-recovery.tar.gpg.sha256)
scratch="$(mktemp -d "$RUNNER_TEMP/agore-restore.XXXXXXXX")"
workdir="$scratch/agore-recovery-local"
container_name="supabase_db_agore-recovery-local"
container_id=""
stack_started=false
cleanup() {
  if [[ "$stack_started" == true ]]; then
    supabase stop --no-backup --workdir "$workdir" >/dev/null 2>&1 || true
  fi
  if [[ -n "$container_id" ]]; then
    docker rm -f "$container_id" >/dev/null 2>&1 || true
  fi
  rm -rf -- "$scratch"
}
trap cleanup EXIT
export GNUPGHOME="$scratch/gnupg"
mkdir -m 700 "$GNUPGHOME" "$scratch/bundle" "$workdir"
log="$scratch/private.log"
bundle="$scratch/bundle"
fail() { echo "Isolated restore failed: $1. Sensitive diagnostics withheld." >&2; exit 1; }
if ! gpg --batch --no-tty --pinentry-mode loopback --passphrase-fd 3 --decrypt "$archive_dir/agore-recovery.tar.gpg" 3<<<"$AGORE_BACKUP_PASSPHRASE" 2>>"$log" | tar -C "$bundle" -xf - 2>>"$log"; then
  fail "archive decryption"
fi
python3 scripts/check-bundle.py verify "$bundle" || fail "archive integrity"

# Only test infrastructure is allowed. No external database credentials are
# passed to this job. The restored database is disconnected from all Docker
# networks before any recovered schema/data are imported.
supabase init --workdir "$workdir" >>"$log" 2>&1 || fail "initialize isolated target"
python3 - "$workdir" <<'PY'
import pathlib,re,sys
p=pathlib.Path(sys.argv[1])/"supabase"
for name in ("config.toml","config.jsonc"):
    config=p/name
    if config.exists():
        s=config.read_text()
        if name.endswith("toml"):
            s=re.sub(r"(?m)^major_version\s*=\s*\d+\s*$","major_version = 17",s)
        else:
            s=re.sub(r'("(?:major_version|majorVersion)"\s*:\s*)\d+',r'\g<1>17',s)
        config.write_text(s)
        break
else:
    raise SystemExit("Unable to find disposable Supabase configuration")
PY
stack_started=true
supabase start --workdir "$workdir" >>"$log" 2>&1 || fail "start disposable Supabase"
container_id="$(docker ps --filter "name=^/${container_name}$" --format '{{.ID}}')"
[[ "$container_id" =~ ^[a-f0-9]{12,64}$ ]] || fail "identify isolated container"
# Stop database network access before importing any recovered data.
mapfile -t networks < <(docker inspect --format '{{range $name, $network := .NetworkSettings.Networks}}{{println $name}}{{end}}' "$container_id")
for network in "${networks[@]}"; do
  [[ -z "$network" ]] || docker network disconnect -f "$network" "$container_id" >>"$log" 2>&1 || fail "disconnect network"
done
remaining="$(docker inspect --format '{{len .NetworkSettings.Networks}}' "$container_id")"
[[ "$remaining" == 0 ]] || fail "database still has network attachments"
local_psql() {
  docker exec -i -u postgres "$container_id" psql -X -q -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"
}
major="$(local_psql -At -c "SELECT current_setting('server_version_num')::integer / 10000" 2>>"$log")"
[[ "$major" == 17 ]] || fail "restore PostgreSQL version"
# Match provider guidance: do not grant default table writes during restore.
# Removing the empty local ledger lets the exported history recreate it.
{
  echo 'BEGIN;'
  echo 'ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM anon,authenticated;'
  echo 'DROP SCHEMA IF EXISTS supabase_migrations CASCADE;'
  cat "$bundle/roles.sql"; printf '\n'
  cat "$bundle/schema.sql"; printf '\n'
  cat "$bundle/managed-schema-diff.sql"; printf '\n'
  cat "$bundle/history_schema.sql"; printf '\n'
  echo 'SET session_replication_role = replica;'
  cat "$bundle/data.sql"; printf '\n'
  cat "$bundle/history_data.sql"; printf '\n'
  echo 'SET session_replication_role = origin;'
  echo 'COMMIT;'
} | local_psql >>"$log" 2>&1 || fail "replay exported database schema and data"

counts_sql="SELECT jsonb_build_object('auth_users',(select count(*) from auth.users),'profiles',(select count(*) from public.profiles),'posts',(select count(*) from public.posts),'comments',(select count(*) from public.comments),'messages',(select count(*) from public.messages),'conversations',(select count(*) from public.conversations),'conversation_members',(select count(*) from public.conversation_members),'follows',(select count(*) from public.follows),'blocks',(select count(*) from public.blocks),'reports',(select count(*) from public.reports),'storage_objects',(select count(*) from storage.objects),'storage_buckets',(select count(*) from storage.buckets),'migration_history',(select count(*) from supabase_migrations.schema_migrations))"
local_psql -At -c "$counts_sql" >"$scratch/restored-counts.json" 2>>"$log" || fail "restored row counts"
cmp -s "$bundle/source-counts.json" "$scratch/restored-counts.json" || fail "restored row counts do not match"
echo "Isolated database restore and row counts passed. Encrypted Storage files have verified checksums."
echo "The Storage object files are preserved separately; re-uploading them to a replacement project remains a documented recovery procedure."
