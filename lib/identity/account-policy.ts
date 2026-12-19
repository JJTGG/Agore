export const V1_ACCOUNT_TYPES = [
  "personal",
  "creator",
  "organization",
] as const;

export type V1AccountType = (typeof V1_ACCOUNT_TYPES)[number];
export type AgeCohort = "teen" | "adult";

export function requiresMfaChallenge(
  currentLevel: string | null | undefined,
  nextLevel: string | null | undefined,
) {
  return nextLevel === "aal2" && currentLevel !== "aal2";
}

export function hasVerifiedTotpFactor(
  factors: readonly { status?: string }[] | null | undefined,
) {
  return Boolean(factors?.some((factor) => factor.status === "verified"));
}

const SAFE_AUTH_RETURN_PATHS = new Set([
  "/home",
  "/auth/update-password",
  "/onboarding",
]);

export function getSafeAuthReturnPath(value: string | null | undefined) {
  return value && SAFE_AUTH_RETURN_PATHS.has(value)
    ? value
    : "/home";
}

export function isValidCountryCode(value: string) {
  if (!/^[A-Z]{2}$/.test(value)) {
    return false;
  }

  const regionName = new Intl.DisplayNames(["en"], {
    type: "region",
  }).of(value);

  return Boolean(
    regionName &&
      regionName !== value &&
      regionName !== "Unknown Region" &&
      value !== "EU" &&
      value !== "UN"
  );
}

export function resolveAgeCohort(
  record: {
    cohort: AgeCohort;
    transition_date: string | null;
  } | null | undefined,
  today = new Date(),
): AgeCohort | null {
  if (!record || (record.cohort !== "teen" && record.cohort !== "adult")) {
    return null;
  }

  if (record.cohort === "adult") {
    return "adult";
  }

  if (
    typeof record.transition_date !== "string" ||
    !parseDateOnly(record.transition_date)
  ) {
    return null;
  }

  return today.toISOString().slice(0, 10) >= record.transition_date
    ? "adult"
    : "teen";
}

export type AgeAssessment =
  | {
      eligible: false;
      reason: "invalid_date" | "future_date" | "under_minimum_age";
      age: number | null;
      cohort: null;
      adultTransitionDate: null;
    }
  | {
      eligible: true;
      reason: null;
      age: number;
      cohort: AgeCohort;
      adultTransitionDate: string | null;
    };

const MINIMUM_ACCOUNT_AGE = 16;
const ADULT_AGE = 18;

function parseDateOnly(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    return null;
  }

  const [year, month, day] = value.split("-").map(Number);
  const parsed = new Date(Date.UTC(year, month - 1, day));

  if (
    parsed.getUTCFullYear() !== year ||
    parsed.getUTCMonth() !== month - 1 ||
    parsed.getUTCDate() !== day
  ) {
    return null;
  }

  return { year, month, day };
}

function dateParts(value: Date) {
  return {
    year: value.getUTCFullYear(),
    month: value.getUTCMonth() + 1,
    day: value.getUTCDate(),
  };
}

function addYears(date: { year: number; month: number; day: number }, years: number) {
  const transition = new Date(
    Date.UTC(date.year + years, date.month - 1, date.day),
  );

  return transition.toISOString().slice(0, 10);
}

export function resolveAgeCohortFromAppMetadata(
  appMetadata: Record<string, unknown> | null | undefined,
  today = new Date(),
): AgeCohort | null {
  if (!appMetadata) {
    return null;
  }

  const storedRecord = appMetadata.agore_age_assurance;

  if (storedRecord && typeof storedRecord === "object") {
    const record = storedRecord as {
      cohort?: unknown;
      transition_date?: unknown;
    };

    if (
      record.cohort === "adult" &&
      record.transition_date === null
    ) {
      return "adult";
    }

    if (
      record.cohort === "teen" &&
      typeof record.transition_date === "string"
    ) {
      return resolveAgeCohort(
        {
          cohort: "teen",
          transition_date: record.transition_date,
        },
        today,
      );
    }

    return null;
  }

  const history = appMetadata.agore_legal_acceptance_history;

  if (
    Array.isArray(history) &&
    history.some((entry) =>
      typeof entry === "object" &&
      entry !== null &&
      "age_confirmed" in entry &&
      entry.age_confirmed === true &&
      "age_confirmation_method" in entry &&
      entry.age_confirmation_method === "self_attestation"
    )
  ) {
    // The legacy signup flow explicitly required an 18+ attestation.
    return "adult";
  }

  return null;
}

export function assessV1AgeEligibility(
  dateOfBirth: string,
  today = new Date(),
): AgeAssessment {
  const birthDate = parseDateOnly(dateOfBirth);

  if (!birthDate) {
    return {
      eligible: false,
      reason: "invalid_date",
      age: null,
      cohort: null,
      adultTransitionDate: null,
    };
  }

  const currentDate = dateParts(today);

  const future =
    birthDate.year > currentDate.year ||
    (birthDate.year === currentDate.year &&
      birthDate.month > currentDate.month) ||
    (birthDate.year === currentDate.year &&
      birthDate.month === currentDate.month &&
      birthDate.day > currentDate.day);

  if (future) {
    return {
      eligible: false,
      reason: "future_date",
      age: null,
      cohort: null,
      adultTransitionDate: null,
    };
  }

  let age = currentDate.year - birthDate.year;

  if (
    currentDate.month < birthDate.month ||
    (currentDate.month === birthDate.month &&
      currentDate.day < birthDate.day)
  ) {
    age -= 1;
  }

  if (age < MINIMUM_ACCOUNT_AGE) {
    return {
      eligible: false,
      reason: "under_minimum_age",
      age,
      cohort: null,
      adultTransitionDate: null,
    };
  }

  const cohort: AgeCohort =
    age < ADULT_AGE ? "teen" : "adult";

  return {
    eligible: true,
    reason: null,
    age,
    cohort,
    adultTransitionDate:
      cohort === "teen" ? addYears(birthDate, ADULT_AGE) : null,
  };
}

export function canCreateV1AccountType(
  cohort: AgeCohort,
  accountType: V1AccountType,
) {
  if (cohort === "teen") {
    return accountType === "personal" || accountType === "creator";
  }

  return V1_ACCOUNT_TYPES.includes(accountType);
}

export function canAdministerOrganization(
  cohort: AgeCohort,
  mfaEnabled: boolean,
) {
  return cohort === "adult" && mfaEnabled;
}

export const TEEN_FEATURE_ACCESS = {
  freeSocialContent: true,
  freeCommunities: true,
  freeEvents: true,
  freeStickers: true,
  giftWallet: false,
  creditPurchases: false,
  paidGifting: false,
  crypto: false,
  creatorPayouts: false,
  paidSubscriptions: false,
  paidStickers: false,
  liveHosting: false,
} as const;

/**
 * Signup consent is not a self-service age-correction mechanism. Preserve the
 * initial authenticated assurance record; a teen's transition is derived
 * from its stored date, never from a new user-supplied birth date.
 */
export function preserveRecordedAgeAssurance(
  appMetadata: Record<string, unknown>,
  proposed: Record<string, unknown>,
  today = new Date(),
): Record<string, unknown> | null {
  const proposedCohort = resolveAgeCohortFromAppMetadata(
    { agore_age_assurance: proposed }, today,
  );
  if (!proposedCohort) return null;

  if (!Object.prototype.hasOwnProperty.call(appMetadata, "agore_age_assurance")) {
    return proposed;
  }
  const stored = appMetadata.agore_age_assurance;
  if (!stored || typeof stored !== "object" || Array.isArray(stored)) return null;

  const storedRecord = stored as Record<string, unknown>;
  const storedCohort = resolveAgeCohortFromAppMetadata(
    { agore_age_assurance: storedRecord }, today,
  );
  if (!storedCohort || storedCohort !== proposedCohort) return null;
  if (storedCohort === "teen" && storedRecord.transition_date !== proposed.transition_date) return null;

  return storedRecord;
}
