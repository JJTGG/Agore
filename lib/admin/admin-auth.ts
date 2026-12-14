
import { NextResponse } from "next/server";
import type { User } from "@supabase/supabase-js";

import { hasVerifiedTotpFactor } from "@/lib/identity/account-policy";
import { createAdminClient } from "@/lib/supabase/admin";
import { createClient } from "@/lib/supabase/server";

export type AdminRole =
  | "founder"
  | "super_admin"
  | "platform_admin"
  | "moderator"
  | "analyst";

export type AdminCapability =
  | "overview"
  | "reports"
  | "moderation"
  | "users";

type AdminClient = ReturnType<typeof createAdminClient>;

export type AdminAuthorization =
  | {
      ok: true;
      context: {
        user: User;
        admin: AdminClient;
        role: AdminRole;
      };
    }
  | {
      ok: false;
      response: NextResponse;
    };

const rolesByCapability: Record<
  AdminCapability,
  readonly AdminRole[]
> = {
  overview: [
    "founder",
    "super_admin",
    "platform_admin",
    "moderator",
    "analyst",
  ],
  reports: [
    "founder",
    "super_admin",
    "platform_admin",
    "moderator",
    "analyst",
  ],
  moderation: [
    "founder",
    "super_admin",
    "platform_admin",
    "moderator",
  ],
  users: [
    "founder",
    "super_admin",
    "platform_admin",
  ],
};

function privateJson(payload: unknown, status: number) {
  return NextResponse.json(payload, {
    status,
    headers: {
      "Cache-Control": "private, no-store",
    },
  });
}

function isAdminRole(value: unknown): value is AdminRole {
  return (
    value === "founder" ||
    value === "super_admin" ||
    value === "platform_admin" ||
    value === "moderator" ||
    value === "analyst"
  );
}

export async function requireAdminAccess(
  capability: AdminCapability,
): Promise<AdminAuthorization> {
  const supabase = await createClient();

  const {
    data: { user },
    error: authError,
  } = await supabase.auth.getUser();

  if (authError || !user) {
    return {
      ok: false,
      response: privateJson(
        { error: "Authentication required." },
        401,
      ),
    };
  }

  const {
    data: factorsData,
    error: factorsError,
  } = await supabase.auth.mfa.listFactors();

  if (factorsError) {
    console.error(
      "Unable to verify Agore administrator MFA enrollment:",
      factorsError,
    );

    return {
      ok: false,
      response: privateJson(
        {
          error: "Administrative security requirements could not be verified.",
          code: "ADMIN_MFA_UNAVAILABLE",
        },
        503,
      ),
    };
  }

  if (!hasVerifiedTotpFactor(factorsData?.totp)) {
    return {
      ok: false,
      response: privateJson(
        {
          error: "A verified authenticator is required for administrative access. Enroll one in Login & Security settings.",
          code: "ADMIN_MFA_ENROLLMENT_REQUIRED",
        },
        403,
      ),
    };
  }

  const {
    data: assurance,
    error: assuranceError,
  } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();

  if (assuranceError) {
    console.error(
      "Unable to verify Agore administrator MFA assurance:",
      assuranceError,
    );

    return {
      ok: false,
      response: privateJson(
        {
          error: "Administrative security requirements could not be verified.",
          code: "ADMIN_MFA_UNAVAILABLE",
        },
        503,
      ),
    };
  }

  if (assurance.currentLevel !== "aal2") {
    return {
      ok: false,
      response: privateJson(
        {
          error: "Complete authenticator verification before accessing administration.",
          code: "ADMIN_MFA_REQUIRED",
        },
        403,
      ),
    };
  }

  let admin: AdminClient;

  try {
    admin = createAdminClient();
  } catch (error) {
    console.error(
      "Unable to initialize Agore admin authorization:",
      error,
    );

    return {
      ok: false,
      response: privateJson(
        { error: "Admin authorization is unavailable." },
        503,
      ),
    };
  }

  const { data: roleData, error: roleError } =
    await admin.rpc("agore_get_admin_role", {
      candidate_user_id: user.id,
    });

  if (roleError) {
    console.error(
      "Failed to verify Agore administrative access:",
      roleError,
    );

    return {
      ok: false,
      response: privateJson(
        { error: "Unable to verify administrative access." },
        503,
      ),
    };
  }

  if (
    !isAdminRole(roleData) ||
    !rolesByCapability[capability].includes(roleData)
  ) {
    return {
      ok: false,
      response: privateJson(
        { error: "Administrative access required." },
        403,
      ),
    };
  }

  return {
    ok: true,
    context: {
      user,
      admin,
      role: roleData,
    },
  };
}
