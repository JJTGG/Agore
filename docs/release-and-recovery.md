# Release, Staging, Backup, and Recovery

**Status:** Operational runbook in progress. This document records verified configuration and outstanding controls; it is not production-release approval.

## 1. Environment inventory

| Environment | Current state | Operational rule |
| --- | --- | --- |
| Production | Vercel project `agore`; production deployment is sourced from `main`; custom domain `agore.vercel.app`. | Production changes require explicit release approval. |
| Development | Local developer environments use `.env.local` and the variables listed in `.env.example`. | Never commit real environment values. |
| CI database | Disposable PostgreSQL 17 service used by the SEC-01/SEC-02 regression fixture. | Test data only; it is not a Supabase staging environment. |
| Beta preview | The `JJTGG-patch-1` Vercel preview URL is used as Agoré's beta access point. | It shares the production Supabase project; treat all database and storage operations as production-impacting. |

The active development branch is `JJTGG-patch-1`; `main` remains the production branch. The current beta access URL is:

`https://agore-git-jjtgg-patch-1-jayjaytgg-s-projects.vercel.app`

New preview deployments from Patch 1 can update the beta version. This is a deployment/access distinction, not an isolated backend environment.

## 2. Preview environment isolation finding

The beta preview is currently connected to the production Supabase project. Vercel preview deployment protection controls who can open the URL; it does not isolate database or storage access.

This shared-backend arrangement is an explicitly accepted operational constraint for using the existing Patch 1 preview URL as the beta access point. It is not a staging environment and must not be described as one.

**Required precautions while this arrangement remains in use:**

1. Treat every database and storage write from the preview as a production operation.
2. Do not run destructive tests, migration experiments, database resets, or synthetic bulk-data tests against the preview.
3. Do not use the preview to validate changes that require an isolated database state or disposable user records.
4. Keep preview access controlled; do not treat the URL as evidence that the backend is isolated.
5. Keep `main` and the production custom domain separate from Patch 1 preview deployments.

A separate Supabase staging project remains a future release-readiness improvement, but it is not a prerequisite for using the current preview URL as a controlled beta access point.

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
3. Use the existing Patch 1 preview URL as the controlled beta access point, remembering that it shares production Supabase data and storage.
4. Limit beta verification to non-destructive user journeys; do not run database or storage mutation tests against this preview.
5. Complete security checks, backup/restore evidence, and rollback review before production release.
6. Obtain explicit production-release approval before merging Patch 1 into `main`.
7. Vercel treats `main` as the production branch and automatically creates a production deployment for new commits there. Verify the deployment and run production smoke checks after approval.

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

## 7. Authentication, privileged access, and account recovery

**Authentication recovery status: INCOMPLETE.**

- Supabase Auth TOTP is the currently implemented second-factor method. Agoré does not yet issue or validate its own MFA recovery codes.
- Administrative, Founder tools, and Support staff server-side authorization require at least one verified TOTP factor and an AAL2 session. The global request proxy also enforces AAL2 for accounts with a verified factor; route-level checks are retained as defense in depth.
- Password recovery preserves the intended internal destination through MFA verification. Return destinations are restricted to approved internal paths.
- After a password update, Agoré attempts to revoke other sessions while retaining the current session. Revocation applies to refresh tokens; already-issued access-token JWTs can remain valid until their configured expiry.
- Removing a verified factor requires a fresh TOTP challenge. Removing the last verified factor disables authenticator-based sign-in verification and blocks privileged access until another factor is enrolled.

**Outstanding account-recovery controls:**

1. No first-party recovery-code issuance, one-time consumption, or regeneration flow exists.
2. No in-product recovery process exists for a user who loses every enrolled authenticator.
3. A second authenticator can be enrolled as a user-managed backup, but this is not equivalent to a recovery-code or account-recovery system.
4. The support process for identity verification and MFA reset has not been implemented or approved. Support staff must not bypass MFA or manually change authentication factors without a separately designed, audited recovery process.

Do not describe MFA recovery as complete. Treat loss of all enrolled factors as an unresolved account-recovery risk and a release-readiness blocker for privileged accounts.

## 8. Release-readiness exit checklist

- [ ] Beta preview URL is verified and access is appropriately controlled.
- [ ] Shared production Supabase connection is clearly documented and treated as production-impacting.
- [ ] Isolated Supabase staging project/database and storage configured before isolated integration testing is required.
- [ ] Database backup schedule, retention, and PITR status documented from the actual plan.
- [ ] Storage-object backup process documented and tested.
- [ ] Database and media restore drill completed.
- [ ] RPO/RTO approved.
- [ ] Monitoring, incident alert routing, and cost alerts verified.
- [ ] Application rollback rehearsed.
- [ ] Database forward-recovery procedure reviewed.
- [ ] Production release approval and main-branch controls verified.

Until these controls are evidenced, Stage 1 operational readiness remains open.
