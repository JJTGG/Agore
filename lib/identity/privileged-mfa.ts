import { NextResponse } from "next/server";
import type { createClient } from "@/lib/supabase/server";
import { hasVerifiedTotpFactor } from "@/lib/identity/account-policy";
import { assessPrivilegedMfa } from "@/lib/identity/privileged-mfa-policy";

type ServerSupabaseClient = Awaited<ReturnType<typeof createClient>>;

export type PrivilegedMfaFailureCode =
  | "ADMIN_MFA_UNAVAILABLE"
  | "ADMIN_MFA_ENROLLMENT_REQUIRED"
  | "ADMIN_MFA_REQUIRED";

export type PrivilegedMfaResult =
  | { ok: true }
  | {
      ok: false;
      status: 403 | 503;
      code: PrivilegedMfaFailureCode;
      error: string;
    };

function failure(status: 403 | 503, code: PrivilegedMfaFailureCode, error: string): PrivilegedMfaResult {
  return { ok: false, status, code, error };
}

/** Shared fail-closed MFA policy. Call after authenticating and authorizing the user's role. */
export async function verifyPrivilegedMfa(
  supabase: ServerSupabaseClient,
  surface: "administrative" | "Founder tools" | "support operations",
): Promise<PrivilegedMfaResult> {
  const { data: factorsData, error: factorsError } = await supabase.auth.mfa.listFactors();

  if (factorsError) {
    console.error(`Unable to verify Agore ${surface} MFA enrollment:`, factorsError);
    const decision = assessPrivilegedMfa({
      factorLookupFailed: true,
      hasVerifiedTotp: false,
    });
    return failure(
      decision!.status,
      decision!.code,
      `${surface} security requirements could not be verified.`,
    );
  }

  const hasVerifiedTotp = hasVerifiedTotpFactor(factorsData?.totp ?? []);
  const enrollmentDecision = assessPrivilegedMfa({ hasVerifiedTotp });

  if (enrollmentDecision) {
    return failure(
      enrollmentDecision.status,
      enrollmentDecision.code,
      `A verified authenticator is required for ${surface} access. Enroll one in Login & Security settings.`,
    );
  }

  const { data: assurance, error: assuranceError } =
    await supabase.auth.mfa.getAuthenticatorAssuranceLevel();

  if (assuranceError) {
    console.error(`Unable to verify Agore ${surface} MFA assurance:`, assuranceError);
    const decision = assessPrivilegedMfa({
      hasVerifiedTotp: true,
      assuranceLookupFailed: true,
    });
    return failure(
      decision!.status,
      decision!.code,
      `${surface} security requirements could not be verified.`,
    );
  }

  const decision = assessPrivilegedMfa({
    hasVerifiedTotp: true,
    currentLevel: assurance.currentLevel,
  });

  if (decision) {
    return failure(
      decision.status,
      decision.code,
      `Complete authenticator verification before accessing ${surface}.`,
    );
  }

  return { ok: true };
}

export function privilegedMfaFailureResponse(
  result: Extract<PrivilegedMfaResult, { ok: false }>,
) {
  return NextResponse.json(
    { error: result.error, code: result.code },
    { status: result.status, headers: { "Cache-Control": "private, no-store" } },
  );
}
