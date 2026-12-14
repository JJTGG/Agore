import assert from "node:assert/strict";
import { test } from "node:test";

import { assessPrivilegedMfa } from "../lib/identity/privileged-mfa-policy";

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
