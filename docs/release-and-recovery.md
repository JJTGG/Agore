# Release, Staging, Backup, and Recovery

**Status:** Operational runbook in progress. This document records verified configuration and outstanding controls; it is not production-release approval.

## 1. Environment inventory

| Environment | Current state | Operational rule |
| --- | --- | --- |
| Production | Vercel project `agore`; production deployment is sourced from `main`; custom domain `agore.vercel.app`. | Production changes require explicit release approval. |
| Development | Local developer environments use `.env.local` and the variables listed in `.env.example`. | Never commit real environment values. |
| CI database | Disposable PostgreSQL 17 service used by the SEC-01/SEC-02 regression fixture. | Test data only; it is not a Supabase staging environment. |
| Preview/staging | Not safe for application testing yet. | Keep non-`main` Vercel Git deployments disabled until Supabase staging is isolated. |

The active development branch is `JJTGG-patch-1`. Vercel Git deployment configuration currently disables all branches except `main`. A Patch 1 preview deployment was briefly created from commit `c7c9e156903a30461a794b3f6443168ad8f544a9` before the environment audit found the issue below. Do not use that deployment for testing.

## 2. Preview environment isolation finding

The Vercel project has SSO protection enabled for deployments except custom domains. This restricts who can open a preview, but it does not isolate the preview's data access.

The Preview environment currently has the production Supabase project URL and publishable key in its environment-variable targets. A Preview-targeted `SUPABASE_SERVICE_ROLE_KEY` also exists; its value was not decrypted or compared, so it must be treated as potentially production-connected until verified otherwise.

**Required before previews are re-enabled:**

1. Provision a separate Supabase staging project (or an explicitly isolated staging database with independent credentials and storage).
2. Set Preview-targeted Supabase URL, publishable key, and service-role key to staging values only.
3. Verify the Preview environment cannot read or write production data.
4. Keep Vercel SSO protection enabled for preview deployments.
5. Re-enable Patch 1 preview deployment only after those checks pass.

Do not attach `agore.vercel.app` or another production custom domain to a preview deployment.

## 3. Environment-variable handling

Use `.env.example` as the variable-name inventory. It contains placeholders only.

- `NEXT_PUBLIC_*` values are exposed to browser code. Never place secrets in them.
- `SUPABASE_SERVICE_ROLE_KEY`, `METERED_TURN_API_KEY`, and `VAPID_PRIVATE_KEY` are server-only secrets.
- `NEXT_PUBLIC_GIPHY_API_KEY` is intentionally public because the client uses it; apply provider-side restrictions and quotas where available.
- Keep separate values for development, preview/staging, and production. Do not copy production service-role or private keys into preview.

## 4. Database and media backups

**Backup/restore status: UNVERIFIED.** The current repository and CI evidence do not establish the active Supabase backup schedule, retention window, point-in-time recovery entitlement, or a successful restore drill. They also do not establish an independent backup of Supabase Storage objects.

Before release readiness can pass:

- Record the actual database backup schedule and retention from the Supabase project/plan.
- Record whether point-in-time recovery is available; do not assume it is enabled.
- Define recovery point objective (RPO) and recovery time objective (RTO).
- Establish a separate backup/export process for Storage objects and their metadata.
- Perform a restore drill into an isolated project and verify schema, data, object availability, and application access.
- Keep the restore evidence, timestamps, and responsible operator in the operations register.

Do not run a production restore or destructive recovery test as part of routine development.

## 5. Release procedure

1. Develop and validate changes on `JJTGG-patch-1`.
2. Require GitHub CI to pass: regression tests, PostgreSQL 17 security fixture, TypeScript, production build, and dependency audit.
3. When isolated staging exists, enable a protected Patch 1 preview and validate the application against staging-only data and credentials.
4. Complete staging smoke tests, security checks, backup/restore evidence, and rollback review.
5. Obtain explicit production-release approval before merging Patch 1 into `main`.
6. Vercel treats `main` as the production branch and automatically creates a production deployment for new commits there. Verify the deployment and run production smoke checks after approval.

A successful CI run is not production-release approval.

## 6. Rollback and recovery

### Application rollback

Use Vercel's rollback to return the production domain to the last known-good production deployment. Confirm the target deployment and smoke-test the application after rollback.

An application rollback does **not** reverse database migrations, restore deleted records, or restore Storage objects.

### Database and media recovery

Agoré migrations are forward-only. Do not delete migration ledger rows, edit already-applied migration history, reset production, or assume reverting application code reverses schema/data changes.

For a database or media incident:

1. Preserve incident time, affected resources, relevant logs, and the current deployment/commit.
2. Avoid further destructive writes while the scope is assessed.
3. Select a recovery point only from a verified backup.
4. Restore into an isolated environment first and validate data and object integrity.
5. Obtain explicit authorization before any production restore or corrective production data operation.
6. Record the recovery action and verify application compatibility.

A forward corrective migration is preferred for schema defects when it can safely repair the state. Data restoration is a separate operation and requires a verified recovery source.

## 7. Release-readiness exit checklist

- [ ] Isolated Supabase staging project/database and storage configured.
- [ ] Preview variables point only to staging; no production credentials are present in Preview.
- [ ] Patch 1 preview deployment is SSO-protected and verified.
- [ ] Database backup schedule, retention, and PITR status documented from the actual plan.
- [ ] Storage-object backup process documented and tested.
- [ ] Database and media restore drill completed.
- [ ] RPO/RTO approved.
- [ ] Monitoring, incident alert routing, and cost alerts verified.
- [ ] Application rollback rehearsed.
- [ ] Database forward-recovery procedure reviewed.
- [ ] Production release approval and main-branch controls verified.

Until these controls are evidenced, Stage 1 operational readiness remains open.
