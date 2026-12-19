import assert from "node:assert/strict";
import { test } from "node:test";

import { assessPrivilegedMfa, evaluatePrivilegedMfa } from "../lib/identity/privileged-mfa-policy";

test("fails closed when verified-factor lookup is unavailable", () => {
  assert.deepEqual(
    assessPrivilegedMfa({
      factorLookupFailed: true,
      hasVerifiedTotp: false,
    }),
    { status: 503, code: "ADMIN_MFA_UNAVAILABLE" },
  );
});

test("requires a verified TOTP factor before checking assurance", () => {
  assert.deepEqual(
    assessPrivilegedMfa({ hasVerifiedTotp: false, currentLevel: "aal2" }),
    { status: 403, code: "ADMIN_MFA_ENROLLMENT_REQUIRED" },
  );
});

test("fails closed when assurance lookup is unavailable", () => {
  assert.deepEqual(
    assessPrivilegedMfa({
      hasVerifiedTotp: true,
      assuranceLookupFailed: true,
      currentLevel: "aal2",
    }),
    { status: 503, code: "ADMIN_MFA_UNAVAILABLE" },
  );
});

test("requires AAL2 after verified TOTP enrollment", () => {
  for (const currentLevel of [undefined, null, "aal1"]) {
    assert.deepEqual(
      assessPrivilegedMfa({ hasVerifiedTotp: true, currentLevel }),
      { status: 403, code: "ADMIN_MFA_REQUIRED" },
    );
  }
});

test("allows privileged access only with a verified TOTP factor and AAL2", () => {
  assert.equal(
    assessPrivilegedMfa({ hasVerifiedTotp: true, currentLevel: "aal2" }),
    null,
  );
});

test("does not let AAL2 bypass the verified-factor requirement", () => {
  assert.deepEqual(
    assessPrivilegedMfa({ hasVerifiedTotp: false, currentLevel: "aal2" }),
    { status: 403, code: "ADMIN_MFA_ENROLLMENT_REQUIRED" },
  );
});

test("the provider workflow reaches the assurance lookup for a verified factor", async () => {
  const calls: string[] = [];
  const result = await evaluatePrivilegedMfa(
    async () => { calls.push("factors"); return { hasVerifiedTotp: true, failed: false }; },
    async () => { calls.push("assurance"); return { currentLevel: "aal2", failed: false }; },
  );
  assert.equal(result, null);
  assert.deepEqual(calls, ["factors", "assurance"]);
});

test("the provider workflow never skips assurance and denies weak sessions", async () => {
  for (const currentLevel of ["aal1", null, undefined]) {
    assert.deepEqual(await evaluatePrivilegedMfa(
      async () => ({ hasVerifiedTotp: true, failed: false }),
      async () => ({ currentLevel, failed: false }),
    ), { status: 403, code: "ADMIN_MFA_REQUIRED" });
  }
});

test("the provider workflow does not proceed without enrollment and fails closed on errors", async () => {
  let assuranceCalls = 0;
  assert.deepEqual(await evaluatePrivilegedMfa(
    async () => ({ hasVerifiedTotp: false, failed: false }),
    async () => { assuranceCalls++; return { currentLevel: "aal2", failed: false }; },
  ), { status: 403, code: "ADMIN_MFA_ENROLLMENT_REQUIRED" });
  assert.equal(assuranceCalls, 0);
  assert.deepEqual(await evaluatePrivilegedMfa(
    async () => ({ hasVerifiedTotp: true, failed: false }),
    async () => { throw new Error("provider unavailable"); },
  ), { status: 503, code: "ADMIN_MFA_UNAVAILABLE" });
});
