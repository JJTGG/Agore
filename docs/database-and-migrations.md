
# Agoré Database and Migration Guide

**Status:** Migration reconciliation in progress; controlled audio-call history repair prepared.  
**Last reviewed:** 13 December 2026.

## 1. Purpose

This document defines how Agoré database changes must be created, reviewed, tracked, applied, and verified.

A migration file in Git does not prove that its SQL has been applied to a Supabase database.

Likewise, a migration recorded in the production database does not prove that its original SQL source remains available in the repository.

A schema change made directly through the Supabase dashboard or another database client is not automatically recorded in Git or in the Supabase migration ledger.

These are separate forms of evidence:

- **Repository migration files:** The SQL sources maintained by the project.
- **Migration ledger:** The versions recorded as applied by Supabase.
- **Actual database state:** The tables, constraints, functions, policies, permissions, indexes, and data currently present.

The three must be reconciled before the repository can be treated as a complete and reliable record of database changes.

## 2. Canonical migration directory

The authoritative location for new Agoré database migrations is:

`supabase/migrations/`

All new migration files must be stored there.

The former `app/supabase/migrations/` directory is not a supported migration location.

The support-workflow migration discrepancy previously associated with that directory has been resolved:

- Canonical file: `supabase/migrations/20261009235019_agore_support_staff_workflow_v0.sql`
- Former misplaced file: `app/supabase/migrations/20261010150000_agore_support_staff_workflow_v0.sql`
- Historical Git blob SHA: `ea08b4d23bbd4adaa6920a6e1a17239e5da3fe22`
- The canonical version is present in production migration history.

The former directory was removed in commit `cf34462b46ab79e6b92ce748712ea940a791dea5`.

Do not recreate or reapply the former migration.

## 3. Production migration reconciliation

The repository and production migration ledger were inventoried on 13 December 2026.

The results were:

| Item | Count |
|---|---:|
| SQL files in `supabase/migrations/` | 39 |
| Production migration ledger entries | 47 |
| Ledger entries without matching canonical SQL sources | 9 |
| Canonical SQL files absent from the production ledger | 1 |
| Versions represented in both inventories | 38 |

### 3.1 Historical SQL sources missing from Git

The following production versions have no matching SQL source in the canonical migration directory:

```text
20261006171109_agore_v0_foundation
20261006171128_agore_v0_rls_hardening
20261006172022_agore_v0_storage_buckets
20261006233932_enable_messages_realtime
20261007213507_enable_message_reactions_realtime
20261007213836_authorize_agore_typing_broadcast
20261007220751_authorize_agore_conversation_presence
20261008021610_add_forwarded_message_reference
20261011165600_agore_insights_pageview_return_fix
```

GitHub path-history checks did not recover these SQL files.

Some corresponding database effects are visible in production, including Realtime publication entries, Realtime policies, the forwarded-message reference column, and returning-visitor analytics calculations.

Those selected objects do not prove complete equivalence with the original migration SQL.

Do not invent replacement SQL and present it as the original migration.

Do not recreate an entire historical migration based solely on the current database schema.

Recover the original sources from trusted historical copies, branches, backups, or other verifiable project records. Compare their contents and integrity evidence before restoring them to the canonical directory.

Where the original source cannot be recovered, preserve the discrepancy in the reconciliation report.

### 3.2 Audio-call migration missing from production history

The repository contains:

`supabase/migrations/20261012125500_agore_one_to_one_audio_calls_v0.sql`

Migration version:

`20261012125500`

This version is absent from the production migration ledger.

The production database already contains the corresponding implementation:

- `public.conversation_calls` exists and contains records.
- Expected constraints and indexes are present.
- Row Level Security is enabled.
- Direct `anon` and `authenticated` table privileges are absent.
- The expected audio-call Realtime receive and send policies exist.

The database state provides evidence that the migration's intended effects already exist.

**Do not replay this migration SQL.**

The intended correction is a history-only repair:

```bash
supabase migration repair 20261012125500 --status applied
```

This command records the version as applied. It does not execute the migration SQL or establish that the schema is correct.

The repair must only be performed after the target project and expected production schema have been verified.

The guarded workflow for this task is:

`.github/workflows/repair-audio-call-migration-history.yml`

The investigation and required evidence are recorded in:

`docs/database-reconciliation-2026-12-13.md`

## 4. Required Supabase project setup

Before relying on the Supabase CLI for database changes:

1. Establish the project's Supabase CLI configuration.
2. Identify the intended development project and its project reference.
3. Use a development environment separate from production.
4. Inspect the repository migration files and the selected database's migration history.
5. Review the actual schema and relevant permissions.
6. Reconcile existing migration discrepancies before applying additional SQL.

Never assume a project is correctly linked because the Supabase CLI is installed or a command succeeds.

Do not link to, reset, or modify a remote database until its identity has been positively confirmed.

Production credentials must remain in protected environment configuration. Never place access tokens, database passwords, or connection strings in migration files or committed documentation.

## 5. Creating new migrations

Use timestamped, descriptive filenames in the canonical directory.

Naming format:

`YYYYMMDDHHMMSS_descriptive_name.sql`

Examples:

- `20261215100000_add_profile_preference.sql`
- `20261215103000_secure_profile_preference.sql`

Choose a unique timestamp and a name that describes the schema or policy change.

Each migration should be a small, reviewable unit that explains its purpose and any security implications.

Where appropriate:

- Include the necessary constraints and indexes.
- Apply least-privilege permissions.
- Consider Row Level Security (RLS) and grants explicitly.
- Make assumptions about existing data visible.
- Preserve existing data unless data modification is part of the reviewed change.
- Provide appropriate comments for security-sensitive database functions.
- Consider transactional behavior and failure handling.
- Ensure that application code remains compatible with the resulting schema.

A successful SQL execution is not, by itself, proof that a migration is safe or correct.

## 6. Applied migrations are historical records

Once a migration has been applied to a shared or production database, treat its SQL file as immutable.

Do not edit the historical file to change the intended result. Create a new migration to correct or extend the schema.

If a historical file contains an error, inspect the actual database state first. Then create an explicit corrective migration or reconcile the migration history using a verified recovery procedure.

Never delete a migration simply because it appears redundant.

Never change a historical migration version merely to make the repository and production ledger appear aligned.

## 7. Required workflow for database changes

### Step 1 — Inspect

Identify the affected tables, functions, policies, indexes, triggers, storage permissions, and application code.

Determine whether the change depends on earlier migrations or existing production data.

Review the current production and development states separately.

### Step 2 — Write

Create the migration under `supabase/migrations/`.

Review the entire SQL file before considering application. Check permissions, RLS behavior, dependencies, data assumptions, and whether the operation can safely run more than once where required.

### Step 3 — Review migration history

After CLI configuration and the database target are confirmed, use:

```bash
supabase migration list
```

Compare local migration versions with the remote database's migration history.

The CLI tracks remote versions in `supabase_migrations.schema_migrations`. Matching migration timestamps and actual database state both matter.

Do not interpret a successful migration-list command as proof that the SQL effects are correct.

### Step 4 — Validate in development

Apply the migration to the intended development environment first.

Verify the resulting schema, constraints, indexes, functions, policies, grants, and affected application behavior.

Do not rely solely on a successful command exit.

### Step 5 — Review the production plan

Before a production change, inspect which migrations are pending.

Where supported, use a dry run:

```bash
supabase db push --dry-run
```

Review the output and ensure that no unexpected migration, destructive operation, or unrelated schema change is included.

A dry run does not prove that the database change is safe. It only helps identify what the CLI intends to apply.

### Step 6 — Apply deliberately

Apply only after the target project, pending migration list, backup or recovery requirements, and development verification have been reviewed.

Do not reset a remote production database as a migration-recovery shortcut.

Do not execute historical SQL again simply because its migration ledger entry is missing.

### Step 7 — Verify and record

Verify the resulting database state and affected application behavior.

Confirm that migration tracking agrees with the actual schema.

Commit the migration and any associated application changes and documentation to Git.

Record any production change made outside the migration workflow and reconcile it afterwards.

## 8. Resolving migration-history differences

Use `supabase migration repair` only after the actual database state and migration history have been investigated.

Mark a migration as applied only when its intended changes are already present and have been verified.

Marking a migration as applied changes migration history. It does not execute the SQL.

Mark a migration as reverted only when the tracking correction is justified by the actual database state. This does not undo schema changes.

Before a history repair:

1. Identify the exact production project.
2. Confirm the migration version.
3. Inspect the migration SQL.
4. Verify the intended database objects and permissions.
5. Establish whether the migration SQL should already have been executed.
6. Determine whether the correction should change the ledger only or the actual schema.
7. Record the reason and verification evidence.

Do not use migration-history repair to make an unexplained discrepancy disappear.

### Audio-call history repair

The audio-call discrepancy is a specific case where the production database already contains the relevant implementation.

The approved approach is to use the guarded GitHub Actions workflow:

`.github/workflows/repair-audio-call-migration-history.yml`

The workflow uses read-only preflight and post-repair queries against the explicitly identified production project. Its preflight verifies actual column types, nullability and defaults; constraint expressions; index definitions and predicates; foreign-key targets and delete behavior; Realtime policy roles and expressions; grants; and the private helper function's security attributes.

It does not run `supabase db push` or replay the migration SQL.

Before dispatching it, configure the GitHub `production` environment with:

- `SUPABASE_ACCESS_TOKEN`
- `SUPABASE_DB_PASSWORD`

Enable required reviewer approval for the environment.

The workflow requires the exact confirmation phrase:

`APPLY AUDIO CALL LEDGER REPAIR`

Do not bypass the preflight or manually alter the production migration ledger if the workflow fails.

## 9. Production safeguards

Before applying a production migration:

- Confirm the exact target project.
- Review the complete SQL and its dependencies.
- Confirm that development verification passed.
- Check whether the change locks or rewrites large tables.
- Consider existing data, concurrent application traffic, and rollback limitations.
- Ensure that a suitable backup or recovery path exists for affected data.
- Review the expected migration plan.
- Verify the final schema and application behavior afterwards.

Do not put secrets or connection strings in migration files, commits, or public documentation.

Database migrations must not weaken authentication, account-status enforcement, staff authorization, conversation privacy, storage access controls, or other security boundaries without an explicit and reviewed design decision.

## 10. Current status and outstanding work

The December 2026 inventory has identified the main repository-to-production discrepancies.

Completed:

- [x] Confirm the canonical migration directory.
- [x] Inventory repository migrations and production ledger entries.
- [x] Identify the nine historical SQL sources missing from the canonical repository path.
- [x] Verify the production audio-call schema objects.
- [x] Identify the audio-call migration version missing from production history.
- [x] Resolve the former support-workflow migration directory discrepancy.
- [x] Document the reconciliation evidence.
- [x] Prepare a guarded history-only repair workflow.

Outstanding:

- [x] Commit the reconciliation report and updated documentation.
- [x] Confirm that CI passes for the committed changes.
- [ ] Configure the GitHub production environment secrets and reviewer protection.
- [ ] Dispatch the guarded audio-call history-repair workflow.
- [ ] Verify that `20261012125500` is recorded in production.
- [ ] Recover and verify the nine missing historical migration sources.
- [ ] Reconcile any remaining differences between original SQL, production schema, and migration history.
- [ ] Establish a repeatable migration workflow for future database changes.

Until these items are resolved, do not describe the repository migration history as fully reconciled with production.

## 11. Official references

- [Supabase CLI migration list](https://supabase.com/docs/reference/cli/supabase-migration-list)
- [Supabase CLI migration repair](https://supabase.com/docs/reference/cli/supabase-migration-repair)
- [Supabase CLI database query](https://supabase.com/docs/reference/cli/supabase-db-query)
- [Supabase CLI setup action](https://github.com/supabase/setup-cli)

## Database privilege regression tests

The SEC-01/SEC-02 privilege and membership-trigger fixture runs against a
**disposable PostgreSQL 17 database**. It drops and recreates the profiles,
conversations, and conversation_members tables in the selected database.
Never point it at production, staging, or any database containing data that
must be retained.

Set **TEST_DATABASE_URL** to a dedicated test database and run:

```bash
TEST_DATABASE_URL='postgresql://.../agore_security_test' \
  ./scripts/test-database-security.sh
```

The fixture verifies profile column-level privileges, removal of direct
membership writes for API roles, preservation of service-role writes, and
database enforcement against demoting, removing, or deleting the final active
group administrator. GitHub Actions provisions a fresh PostgreSQL 17 service
and runs this fixture on the normal CI checks.
