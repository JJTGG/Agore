
# Agoré Database Migration Reconciliation Report

**Review date:** 13 December 2026  
**Repository:** `JJTGG/Agore`  
**Branch reviewed:** `JJTGG-patch-2`  
**Production Supabase project reference:** `ixoqeiyjhnfyhmhpptnw`  
**Review type:** Read-only migration-history and schema reconciliation

## 1. Executive summary

The repository's migration files and the production Supabase migration ledger are not yet fully aligned.

The inventory identified:

- 39 SQL migration files in the canonical `supabase/migrations/` directory.
- 47 entries in the production migration ledger.
- 9 production ledger entries without matching SQL files in the canonical repository directory.
- 1 canonical migration file that is absent from the production migration ledger.

The nine missing historical sources and the one unrecorded canonical migration are different problems. They must not be treated as interchangeable.

The support-workflow migration discrepancy previously documented in the repository has been resolved. Its canonical file exists, its contents match the former misplaced file, and its canonical version is present in production history.

The remaining audio-call discrepancy can be resolved through a controlled migration-history repair. The production schema already contains the relevant objects, so the migration SQL must not be replayed.

## 2. Inventory results

| Item | Count |
|---|---:|
| Canonical repository migration files | 39 |
| Production migration ledger entries | 47 |
| Ledger entries without canonical SQL sources | 9 |
| Canonical SQL files absent from production ledger | 1 |
| Migration versions represented in both inventories | 38 |

The inventory does not establish that every historical migration has been fully reproduced by the currently visible database objects.

A migration ledger entry proves that a version is recorded. It does not independently prove that every intended object or permission from its original SQL remains correct.

Likewise, the presence of a database object does not prove that the original migration source has been recovered.

## 3. Historical migration sources missing from the canonical repository

The following production ledger versions have no corresponding SQL files in the canonical `supabase/migrations/` directory:

1. `20261006171109_agore_v0_foundation`
2. `20261006171128_agore_v0_rls_hardening`
3. `20261006172022_agore_v0_storage_buckets`
4. `20261006233932_enable_messages_realtime`
5. `20261007213507_enable_message_reactions_realtime`
6. `20261007213836_authorize_agore_typing_broadcast`
7. `20261007220751_authorize_agore_conversation_presence`
8. `20261008021610_add_forwarded_message_reference`
9. `20261011165600_agore_insights_pageview_return_fix`

GitHub path-history checks did not recover the original SQL files for these nine versions.

Some relevant effects are visible in the current production database:

- Realtime publication entries exist for `messages` and `message_reactions`.
- Typing and conversation-presence Realtime policies exist.
- `messages.forwarded_from_message_id` exists.
- The analytics function includes returning-visitor calculations.

These observations establish selected current database states only. They do not prove that the complete original SQL, all migration dependencies, or every historical permission change has been recovered.

### Required treatment

Do not create replacement SQL files and represent them as the original migrations.

Do not infer complete historical SQL from the current database schema.

Recover the original files from trusted sources where possible, such as archived working copies, original branches, backups, or other verifiable project records.

Before accepting a recovered file:

1. Confirm its migration version and original filename.
2. Compare its content with the available historical source.
3. Verify its Git blob or other available integrity evidence.
4. Review the actual database effects.
5. Record any remaining uncertainty.

If an original file cannot be recovered, preserve the discrepancy in the documentation rather than fabricating its contents.

## 4. Audio-call migration discrepancy

The canonical repository contains:

`supabase/migrations/20261012125500_agore_one_to_one_audio_calls_v0.sql`

Its migration version is:

`20261012125500`

That version is absent from the production migration ledger.

However, the production database already contains the corresponding audio-call implementation.

The investigation verified:

- `public.conversation_calls` exists and contains records.
- The expected table constraints are present.
- The expected indexes are present.
- Row Level Security is enabled.
- Direct `anon` and `authenticated` table privileges are absent.
- The Realtime receive policy `agore_audio_calls_receive_direct_member` exists.
- The Realtime send policy `agore_audio_calls_send_direct_member` exists.
- Both Realtime policies restrict signalling to active members of eligible, unblocked direct conversations.

The database state therefore provides evidence that the migration's intended effects already exist.

### Required treatment

**Do not execute the audio-call migration SQL again.**

Replaying it could attempt to recreate existing objects or replace existing policy definitions.

The appropriate correction is to repair the migration ledger only:

```bash
supabase migration repair 20261012125500 --status applied
```

This records the migration version as applied. It does not execute the migration SQL and does not independently validate the database schema.

The repair must only be performed after the schema preflight has passed.

## 5. Support-workflow migration discrepancy — resolved

The former misplaced file was:

`app/supabase/migrations/20261010150000_agore_support_staff_workflow_v0.sql`

The canonical file is:

`supabase/migrations/20261009235019_agore_support_staff_workflow_v0.sql`

The two historical Git blobs were identical:

`ea08b4d23bbd4adaa6920a6e1a17239e5da3fe22`

The old `app/supabase/migrations/` directory was removed in commit:

`cf34462b46ab79e6b92ce748712ea940a791dea5`

The canonical migration version is present in production history.

This discrepancy is resolved. The old migration must not be recreated or applied again.

## 6. Controlled history-repair workflow

A dedicated GitHub Actions workflow is provided at:

`.github/workflows/repair-audio-call-migration-history.yml`

Its purpose is limited to the audio-call migration ledger discrepancy.

The workflow:

- Runs only through manual dispatch.
- Requires the exact confirmation phrase `APPLY AUDIO CALL LEDGER REPAIR`.
- Uses the fixed production project reference `ixoqeiyjhnfyhmhpptnw`.
- Uses the GitHub `production` environment.
- Requires the production environment secrets `SUPABASE_ACCESS_TOKEN` and `SUPABASE_DB_PASSWORD`.
- Uses Supabase CLI version `3.6.0`.
- Creates an isolated temporary Supabase CLI workspace.
- Copies only the target migration file into that workspace.
- Links explicitly to the intended production project.
- Runs a read-only schema preflight that checks column types, nullability and defaults; check-constraint expressions; index definitions and predicates; foreign-key targets and delete behavior; policy roles and expressions; and the private helper function's security attributes.
- Refuses to proceed when any expected definition is missing or differs.
- Marks the migration version as applied only when the preflight passes and the version is not already recorded.
- Performs a read-only post-repair verification.
- Lists the remote migration history afterwards.

It does not run `supabase db push` and does not execute the audio-call migration SQL.

The GitHub `production` environment must be configured with the required secrets and reviewer protection before the workflow is dispatched.

The workflow file must also exist on the repository's default branch for GitHub to expose it in the workflow-dispatch interface. The intended repair run should use `JJTGG-patch-2` as its selected branch.

## 7. What this reconciliation does not establish

This report does not claim that:

- All nine missing historical SQL files have been recovered.
- The current production schema is a complete substitute for those original files.
- Every historical migration has been independently reproduced and validated.
- The audio-call migration history has already been repaired.
- The proposed workflow has already been dispatched successfully.

Those items remain separate verification tasks.

## 8. Action register

- [x] Count canonical migration files.
- [x] Compare repository migration versions with production ledger versions.
- [x] Identify the nine missing historical SQL sources.
- [x] Identify the audio-call migration absent from the production ledger.
- [x] Verify the current audio-call database objects.
- [x] Resolve the former support-workflow directory discrepancy.
- [x] Prepare a guarded history-only repair workflow.
- [x] Commit the reconciliation documentation and workflow.
- [x] Confirm that CI passes for the committed changes.
- [ ] Configure GitHub production environment secrets and reviewer protection.
- [ ] Dispatch the guarded audio-call history-repair workflow.
- [ ] Verify that version `20261012125500` is recorded in production.
- [x] Recover and match the nine missing historical migration sources against the ledger (19 December 2026).

## 9. Final position

The immediate audio-call migration discrepancy has a safe, narrowly scoped resolution: verify the production schema and repair the migration ledger without replaying SQL.

The nine missing historical sources remain an independent repository-integrity issue. They must be recovered or explicitly documented as unavailable.

Until those gaps are resolved, the production migration ledger and the canonical repository migration directory must not be described as fully reconciled.

## 10. Follow-up — 19 December 2026

The historical inventory above is preserved as the state on 13 December. The nine missing-source discrepancies have since been resolved on the V1 development branch. A read-only query against `supabase_migrations.schema_migrations` confirmed each has a single recorded SQL entry. The following digests match the restored repository files exactly after trimming only surrounding spaces, tabs and newlines (MD5 equality check, not a signature):

| Version | Recorded SQL MD5 |
|---|---|
| 20261006171109 | f4238081dbbb5e66b3916da6b56c2267 |
| 20261006171128 | 5810b3a8ce9f9c379fd4de9093f31af5 |
| 20261006172022 | 587c465834e79c6b478f62ae4b328600 |
| 20261006233932 | 5df8c065c04405a6d734a2c8804c8d68 |
| 20261007213507 | a7a69b67bb9b0ae9f254ed6e8e3b3cf2 |
| 20261007213836 | 24ebea3aeec33530c2c6d4cac5db7cf2 |
| 20261007220751 | 788c41ea8213bbd1a973888ca08dc6e5 |
| 20261008021610 | 8dc1298318fcc0cc8b7058a69ac7c10d |
| 20261011165600 | c7c1f5dc6248885d9098321dc5b4af4c |

The fresh ledger inventory contains 47 entries and still does not contain audio-call version 20261012125500. The 20261025160500 entry has no recorded statement array to independently compare. Development-only migrations are intentionally unapplied. The guarded repair and isolated full-stack migration replay remain separate release gates. No production ledger or schema changes were performed.
