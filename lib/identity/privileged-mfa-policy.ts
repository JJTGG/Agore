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
