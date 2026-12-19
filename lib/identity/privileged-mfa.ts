import { NextResponse } from "next/server";
import { getSharedBackendPhase } from "@/lib/compatibility/contract";
import type { createClient } from "@/lib/supabase/server";
import { hasVerifiedTotpFactor } from "@/lib/identity/account-policy";
import { evaluatePrivilegedMfa } from "@/lib/identity/privileged-mfa-policy";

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
  const phase = await getSharedBackendPhase();
  if (phase === "legacy") return { ok: true };
  if (phase !== "v1") return failure(503, "ADMIN_MFA_UNAVAILABLE", "Account security upgrade is in progress.");
  const decision = await evaluatePrivilegedMfa(
    async () => {
      const { data, error } = await supabase.auth.mfa.listFactors();
      return {
        hasVerifiedTotp: hasVerifiedTotpFactor(data?.totp ?? []),
        failed: Boolean(error),
      };
    },
    async () => {
      const { data, error } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      return { currentLevel: data?.currentLevel, failed: Boolean(error) };
    },
  );

  if (decision) {
    const message =
      decision.code === "ADMIN_MFA_ENROLLMENT_REQUIRED"
        ? `A verified authenticator is required for ${surface} access. Enroll one in Login & Security settings.`
        : decision.code === "ADMIN_MFA_REQUIRED"
          ? `Complete authenticator verification before accessing ${surface}.`
          : `${surface} security requirements could not be verified.`;
    return failure(decision.status, decision.code, message);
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
