# MFA Recovery Architecture

**Status:** Design baseline for implementation; not production-ready and not an authorization to deploy migrations.
**Scope:** First-party recovery for users who have lost access to every verified TOTP authenticator.
**Current state:** Agoré supports Supabase Auth TOTP and AAL2 enforcement. It does not yet issue or consume recovery codes.

## 1. Security objectives

1. Let a legitimate account holder regain a controlled path to enroll a replacement authenticator.
2. Never let a recovery code satisfy MFA, create an AAL2 session, or authorize privileged operations.
3. Make every recovery code single-use under concurrent requests.
4. Bind recovery progress to the authenticated user, a short-lived server-side recovery grant, and a narrowly scoped purpose.
5. Fail closed when recovery state, rate limiting, database access, or security-event recording cannot be verified.
6. Avoid account enumeration and avoid exposing whether an account has recovery codes configured.

## 2. Explicit non-goals

- Recovery codes are not a second-factor substitute for normal sign-in.
- Recovery codes do not authorize admin, Founder, or Support actions.
- Support staff do not manually unenroll factors or bypass AAL2 through this flow.
- Email possession alone does not prove possession of a recovery code.
- This design does not claim to revoke already-issued access-token JWTs immediately.

## 3. Proposed lifecycle

### A. Enrollment and issuance

1. Require an authenticated session at AAL2, with at least one verified TOTP factor.
2. Require a fresh TOTP challenge immediately before issuing or rotating codes.
3. Generate 10 independent, cryptographically random codes. Each code must contain at least 128 bits of entropy before encoding; use an unambiguous alphabet and a versioned format.
4. Display the complete set once. Do not return plaintext codes again from any API or database.
5. Persist only keyed HMAC digests, using a dedicated server-side secret held outside the database. Include a key-version identifier to support controlled secret rotation.
6. Issuing a new set atomically revokes all unused codes from the prior set.
7. Require explicit acknowledgement that codes have been saved securely before leaving the one-time display. Do not treat acknowledgement as proof of durable storage.

### B. Recovery initiation

1. User authenticates through the ordinary Supabase Auth sign-in flow. Recovery codes are not accepted as a password or as a direct sign-in credential.
2. User enters one recovery code from an authenticated AAL1 session that cannot reach privileged operations.
3. Server validates the session identity, code format, active code-set version, and rate-limit decision.
4. A database transaction atomically consumes the matching unused code and creates a short-lived recovery grant bound to that user and the current authenticated session.
5. The grant is opaque, high entropy, stored only as a digest, expires quickly, and is single-purpose. It is not an access token and must never be placed in URL query parameters, local storage, or user metadata.
6. Return a generic failure for invalid, expired, revoked, or already-consumed codes. Do not reveal account recovery configuration.

### C. Replacement authenticator enrollment

1. The recovery grant authorizes only the replacement-authenticator enrollment workflow.
2. It does not change Supabase assurance level and does not exempt privileged APIs from their normal AAL2 checks.
3. Permit only the minimum application routes needed to display enrollment, verify the new TOTP factor, and complete recovery.
4. Require a newly enrolled TOTP factor to be verified by a fresh challenge.
5. Confirm through Supabase Auth that the session has reached AAL2 and that at least one verified TOTP factor exists.
6. Only then mark the recovery grant completed and invalidate any remaining grants for the same recovery operation.
7. If enrollment fails or the grant expires, the user must begin again with another unused recovery code. A consumed code is never restored.

### D. Rotation and revocation

- Rotation requires AAL2 plus fresh TOTP verification.
- Rotation invalidates every prior unused code atomically.
- Password changes, account security events, suspected compromise, or an administrator-approved account recovery response may trigger revocation according to a separately specified policy.
- Factor removal alone must not silently create a recovery grant.
- Recovery-code status should expose only safe metadata such as whether a set exists and its creation/rotation time, never hashes or code material.

## 4. Persistence and database boundary

Use private, non-API-exposed tables, with RLS enabled and no direct grants to PUBLIC, anon, or authenticated roles.

Proposed records:

### Recovery code set
- User ID.
- Set/version identifier.
- Created and rotated timestamps.
- Revoked timestamp/reason.
- HMAC key version.
- State (active/revoked).

### Recovery code
- Code record ID.
- User ID and set/version identifier.
- HMAC digest.
- Consumed timestamp.
- Created timestamp.

### Recovery grant
- Grant ID.
- User ID.
- Digest of opaque grant secret.
- Session binding digest or equivalent server-verifiable binding.
- Purpose fixed to replacement TOTP enrollment.
- Created, expiry, consumed/completed timestamps.
- State.

The database operation that validates and consumes a code and creates the grant must be one transaction. It must lock the active set/code row or use a conditional update whose affected-row count proves exactly one successful consumer. Two concurrent requests for the same code must not both succeed.

Do not expose a generic SQL function that accepts arbitrary user IDs and returns recovery outcomes. The server must derive the actor from a verified Supabase session; privileged RPC execution must be restricted to the server role. Validate ownership and state again inside the transaction.

## 5. Cryptography

- Generate codes with a cryptographically secure random source; no timestamps, counters, UUIDs, or user-derived values.
- Normalize only documented separators/case. Reject malformed input before database work.
- Store HMAC-SHA-256 digests using a dedicated secret distinct from Supabase keys and other application secrets.
- Compare digests in a constant-time manner where comparison occurs in application code. Prefer database equality lookup on a keyed digest when the RPC performs the match.
- Keep the HMAC secret out of client bundles, logs, database rows, and source control.
- Document secret provisioning, backup, rotation, and incident response before enabling issuance.
- Never log plaintext recovery codes, submitted codes, authenticator seeds, QR payloads, grant secrets, or session tokens.

## 6. Rate limiting and abuse controls

The existing `lib/security/rate-limit.ts` calls `agore_rate_limit`. Read-only inspection on 2026-12-14 confirmed that this function and its backing table exist in the live Agoré Supabase database, but neither has a corresponding migration in the current repository or an entry in the live migration history. Treat this as a migration-provenance gap, not as proof that the live function is absent.

The live function is an authenticated-user, per-bucket fixed-window limiter. It requires `auth.uid()`, uses `private.agore_rate_limits` keyed by user and bucket, and runs as SECURITY INVOKER. Its current privileges permit execution by `authenticated` and `service_role`, not `anon` or PUBLIC. The backing table has RLS with a self-row policy. The function does not accept a code/grant identifier or a trusted client-network identity, and the existing middleware excludes `/api/auth` routes. It therefore cannot serve as the complete recovery abuse-control mechanism.

Before recovery implementation, establish a reproducible rate-limiting mechanism with:
- Limits by authenticated user and recovery action.
- Limits by a privacy-preserving identifier derived from the submitted code or grant.
- Network-level abuse controls using only a hosting-provider-verified client address; never trust arbitrary client-supplied forwarding headers.
- Separate limits for issuance, verification failures, and grant completion.
- Atomic counters or a provider with documented concurrency semantics.
- Defined expiry, cleanup, observability, and fail-closed behavior.
- Generic responses and bounded request bodies.

Do not rely on client-side throttling, in-memory serverless counters, or the live-but-untracked RPC as the sole recovery control. Reconcile its provenance separately without changing production as part of this work.

The current deployment target is Vercel. Its request-header documentation states that Vercel overwrites `x-forwarded-for` at ingress and exposes `x-vercel-forwarded-for` as the corresponding client-IP header. This is a viable candidate for an application-level network key only when the request reaches Vercel through the expected trusted ingress path; never accept a client-supplied forwarding chain or assume the same trust boundary in local development or behind another proxy. Vercel WAF rate limiting is another candidate edge layer: it is available across plans, but metered at a published regional rate of $0.50 per million allowed requests. Hobby and Pro counting keys are IP and JA4 digest; arbitrary header keys are Enterprise-only. Treat WAF limiting as defense in depth, not a replacement for per-user and per-code/grant controls. References: [Vercel request headers](https://vercel.com/docs/headers/request-headers) and [Vercel WAF rate limiting](https://vercel.com/docs/vercel-firewall/vercel-waf/rate-limiting).

The specific network-level provider and its trusted-IP contract remain an implementation decision. No provider is assumed by this design.

## 7. Session and authorization isolation

- A recovery grant is an application capability, not an authentication assurance level.
- Store grant secrets only in a Secure, HttpOnly, SameSite cookie (or an equivalently protected server-side session mechanism), never in JavaScript-readable storage.
- Bind the grant to the Supabase user ID and the current session identity; reject use from a different user or session.
- Use a narrow allowlist for recovery pages and endpoints. All other application and API access remains subject to existing MFA enforcement.
- Every privileged route continues to require a verified TOTP factor and AAL2 independently.
- The global proxy must not broadly exempt the recovery user or the entire auth namespace from MFA. Any exception must be path-specific and backed by server-side grant validation.
- Completion requires a fresh Supabase assurance check; a client claim that enrollment succeeded is insufficient.

## 8. Security event recording

The current `private.agore_events` ledger is a trigger-driven product activity ledger. Live inspection confirmed RLS is enabled and product-event triggers attach it to application tables including profiles, posts, comments, messaging, relationships, reports, and conversations. It has no dedicated account-security event contract. Do not insert recovery events by pretending they are ordinary product events.

The current `private.admin_audit_events` ledger is also unsuitable: its live action and target constraints are limited to privileged administrative actions and administrative target types. It is not a general account-security history.

Design a separate restricted security-event ledger for events such as:
- Recovery codes issued, rotated, and revoked.
- Recovery attempts accepted or rejected (without recording submitted code material).
- Recovery grants created, expired, completed, or rejected.
- Authenticator enrollment completed after recovery.
- Rate-limit decisions and system failures.

Record actor/user ID when known, event type, timestamp, correlation ID, outcome, and minimal non-secret metadata. Keep event payloads free of codes, secrets, IP addresses unless an approved retention/privacy policy requires them, and authentication tokens. Restrict reads and writes to server-side roles. Define retention and access auditing before production use.

Security-event recording failure must not permit a recovery action to bypass its security controls. The transaction boundary and whether event insertion is mandatory/atomic must be finalized in the implementation specification.

## 9. Notifications

After successful recovery and after code-set rotation, send a security notification through a verified account channel. Notification failure must be observable and retriable without replaying a consumed recovery code. Do not include recovery codes or grant secrets in notifications.

The notification provider, delivery guarantees, and retry/dead-letter behavior remain open decisions.

## 10. Required regression and abuse tests

- Only an authenticated user with the correct account can consume their own code.
- Wrong, malformed, expired, revoked, and previously consumed codes fail generically.
- A code succeeds exactly once under concurrent requests.
- A grant cannot be replayed, transferred to another user, transferred to another session, or used after expiry.
- A grant cannot access ordinary application routes or privileged APIs.
- Recovery does not produce AAL2.
- A privileged API rejects AAL1 even when a valid recovery grant exists.
- Replacement TOTP enrollment must be verified before grant completion.
- Failed enrollment does not restore the consumed code.
- Rotation invalidates all old unused codes atomically.
- Rate-limit backend failure denies recovery actions.
- Request size, malformed input, repeated attempts, and account-enumeration behavior are tested.
- No secret-bearing values appear in logs, responses, telemetry, or database-readable API surfaces.
- Database grants, RLS, function search paths, and service-role boundaries are tested in PostgreSQL CI.

## 11. Release gates and unresolved implementation decisions

Do not implement or enable recovery until all of the following are settled and tested:

1. Reproducible rate-limit implementation and trusted network identity contract; separately reconcile the live limiter's missing migration provenance.
2. Server secret provisioning and HMAC key rotation/backup procedure.
3. Exact Supabase Auth behavior for enrolling a replacement TOTP factor from an AAL1 session, including the existing-factor case, and how the application constrains that session during recovery.
4. Recovery-grant cookie/session binding and proxy route allowlist.
5. Database schema, RPC ownership, grants, locking, and atomic event behavior.
6. Security-event retention, access, and notification policy.
7. Recovery-code count, printable format, and user-facing storage guidance.
8. Abuse limits and operational response thresholds.

Read-only inspection also confirmed that the current proxy applies AAL2 enforcement to authenticated application routes except the exact `/auth/mfa` page, while the `/api/auth` namespace is excluded from that proxy check. A recovery page nested under `/auth/mfa/` would not inherit the exact-page exception. Implementation must therefore add only the minimum explicit recovery-page exception and must validate the active recovery grant server-side on every recovery request; it must not widen the exception to ordinary application pages or privileged APIs.

Supabase's current TOTP documentation describes enrollment as enroll → challenge → verify, with successful verification activating the factor and the session assurance level reflecting the completed second factor. This documents the normal flow, but does not settle Agoré's exact AAL1 recovery scenario. Treat that scenario as an explicit integration-test case; do not make a developer-managed local Supabase stack or hosted test project a prerequisite for implementation. Use deterministic unit tests and PostgreSQL CI for the application-owned recovery controls, then add Auth integration coverage through an available isolated CI/test environment when one is provisioned without blocking unrelated development. Any Supabase-specific behavior not exercised in that environment must remain marked unverified.

The live production migration history does not contain all migrations present on this development branch. The repository's preview deployment shares the production Supabase project. Do not test recovery writes, apply migrations, or exercise synthetic recovery flows against that preview. PostgreSQL CI is the required database test path for application-owned schema, grants, RLS, and transaction behavior. Supabase Auth integration testing must use an isolated CI/test environment if and when available; creating or maintaining a developer-local stack or paying for a hosted test project is not a release prerequisite. Do not use production or the shared preview for recovery testing. No production database changes were made during this validation.

## 12. Acceptance rule

MFA recovery is complete only when the entire lifecycle is implemented, automated abuse tests pass, the database privilege model is verified, notification and operational controls are evidenced, and privileged authorization demonstrably remains AAL2-only. A design document, green TypeScript build, or successful happy-path test alone does not satisfy this gate.

## 11. Native Supabase Auth recovery-code capability assessment (2026-12-15)

A review of the current Supabase Auth API specification and upstream SDK implementation found that native MFA recovery-code endpoints have been implemented in the Auth codebase. This does **not** mean the feature is currently available to Agoré's customer project.

The current upstream Auth specification describes:
- Recovery-code status retrieval.
- Generation and regeneration, with plaintext codes returned only once.
- Single-use verification from an AAL1 session.
- Recovery-code verification that upgrades the session to AAL2 and adds `mfa/recovery_code` to the JWT `amr` claim.
- Server-side failed-attempt lockout and IP-based rate limiting.
- Recovery-code generation requiring an existing AAL2 session and at least one other verified factor; recovery codes cannot be the only factor.

The upstream SDK exposes the corresponding `auth.mfa.recoveryCodes.*` methods behind `auth.experimental.recoveryCodes: true`, but its types mark the feature experimental and hidden because recovery codes are not yet publicly available to customer projects.

Upstream Supabase Auth issue [#2979](https://github.com/supabase/auth/issues/2979), opened 2026-12-01 and still open when reviewed, confirms the availability gap:
- Auth server implementation exists behind `GOTRUE_MFA_RECOVERY_CODES_*` configuration.
- The Management API auth configuration has no recovery-code settings.
- The Supabase CLI configuration has no `auth.mfa.recovery_codes` section.
- Consequently, a customer project cannot enable or tune the feature through the supported hosted-project or local-CLI configuration surfaces.

The current Agoré branch pins `@supabase/supabase-js` and `@supabase/auth-js` at 2.117.2. Neither the presence of hidden SDK methods nor the Auth server's OpenAPI routes is sufficient evidence that recovery codes are enabled or supported for Agoré. A developer-local Auth stack is not maintained as a prerequisite for this project.

Supabase's November 13, 2026 product announcement and current account-security help material describe recovery codes for **Supabase dashboard accounts**. Those account-level features are separate from MFA recovery functionality for users of customer projects and must not be conflated.

### Architecture impact

1. Do not replace Agoré's proposed application-managed recovery flow with the native Supabase Auth recovery-code API at this time. The feature cannot currently be enabled for Agoré through supported configuration.
2. Keep the existing design rule: Agoré recovery codes authorize only a short-lived, session-bound replacement-TOTP enrollment grant. They do not produce AAL2 and do not authorize privileged operations.
3. Do not attempt to enable the native feature by injecting undocumented environment variables into the experimental local stack. That would be an unsupported test setup and would not establish hosted-project availability.
4. Reassess native recovery codes when Supabase exposes supported Management API and CLI configuration and publicly documents customer-project availability.
5. If native recovery codes become available later, treat their AAL2 elevation as a distinct security model. A successful native recovery-code verification carries `mfa/recovery_code` in `amr`; checking only for AAL2 plus the existence of a verified TOTP factor would be insufficient to enforce Agoré's current policy. Privileged authorization would need to distinguish a TOTP-verified session from a recovery-code-verified session, and that distinction would need to be enforced consistently across APIs and any database/RLS authorization boundaries.

References:
- [Supabase Auth API specification](https://github.com/supabase/auth/blob/master/openapi.yaml)
- [Supabase Auth issue #2979 — no Management API fields or CLI config](https://github.com/supabase/auth/issues/2979)
- [Supabase JavaScript SDK recovery-code API types](https://github.com/supabase/supabase-js/blob/master/packages/core/auth-js/src/lib/types.ts)
- [Supabase backup sign-in options announcement](https://supabase.com/changelog/account-backup-sign-in) — applies to Supabase accounts, not customer-project Auth.

## 13. Application security gate follow-up — 19 December 2026

The development branch adds a restrictive data-plane MFA gate for application tables, Storage objects and Realtime messages. It checks the authenticated subject's verified-factor state and signed assurance level; missing/unknown assurance fails closed. This complements, rather than replaces, the proxy and privileged safeguards. PostgreSQL fixtures represent the Auth factor table and claims; actual Supabase Auth and Realtime integration remain unverified in an isolated environment. Existing signed URLs and connections are not asserted to be revoked immediately.

The previously untracked HTTP rate limiter now has a forward corrective migration: it preserves the existing bucket limits, uses an atomic saturated counter, and revokes direct client access to its backing table. The migration is not a replacement for the original missing provenance and does not extend this HTTP limiter to all direct database mutations. It does **not** qualify recovery-specific user/code/network rate limiting, secret provisioning, session-bound grants, notification delivery, or replacement TOTP integration. Recovery remains disabled until those gates in sections 10–12 are met.
