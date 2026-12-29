import "server-only";

import {
  createHash,
  createHmac,
  randomUUID,
  timingSafeEqual,
} from "node:crypto";

import { createAdminClient } from "@/lib/supabase/admin";
import { assessV1AgeEligibility, preserveRecordedAgeAssurance } from "@/lib/identity/account-policy";

export const LEGAL_DOCUMENT_VERSION = "2026-10-26-r2";
export const LEGAL_CONSENT_COOKIE = "agore_legal_consent";

export type LegalConsentMode = "email" | "oauth";

type LegalConsentClaims = {
  version: 1 | 2;
  mode: LegalConsentMode;
  nonce: string;
  issuedAt: number;
  expiresAt: number;
  ageConfirmed: true;
  ageCohort?: "teen" | "adult";
  ageTransitionDate?: string | null;
  countryCode?: string;
  ageAssuranceMethod?: "self_attestation";
  termsVersion: string;
  privacyVersion: string;
  guidelinesVersion: string;
  emailHash?: string;
};

type RecordConsentResult =
  | { ok: true }
  | {
      ok: false;
      status: 400 | 403 | 500;
      reason: string;
    };

function getSigningSecret() {
  const secret = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!secret || secret.length < 32) {
    throw new Error(
      "A valid server-side Supabase service-role key is required to sign legal acknowledgements.",
    );
  }

  return secret;
}

function hashEmail(email: string) {
  return createHash("sha256")
    .update(email.trim().toLowerCase())
    .digest("hex");
}

function signPayload(encodedPayload: string) {
  return createHmac("sha256", getSigningSecret())
    .update(encodedPayload)
    .digest("base64url");
}

export function createLegalConsentToken(
  mode: LegalConsentMode,
  email: string | undefined,
  dateOfBirth: string,
  countryCode: string,
) {
  const ageAssessment = assessV1AgeEligibility(dateOfBirth);

  if (!ageAssessment.eligible) {
    throw new Error("Agoré accounts are available from age 16.");
  }

  if (!/^[A-Z]{2}$/.test(countryCode)) {
    throw new Error("A valid two-letter country code is required.");
  }

  if (mode === "email" && !email?.trim()) {
    throw new Error(
      "An email address is required for email signup consent.",
    );
  }

  const issuedAt = Math.floor(Date.now() / 1000);
  const lifetimeSeconds =
    mode === "email"
      ? 7 * 24 * 60 * 60
      : 15 * 60;

  const claims: LegalConsentClaims = {
    version: 2,
    mode,
    nonce: randomUUID(),
    issuedAt,
    expiresAt: issuedAt + lifetimeSeconds,
    ageConfirmed: true,
    ageCohort: ageAssessment.cohort,
    ageTransitionDate: ageAssessment.adultTransitionDate,
    countryCode,
    ageAssuranceMethod: "self_attestation",
    termsVersion: LEGAL_DOCUMENT_VERSION,
    privacyVersion: LEGAL_DOCUMENT_VERSION,
    guidelinesVersion: LEGAL_DOCUMENT_VERSION,
    ...(mode === "email" && email
      ? { emailHash: hashEmail(email) }
      : {}),
  };

  const encodedPayload = Buffer
    .from(JSON.stringify(claims))
    .toString("base64url");

  return `${encodedPayload}.${signPayload(encodedPayload)}`;
}

export function verifyLegalConsentToken(
  token: string,
): LegalConsentClaims | null {
  try {
    const parts = token.split(".");

    if (parts.length !== 2 || !parts[0] || !parts[1]) {
      return null;
    }

    const [encodedPayload, suppliedSignature] = parts;
    const expectedSignature = signPayload(encodedPayload);
    const suppliedBuffer = Buffer.from(
      suppliedSignature,
      "base64url",
    );
    const expectedBuffer = Buffer.from(
      expectedSignature,
      "base64url",
    );

    if (
      suppliedBuffer.length !== expectedBuffer.length ||
      !timingSafeEqual(suppliedBuffer, expectedBuffer)
    ) {
      return null;
    }

    const parsed: unknown = JSON.parse(
      Buffer.from(encodedPayload, "base64url").toString("utf8"),
    );

    if (typeof parsed !== "object" || parsed === null) {
      return null;
    }

    const claims = parsed as Partial<LegalConsentClaims>;
    const now = Math.floor(Date.now() / 1000);

    if (
      (claims.version !== 1 && claims.version !== 2) ||
      (claims.mode !== "email" && claims.mode !== "oauth") ||
      typeof claims.nonce !== "string" ||
      !claims.nonce ||
      typeof claims.issuedAt !== "number" ||
      typeof claims.expiresAt !== "number" ||
      claims.ageConfirmed !== true ||
      claims.termsVersion !== LEGAL_DOCUMENT_VERSION ||
      claims.privacyVersion !== LEGAL_DOCUMENT_VERSION ||
      claims.guidelinesVersion !== LEGAL_DOCUMENT_VERSION ||
      claims.expiresAt <= now ||
      claims.issuedAt > now + 60
    ) {
      return null;
    }

    if (
      claims.version === 2 &&
      (
        (claims.ageCohort !== "teen" && claims.ageCohort !== "adult") ||
        typeof claims.countryCode !== "string" ||
        !/^[A-Z]{2}$/.test(claims.countryCode) ||
        claims.ageAssuranceMethod !== "self_attestation" ||
        (claims.ageTransitionDate !== null &&
          (typeof claims.ageTransitionDate !== "string" ||
            !/^\d{4}-\d{2}-\d{2}$/.test(claims.ageTransitionDate))) ||
        (claims.ageCohort === "adult" && claims.ageTransitionDate !== null) ||
        (claims.ageCohort === "teen" && claims.ageTransitionDate === null)
      )
    ) {
      return null;
    }

    if (
      claims.mode === "email" &&
      (
        typeof claims.emailHash !== "string" ||
        !/^[a-f0-9]{64}$/.test(claims.emailHash)
      )
    ) {
      return null;
    }

    return claims as LegalConsentClaims;
  } catch {
    return null;
  }
}

export async function recordLegalConsentForUser({
  userId,
  userEmail,
  token,
  oauthCookieToken,
}: {
  userId: string;
  userEmail: string | undefined;
  token: string;
  oauthCookieToken: string | null;
}): Promise<RecordConsentResult> {
  const claims = verifyLegalConsentToken(token);

  if (!claims) {
    return {
      ok: false,
      status: 400,
      reason: "The signup acknowledgement is invalid or expired.",
    };
  }

  if (claims.mode === "email") {
    if (
      !userEmail ||
      claims.emailHash !== hashEmail(userEmail)
    ) {
      return {
        ok: false,
        status: 403,
        reason: "The acknowledgement does not match the account email.",
      };
    }
  } else if (oauthCookieToken !== token) {
    return {
      ok: false,
      status: 403,
      reason:
        "The Google signup acknowledgement does not match this browser's signup flow.",
    };
  }

  const admin = createAdminClient();

  const {
    data: { user },
    error: getUserError,
  } = await admin.auth.admin.getUserById(userId);

  if (getUserError || !user) {
    return {
      ok: false,
      status: 500,
      reason:
        "The account's legal acknowledgement could not be retrieved.",
    };
  }

  const appMetadata = user.app_metadata ?? {};
  const storedHistory = appMetadata.agore_legal_acceptance_history;

  const history: Array<Record<string, unknown>> =
    Array.isArray(storedHistory)
      ? storedHistory.filter(
          (entry): entry is Record<string, unknown> =>
            typeof entry === "object" && entry !== null,
        )
      : [];

  if (history.some((entry) => entry.token_id === claims.nonce)) {
    return { ok: true };
  }

  const recordedAt = new Date().toISOString();
  const proposedAgeAssurance = claims.version === 2
    ? {
        cohort: claims.ageCohort,
        transition_date: claims.ageTransitionDate,
        country_code: claims.countryCode,
        method: claims.ageAssuranceMethod,
        assurance_level: "self_attested",
        recorded_at: recordedAt,
      }
    : {
        cohort: "adult",
        transition_date: null,
        country_code: null,
        method: "legacy_18_plus_self_attestation",
        assurance_level: "self_attested",
        recorded_at: recordedAt,
      };

  const ageAssurance = preserveRecordedAgeAssurance(appMetadata, proposedAgeAssurance);
  if (!ageAssurance) {
    return {
      ok: false,
      status: 403,
      reason: "The signup acknowledgement conflicts with the account's recorded age eligibility.",
    };
  }

  const acceptance = {
    token_id: claims.nonce,
    accepted_at: new Date(
      claims.issuedAt * 1000,
    ).toISOString(),
    recorded_at: recordedAt,
    age_confirmed: true,
    age_cohort: ageAssurance.cohort,
    age_country_code: ageAssurance.country_code,
    age_confirmation_method: ageAssurance.method,
    age_assurance_level: ageAssurance.assurance_level,
    terms_version: claims.termsVersion,
    privacy_version: claims.privacyVersion,
    guidelines_version: claims.guidelinesVersion,
    method:
      claims.mode === "email"
        ? "email_signup"
        : "google_oauth_signup",
  };

  const nextHistory = [
    ...history.slice(-19),
    acceptance,
  ];

  const { error: updateError } =
    await admin.auth.admin.updateUserById(userId, {
      app_metadata: {
        ...appMetadata,
        agore_legal_acceptance_history: nextHistory,
        agore_age_assurance: ageAssurance,
      },
    });

  if (updateError) {
    console.error(
      "Agoré legal acknowledgement could not be recorded:",
      updateError.message,
    );

    return {
      ok: false,
      status: 500,
      reason:
        "The signup acknowledgement could not be saved.",
    };
  }

  return { ok: true };
}
