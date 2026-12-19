# Shared-backend compatibility release candidate

This branch is an operational bridge, not approval to release V1 publicly. It
is based on the reviewed V1 snapshot and retains the V0 handlers only for
the explicitly recognized legacy database contract. Stage-3 cursor clients
tolerate a legacy response without pagination cursors. The V1 development
branch is not changed by the compatibility candidate.

## Safety boundary

- The service-only phase probe in
  `scripts/compatibility/shared-backend-phase.sql` is a **proposal**, not
  yet a canonical migration. Assign a migration using the CLI after review.
- The application requires authentication before querying the probe.
- The probe distinguishes the unmigrated legacy contract, the complete V1
  contract, and ambiguous or intermediate states. A missing function, failed
  query, unexpected response, or partial schema fails closed.
- A V1 request failure never retries the V0 mutation handler. New
  authenticator enrollment is not offered by this candidate during the
  legacy phase. Privileged MFA enforcement changes alongside the contract;
  the legacy exception belongs only to this compatibility branch.
- This is not a zero-downtime guarantee. A controlled maintenance window
  must stop old requests and drain in-flight handlers before revoking legacy
  write privileges. Recovery and privileged MFA access must be tested.

## Release gates

1. Explain and resolve the historical migration replay discrepancies.
2. Rehearse the full real Supabase migration upgrade outside production,
   including application, Auth, Storage, Realtime, and role behavior.
3. Establish a verified backup and recovery path. Do not export production
   data into GitHub CI artifacts. Record the rollback procedure, including
   the fact that application rollback does not reverse database DDL.
4. Apply the additive phase probe only via an approved migration workflow.
   Verify its service-only grant and recognized legacy contract.
5. Stage the compatibility deployment. Test stable legacy user journeys
   and the corresponding V1 API journeys against disposable test data.
6. During the controlled cutover, drain old requests, apply migrations in
   reviewed order, verify the resulting contract, then release the bridge.
   Do not fall back to an incompatible V0 deployment after revoking rights.
7. Deploy the exact reviewed V1 preview only when the shared database
   contract and application smoke tests pass. Never enable a broken preview
   merely because its Vercel build succeeded.

The included SQL regression fixture uses stub functions only to test phase
classification. It does not replace the full migration replay, functional
integration tests, or a recovery rehearsal.
