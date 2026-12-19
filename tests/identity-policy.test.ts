import assert from "node:assert/strict";
import { test } from "node:test";

import {
  assessV1AgeEligibility,
  canAdministerOrganization,
  isValidCountryCode,
  resolveAgeCohort,
  resolveAgeCohortFromAppMetadata,
  preserveRecordedAgeAssurance,
  requiresMfaChallenge,
  hasVerifiedTotpFactor,
  getSafeAuthReturnPath,
  canCreateV1AccountType,
  TEEN_FEATURE_ACCESS,
  V1_ACCOUNT_TYPES,
} from "../lib/identity/account-policy";

const today = new Date("2026-12-14T12:00:00.000Z");

test("enforces the approved 16-year minimum at the exact birthday boundary", () => {
  assert.equal(
    assessV1AgeEligibility("2010-12-15", today).reason,
    "under_minimum_age",
  );
  assert.equal(
    assessV1AgeEligibility("2010-12-13", today).cohort,
    "teen",
  );
  assert.equal(
    assessV1AgeEligibility("2008-12-14", today).cohort,
    "adult",
  );
});

test("rejects malformed, impossible, and future dates of birth", () => {
  assert.equal(
    assessV1AgeEligibility("2010-02-30", today).reason,
    "invalid_date",
  );
  assert.equal(
    assessV1AgeEligibility("14/12/2010", today).reason,
    "invalid_date",
  );
  assert.equal(
    assessV1AgeEligibility("2027-01-01", today).reason,
    "future_date",
  );
});

test("rejects impossible protected age-transition dates", () => {
  assert.equal(
    resolveAgeCohort(
      { cohort: "teen", transition_date: "2026-02-30" },
      today,
    ),
    null,
  );
  assert.equal(
    resolveAgeCohort(
      { cohort: "teen", transition_date: "2026-13-01" },
      today,
    ),
    null,
  );
});

test("calculates the adult transition date for teen accounts without retaining DOB", () => {
  const result = assessV1AgeEligibility("2010-12-13", today);

  assert.equal(result.eligible, true);

  if (result.eligible) {
    assert.equal(result.cohort, "teen");
    assert.equal(result.adultTransitionDate, "2028-12-13");
  }
});

test("allows Personal and non-monetized Creator contexts for teens only", () => {
  assert.deepEqual(V1_ACCOUNT_TYPES, [
    "personal",
    "creator",
    "organization",
  ]);
  assert.equal(canCreateV1AccountType("teen", "personal"), true);
  assert.equal(canCreateV1AccountType("teen", "creator"), true);
  assert.equal(canCreateV1AccountType("teen", "organization"), false);
  assert.equal(canCreateV1AccountType("adult", "organization"), true);
});

test("requires adult cohort and MFA for Organization administration", () => {
  assert.equal(canAdministerOrganization("teen", true), false);
  assert.equal(canAdministerOrganization("adult", false), false);
  assert.equal(canAdministerOrganization("adult", true), true);
});

test("keeps teen financial, paid, and LIVE capabilities disabled", () => {
  assert.equal(TEEN_FEATURE_ACCESS.freeSocialContent, true);
  assert.equal(TEEN_FEATURE_ACCESS.freeCommunities, true);
  assert.equal(TEEN_FEATURE_ACCESS.freeEvents, true);
  assert.equal(TEEN_FEATURE_ACCESS.freeStickers, true);
  assert.equal(TEEN_FEATURE_ACCESS.giftWallet, false);
  assert.equal(TEEN_FEATURE_ACCESS.creditPurchases, false);
  assert.equal(TEEN_FEATURE_ACCESS.paidGifting, false);
  assert.equal(TEEN_FEATURE_ACCESS.crypto, false);
  assert.equal(TEEN_FEATURE_ACCESS.creatorPayouts, false);
  assert.equal(TEEN_FEATURE_ACCESS.paidSubscriptions, false);
  assert.equal(TEEN_FEATURE_ACCESS.paidStickers, false);
  assert.equal(TEEN_FEATURE_ACCESS.liveHosting, false);
});

test("validates ISO-style country codes and rejects malformed values", () => {
  assert.equal(isValidCountryCode("NG"), true);
  assert.equal(isValidCountryCode("US"), true);
  assert.equal(isValidCountryCode("NGA"), false);
  assert.equal(isValidCountryCode("1G"), false);
  assert.equal(isValidCountryCode("ZZ"), false);
  assert.equal(isValidCountryCode("EU"), false);
});

test("automatically transitions a protected teen record to adult at 18", () => {
  assert.equal(
    resolveAgeCohort(
      { cohort: "teen", transition_date: "2026-12-14" },
      today,
    ),
    "adult",
  );
  assert.equal(
    resolveAgeCohort(
      { cohort: "teen", transition_date: "2026-12-15" },
      today,
    ),
    "teen",
  );
  assert.equal(
    resolveAgeCohort(
      { cohort: "teen", transition_date: null },
      today,
    ),
    null,
  );
});

test("resolves the protected age record before allowing profile creation", () => {
  assert.equal(
    resolveAgeCohortFromAppMetadata({
      agore_age_assurance: {
        cohort: "teen",
        transition_date: "2028-12-13",
      },
    }, today),
    "teen",
  );
  assert.equal(
    resolveAgeCohortFromAppMetadata({
      agore_age_assurance: {
        cohort: "teen",
        transition_date: "2026-12-14",
      },
    }, today),
    "adult",
  );
  assert.equal(
    resolveAgeCohortFromAppMetadata({
      agore_age_assurance: {
        cohort: "adult",
        transition_date: null,
      },
    }, today),
    "adult",
  );
  assert.equal(
    resolveAgeCohortFromAppMetadata({}),
    null,
  );
});

test("recognizes only the legacy 18+ self-attestation as adult", () => {
  assert.equal(
    resolveAgeCohortFromAppMetadata({
      agore_legal_acceptance_history: [
        {
          age_confirmed: true,
          age_confirmation_method: "self_attestation",
        },
      ],
    }),
    "adult",
  );
  assert.equal(
    resolveAgeCohortFromAppMetadata({
      agore_legal_acceptance_history: [
        {
          age_confirmed: true,
          age_confirmation_method: "unknown",
        },
      ],
    }),
    null,
  );
});

test("requires a second-factor challenge only when the session needs AAL2", () => {
  assert.equal(requiresMfaChallenge("aal1", "aal2"), true);
  assert.equal(requiresMfaChallenge(null, "aal2"), true);
  assert.equal(requiresMfaChallenge("aal2", "aal2"), false);
  assert.equal(requiresMfaChallenge("aal1", "aal1"), false);
  assert.equal(requiresMfaChallenge("aal1", null), false);
});

test("restricts post-MFA return paths to known internal destinations", () => {
  assert.equal(getSafeAuthReturnPath("/auth/update-password"), "/auth/update-password");
  assert.equal(getSafeAuthReturnPath("/onboarding"), "/onboarding");
  assert.equal(getSafeAuthReturnPath("/home"), "/home");
  assert.equal(getSafeAuthReturnPath("https://attacker.example"), "/home");
  assert.equal(getSafeAuthReturnPath("//attacker.example"), "/home");
  assert.equal(getSafeAuthReturnPath("/admin"), "/home");
  assert.equal(getSafeAuthReturnPath(null), "/home");
});

test("requires at least one verified TOTP factor for privileged access", () => {
  assert.equal(hasVerifiedTotpFactor(null), false);
  assert.equal(hasVerifiedTotpFactor([]), false);
  assert.equal(
    hasVerifiedTotpFactor([{ status: "unverified" }]),
    false,
  );
  assert.equal(
    hasVerifiedTotpFactor([
      { status: "unverified" },
      { status: "verified" },
    ]),
    true,
  );
});

test("a second consent token cannot change an existing teen cohort or birthday boundary", () => {
  const teen = { cohort: "teen", transition_date: "2027-12-14", country_code: "NG" };
  const adult = { cohort: "adult", transition_date: null };
  const metadata = { agore_age_assurance: teen };
  assert.equal(preserveRecordedAgeAssurance({}, teen, today), teen);
  assert.equal(preserveRecordedAgeAssurance(metadata, adult, today), null);
  assert.equal(preserveRecordedAgeAssurance(metadata, { ...teen, transition_date: "2027-01-01" }, today), null);
  assert.equal(preserveRecordedAgeAssurance(metadata, { ...teen, country_code: "GB" }, today), teen);
  assert.equal(preserveRecordedAgeAssurance(metadata, adult, new Date("2027-12-14T00:00:00Z")), teen);
});

test("malformed stored age assurance is not replaced by a signup token", () => {
  const adult = { cohort: "adult", transition_date: null };
  for (const stored of [null, {}, "adult", { cohort: "teen", transition_date: "2027-02-30" }]) {
    assert.equal(preserveRecordedAgeAssurance({ agore_age_assurance: stored }, adult, today), null);
  }
  assert.equal(preserveRecordedAgeAssurance({}, { cohort: "adult", transition_date: "2027-12-14" }, today), null);
});
