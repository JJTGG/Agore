# Agoré cloud-only recovery tooling

**This is operational tooling, not a production backup.** The public Agoré
repository may contain source and synthetic tests only. Never place database
exports, media, credentials, an encryption key, or production recovery artifacts
in the public repository.

## Private destination

Create the owner-only private repository `JJTGG/Agore-Recovery`, with the default
branch `main`. The recovery workflow rejects other repositories, public
visibility, non-main refs and missing explicit confirmation. Do not add
collaborators or enable public visibility.

Copy this package's scripts to `scripts/`, its tests to `tests/`, and install
`.github/workflows/recovery.yml` only in that private repository.

At the private repository's **Settings → Secrets and variables → Actions**,
add the following repository secrets. Never send their values in chat or commit
them to Git:

- `AGORE_BACKUP_DB_URL`: the existing Agoré Supabase session pooler connection
  URI on port 5432, from Dashboard → Connect → Session pooler. Use the
  existing database password and percent-encode reserved characters in the
  password; do not reset the production password merely to create a backup.
  The validation step adds `sslmode=require` unless a stronger mode is present.
- `AGORE_STORAGE_SERVICE_KEY`: the existing Agoré server-only Supabase secret
  key (or legacy service-role JWT), for read-only downloads. Never use a
  publishable or anon key for this privileged operation.
- `AGORE_BACKUP_PASSPHRASE`: a unique high-entropy secret of at least 32
  characters. Retain an independent copy in your own password manager before
  adding it to GitHub. GitHub does not reveal existing secret values.

Run **Agore encrypted recovery** manually from the private repo Actions tab,
checking its explicit confirmation input; first ensure only trusted workflow
code has access to those secrets.

## Output and verification

Capture uses Supabase's portable CLI role/schema/data exports, migration history,
Auth and Storage managed-schema comparison/reference, and a full inventory
and download of current Storage objects. The runner refuses to accept a
changed observed row-count or Storage inventory during capture. Matching
counts are not a transactional consistency guarantee: repeat the final
release capture under the controlled write-quiescence plan.

Plaintext files exist only temporarily inside a dedicated private hosted
runner. The tested bundle includes checksums and uses authenticated OpenPGP
AES-256 symmetric encryption with a salted iterated passphrase derivation.
Only ciphertext and its checksum are uploaded, for 30 days in the private
repo. Keep a second independent encrypted copy before the retention expires.
Separate restore verification decrypts the archive and checks file hashes,
then restores the database into a disposable Supabase PostgreSQL 17
container disconnected from Docker networks and compares key row counts.
A failed restore does **not** authorize a production migration.

The workflow does not back up provider-level settings (SMTP, OAuth, JWT
signing configuration, hosting environment secrets) or guarantee a full
replacement Storage API re-upload. Storage files, metadata and checksums
are preserved; use Supabase's documented Storage migration procedure and
validate owner/access behavior on a disposable target before a disaster
recovery cutover. The existing project is not modified by the capture.

If a local restore fails, do not skip managed tables or relax access controls
to make the test green. Investigate the version/schema discrepancy in a
separate synthetic environment; the encrypted artifact may still be retained,
but the migration must remain blocked until recovery verification succeeds.

Official Supabase recovery instructions:
https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
