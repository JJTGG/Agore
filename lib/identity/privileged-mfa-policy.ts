export type PrivilegedMfaFailure = {
  status: 403 | 503;
  code:
    | "ADMIN_MFA_UNAVAILABLE"
    | "ADMIN_MFA_ENROLLMENT_REQUIRED"
    | "ADMIN_MFA_REQUIRED";
};

export type PrivilegedMfaAssessment = {
  factorLookupFailed?: boolean;
  hasVerifiedTotp: boolean;
  assuranceLookupFailed?: boolean;
  currentLevel?: string | null;
};

/** Pure policy decision; callers must authenticate and authorize role first. */
export function assessPrivilegedMfa(
  assessment: PrivilegedMfaAssessment,
): PrivilegedMfaFailure | null {
  if (assessment.factorLookupFailed) {
    return { status: 503, code: "ADMIN_MFA_UNAVAILABLE" };
  }

  if (!assessment.hasVerifiedTotp) {
    return { status: 403, code: "ADMIN_MFA_ENROLLMENT_REQUIRED" };
  }

  if (assessment.assuranceLookupFailed) {
    return { status: 503, code: "ADMIN_MFA_UNAVAILABLE" };
  }

  if (assessment.currentLevel !== "aal2") {
    return { status: 403, code: "ADMIN_MFA_REQUIRED" };
  }

  return null;
}

/** Separate provider lookups from the policy so the real two-step flow is testable.
 * A verified factor is necessary, never sufficient, to authorize privileged access.
 */
export async function evaluatePrivilegedMfa(
  lookupFactors: () => Promise<{ hasVerifiedTotp: boolean; failed: boolean }>,
  lookupAssurance: () => Promise<{ currentLevel?: string | null; failed: boolean }>,
): Promise<PrivilegedMfaFailure | null> {
  try {
    const factors = await lookupFactors();
    if (factors.failed || !factors.hasVerifiedTotp) {
      return assessPrivilegedMfa({
        factorLookupFailed: factors.failed,
        hasVerifiedTotp: factors.hasVerifiedTotp,
      });
    }

    const assurance = await lookupAssurance();
    return assessPrivilegedMfa({
      hasVerifiedTotp: true,
      assuranceLookupFailed: assurance.failed,
      currentLevel: assurance.currentLevel,
    });
  } catch {
    return { status: 503, code: "ADMIN_MFA_UNAVAILABLE" };
  }
}
