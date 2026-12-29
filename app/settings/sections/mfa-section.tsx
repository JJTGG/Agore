"use client";

import { useEffect, useState } from "react";
import {
  CheckCircle2,
  KeyRound,
  Loader2,
  ShieldCheck,
  Trash2,
} from "lucide-react";

import { createClient } from "@/lib/supabase/browser";

type TotpFactor = {
  id: string;
  friendly_name?: string;
  status: "verified" | "unverified" | string;
  created_at?: string;
};

type EnrollmentState = {
  factorId: string;
  qrCode: string;
  secret: string;
  challengeId: string;
};

type RemovalState = {
  factorId: string;
  challengeId: string;
};

const supabase = createClient();

export default function MfaSection() {
  const [factors, setFactors] = useState<TotpFactor[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [enrollment, setEnrollment] =
    useState<EnrollmentState | null>(null);
  const [removal, setRemoval] =
    useState<RemovalState | null>(null);
  const [enrollmentCode, setEnrollmentCode] = useState("");
  const [removalCode, setRemovalCode] = useState("");
  const [error, setError] = useState("");
  const [success, setSuccess] = useState("");

  async function loadFactors() {
    const { data, error: listError } =
      await supabase.auth.mfa.listFactors();

    if (listError) {
      throw listError;
    }

    setFactors((data?.totp ?? []) as TotpFactor[]);
  }

  useEffect(() => {
    let active = true;

    async function load() {
      try {
        const { data, error: listError } =
          await supabase.auth.mfa.listFactors();

        if (listError) {
          throw listError;
        }

        if (active) {
          setFactors((data?.totp ?? []) as TotpFactor[]);
        }
      } catch (caughtError) {
        if (active) {
          setError(
            caughtError instanceof Error
              ? caughtError.message
              : "Unable to load authenticator settings.",
          );
        }
      } finally {
        if (active) {
          setLoading(false);
        }
      }
    }

    void load();

    return () => {
      active = false;
    };
  }, []);

  async function startEnrollment() {
    if (busy) {
      return;
    }

    setError("");
    setSuccess("");
    setBusy(true);

    let factorId: string | null = null;

    try {
      const { data, error: enrollError } =
        await supabase.auth.mfa.enroll({
          factorType: "totp",
          friendlyName: "Agoré authenticator",
        });

      if (enrollError) {
        throw enrollError;
      }

      factorId = data.id;

      const { data: challengeData, error: challengeError } =
        await supabase.auth.mfa.challenge({
          factorId,
        });

      if (challengeError || !challengeData) {
        throw challengeError ?? new Error(
          "Unable to start authenticator verification.",
        );
      }

      setEnrollment({
        factorId,
        qrCode: data.totp.qr_code,
        secret: data.totp.secret,
        challengeId: challengeData.id,
      });
      setEnrollmentCode("");
    } catch (caughtError) {
      if (factorId) {
        await supabase.auth.mfa.unenroll({
          factorId,
        }).catch(() => undefined);
      }

      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "Unable to begin authenticator setup.",
      );
    } finally {
      setBusy(false);
    }
  }

  async function verifyEnrollment() {
    if (!enrollment || busy) {
      return;
    }

    const code = enrollmentCode.replace(/\s/g, "");

    if (!/^\d{6}$/.test(code)) {
      setError("Enter the six-digit code from your authenticator app.");
      return;
    }

    setError("");
    setSuccess("");
    setBusy(true);

    try {
      const { error: verifyError } =
        await supabase.auth.mfa.verify({
          factorId: enrollment.factorId,
          challengeId: enrollment.challengeId,
          code,
        });

      if (verifyError) {
        throw verifyError;
      }

      setEnrollment(null);
      setEnrollmentCode("");
      await loadFactors();
      setSuccess(
        "Two-factor authentication is enabled. New sign-ins will require an authenticator code when the session requires AAL2.",
      );
    } catch (caughtError) {
      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "The authenticator code could not be verified.",
      );
    } finally {
      setBusy(false);
    }
  }

  async function beginRemoval(factorId: string) {
    if (busy) {
      return;
    }

    setError("");
    setSuccess("");
    setBusy(true);

    try {
      const { data, error: challengeError } =
        await supabase.auth.mfa.challenge({
          factorId,
        });

      if (challengeError || !data) {
        throw challengeError ?? new Error(
          "Unable to start authenticator removal.",
        );
      }

      setRemoval({
        factorId,
        challengeId: data.id,
      });
      setRemovalCode("");
    } catch (caughtError) {
      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "Unable to prepare authenticator removal.",
      );
    } finally {
      setBusy(false);
    }
  }

  async function confirmRemoval() {
    if (!removal || busy) {
      return;
    }

    const code = removalCode.replace(/\s/g, "");

    if (!/^\d{6}$/.test(code)) {
      setError("Enter the six-digit code from your authenticator app.");
      return;
    }

    setError("");
    setSuccess("");
    setBusy(true);

    try {
      const { error: verifyError } =
        await supabase.auth.mfa.verify({
          factorId: removal.factorId,
          challengeId: removal.challengeId,
          code,
        });

      if (verifyError) {
        throw verifyError;
      }

      const { error: unenrollError } =
        await supabase.auth.mfa.unenroll({
          factorId: removal.factorId,
        });

      if (unenrollError) {
        throw unenrollError;
      }

      setRemoval(null);
      setRemovalCode("");
      await loadFactors();
      setSuccess("The authenticator factor was removed.");
    } catch (caughtError) {
      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "The authenticator factor could not be removed.",
      );
    } finally {
      setBusy(false);
    }
  }

  async function cancelUnverifiedFactor(factorId: string) {
    if (busy) {
      return;
    }

    setError("");
    setSuccess("");
    setBusy(true);

    try {
      const { error: unenrollError } =
        await supabase.auth.mfa.unenroll({
          factorId,
        });

      if (unenrollError) {
        throw unenrollError;
      }

      await loadFactors();
      setSuccess("The unfinished authenticator setup was cancelled.");
    } catch (caughtError) {
      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "Unable to cancel authenticator setup.",
      );
    } finally {
      setBusy(false);
    }
  }

  const verifiedFactors = factors.filter(
    (factor) => factor.status === "verified",
  );
  const unverifiedFactors = factors.filter(
    (factor) => factor.status !== "verified",
  );

  return (
    <section
      aria-labelledby="settings-mfa-title"
      className="rounded-3xl border border-[var(--border)] bg-[var(--surface)] p-5 sm:p-7"
    >
      <div className="flex items-start gap-3">
        <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-2xl bg-[var(--accent-soft)] text-[var(--accent)]">
          <ShieldCheck size={19} />
        </span>

        <div>
          <p className="text-[10px] font-bold uppercase tracking-[0.18em] text-[var(--accent)]">
            Multi-factor authentication
          </p>
          <h2
            id="settings-mfa-title"
            className="mt-1.5 text-lg font-semibold tracking-tight"
          >
            Add a second layer of protection
          </h2>
          <p className="mt-1 text-sm leading-6 text-[var(--muted)]">
            Use an authenticator app to require a time-based code in addition to your password when signing in.
          </p>
        </div>
      </div>

      <div className="mt-6 rounded-2xl border border-[var(--border)] bg-[var(--background)] p-4 sm:p-5">
        {loading ? (
          <div className="flex items-center gap-2 text-sm text-[var(--muted)]">
            <Loader2 size={16} className="animate-spin" />
            Checking authenticator status…
          </div>
        ) : (
          <>
            <div className="flex items-center justify-between gap-3">
              <div>
                <p className="text-sm font-semibold">
                  Authenticator apps
                </p>
                <p className="mt-1 text-xs text-[var(--muted)]">
                  {verifiedFactors.length} verified factor{verifiedFactors.length === 1 ? "" : "s"}
                </p>
              </div>
              <span className="rounded-full border border-[var(--border)] px-3 py-1 text-xs font-medium">
                {verifiedFactors.length > 0 ? "Enabled" : "Not enabled"}
              </span>
            </div>

            {verifiedFactors.length > 0 ? (
              <ul className="mt-4 space-y-3">
                {verifiedFactors.map((factor) => (
                  <li
                    key={factor.id}
                    className="flex items-center justify-between gap-3 rounded-xl border border-[var(--border)] bg-[var(--surface)] p-3"
                  >
                    <div className="flex min-w-0 items-center gap-3">
                      <KeyRound size={17} className="shrink-0 text-[var(--accent)]" />
                      <div className="min-w-0">
                        <p className="truncate text-sm font-medium">
                          {factor.friendly_name || "Authenticator app"}
                        </p>
                        <p className="mt-1 text-xs text-[var(--muted)]">
                          Verified TOTP factor
                        </p>
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => void beginRemoval(factor.id)}
                      disabled={busy}
                      className="inline-flex shrink-0 items-center gap-1.5 rounded-lg border border-[var(--danger)]/30 px-3 py-2 text-xs font-semibold text-[var(--danger)] hover:bg-[var(--danger-soft)] disabled:opacity-50"
                    >
                      <Trash2 size={14} />
                      Remove
                    </button>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="mt-4 text-sm leading-6 text-[var(--muted)]">
                No verified authenticator app is connected to this account.
              </p>
            )}

            {unverifiedFactors.map((factor) => (
              <div
                key={factor.id}
                className="mt-3 flex items-center justify-between gap-3 rounded-xl border border-[var(--border)] p-3"
              >
                <p className="text-xs text-[var(--muted)]">
                  Unfinished authenticator setup
                </p>
                <button
                  type="button"
                  onClick={() => void cancelUnverifiedFactor(factor.id)}
                  disabled={busy}
                  className="text-xs font-semibold text-[var(--danger)] hover:underline disabled:opacity-50"
                >
                  Cancel setup
                </button>
              </div>
            ))}

            {!enrollment ? (
              <button
                type="button"
                onClick={() => void startEnrollment()}
                disabled={busy}
                className="mt-5 flex w-full items-center justify-center gap-2 rounded-xl bg-[var(--accent)] px-4 py-3 text-sm font-semibold text-white transition hover:bg-[var(--accent-strong)] disabled:cursor-not-allowed disabled:opacity-50"
              >
                {busy ? (
                  <>
                    <Loader2 size={16} className="animate-spin" />
                    Please wait…
                  </>
                ) : (
                  <>
                    <KeyRound size={16} />
                    Add authenticator app
                  </>
                )}
              </button>
            ) : null}
          </>
        )}
      </div>

      {enrollment ? (
        <div className="mt-4 rounded-2xl border border-[var(--border)] bg-[var(--background)] p-4 sm:p-5">
          <h3 className="text-sm font-semibold">
            Connect your authenticator
          </h3>
          <p className="mt-2 text-sm leading-6 text-[var(--muted)]">
            Scan this QR code with your authenticator app. If scanning is unavailable, enter the setup key manually.
          </p>
          <div className="mt-4 flex justify-center rounded-xl bg-white p-4">
            <img
              src={enrollment.qrCode}
              alt="Authenticator setup QR code"
              className="h-48 w-48 object-contain"
            />
          </div>
          <p className="mt-4 text-xs font-medium text-[var(--muted)]">
            Manual setup key
          </p>
          <code className="mt-2 block break-all rounded-xl border border-[var(--border)] bg-[var(--surface)] p-3 text-sm">
            {enrollment.secret}
          </code>
          <label className="mt-5 block">
            <span className="mb-2 block text-sm font-medium">
              Six-digit verification code
            </span>
            <input
              type="text"
              inputMode="numeric"
              autoComplete="one-time-code"
              pattern="[0-9]{6}"
              maxLength={6}
              value={enrollmentCode}
              onChange={(event) =>
                setEnrollmentCode(event.target.value.replace(/\D/g, "").slice(0, 6))
              }
              className="w-full rounded-xl border border-[var(--border)] bg-[var(--surface)] px-4 py-3 text-center text-lg tracking-[0.3em] outline-none focus:border-[var(--accent)]"
              placeholder="000000"
            />
          </label>
          <div className="mt-4 flex flex-col gap-2 sm:flex-row">
            <button
              type="button"
              onClick={() => void verifyEnrollment()}
              disabled={busy || enrollmentCode.length !== 6}
              className="flex flex-1 items-center justify-center gap-2 rounded-xl bg-[var(--accent)] px-4 py-3 text-sm font-semibold text-white disabled:opacity-50"
            >
              {busy ? <Loader2 size={16} className="animate-spin" /> : <CheckCircle2 size={16} />}
              Verify and enable
            </button>
            <button
              type="button"
              onClick={() => void cancelUnverifiedFactor(enrollment.factorId)}
              disabled={busy}
              className="rounded-xl border border-[var(--border)] px-4 py-3 text-sm font-semibold disabled:opacity-50"
            >
              Cancel
            </button>
          </div>
        </div>
      ) : null}

      {removal ? (
        <div className="mt-4 rounded-2xl border border-[var(--danger)]/30 bg-[var(--background)] p-4 sm:p-5">
          <h3 className="text-sm font-semibold">
            Confirm authenticator removal
          </h3>
          <p className="mt-2 text-sm leading-6 text-[var(--muted)]">
            Enter a fresh code from this authenticator to confirm the removal.
          </p>
          {verifiedFactors.length === 1 &&
          verifiedFactors[0]?.id === removal.factorId ? (
            <p className="mt-3 rounded-xl border border-[var(--danger)]/30 bg-[var(--danger-soft)] px-3 py-2 text-sm leading-6 text-[var(--danger)]">
              This is your last verified authenticator. Removing it does not sign you out, but any admin or support operations protected by Agoré's MFA policy will be unavailable until you enroll a new verified authenticator and complete MFA again.
            </p>
          ) : null}
          <input
            type="text"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]{6}"
            maxLength={6}
            value={removalCode}
            onChange={(event) =>
              setRemovalCode(event.target.value.replace(/\D/g, "").slice(0, 6))
            }
            className="mt-4 w-full rounded-xl border border-[var(--border)] bg-[var(--surface)] px-4 py-3 text-center text-lg tracking-[0.3em] outline-none focus:border-[var(--accent)]"
            placeholder="000000"
          />
          <div className="mt-4 flex flex-col gap-2 sm:flex-row">
            <button
              type="button"
              onClick={() => void confirmRemoval()}
              disabled={busy || removalCode.length !== 6}
              className="flex flex-1 items-center justify-center gap-2 rounded-xl border border-[var(--danger)]/30 px-4 py-3 text-sm font-semibold text-[var(--danger)] disabled:opacity-50"
            >
              {busy ? <Loader2 size={16} className="animate-spin" /> : <Trash2 size={16} />}
              Confirm removal
            </button>
            <button
              type="button"
              onClick={() => {
                setRemoval(null);
                setRemovalCode("");
              }}
              disabled={busy}
              className="rounded-xl border border-[var(--border)] px-4 py-3 text-sm font-semibold disabled:opacity-50"
            >
              Keep factor
            </button>
          </div>
        </div>
      ) : null}

      {success ? (
        <div
          role="status"
          className="mt-4 flex items-start gap-3 rounded-xl border border-[var(--success)]/30 bg-[var(--success-soft)] p-4 text-sm leading-6"
        >
          <CheckCircle2 size={18} className="mt-0.5 shrink-0 text-[var(--success)]" />
          <p>{success}</p>
        </div>
      ) : null}

      {error ? (
        <p
          role="alert"
          className="mt-4 rounded-xl border border-[var(--danger)]/30 bg-[var(--danger-soft)] px-4 py-3 text-sm leading-6"
        >
          {error}
        </p>
      ) : null}

      <p className="mt-5 text-xs leading-5 text-[var(--muted)]">
        Agoré uses Supabase Auth for TOTP verification. Recovery codes are not currently available; consider enrolling a second authenticator factor as a backup. Removing a verified factor requires a fresh authenticator code. Privileged admin and support APIs independently require a verified TOTP factor and AAL2, so those operations fail closed if the last verified factor is removed.
      </p>
    </section>
  );
}
