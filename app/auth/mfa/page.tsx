"use client";

import Link from "next/link";
import { FormEvent, useEffect, useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import {
  KeyRound,
  Loader2,
  ShieldCheck,
} from "lucide-react";

import { createClient } from "@/lib/supabase/browser";
import {
  getSafeAuthReturnPath,
  requiresMfaChallenge,
} from "@/lib/identity/account-policy";

type TotpFactor = {
  id: string;
  friendly_name?: string;
  status: string;
};

const supabase = createClient();

export default function MfaVerificationPage() {
  const router = useRouter();
  const searchParams = useSearchParams();

  const [factors, setFactors] = useState<TotpFactor[]>([]);
  const [factorId, setFactorId] = useState("");
  const [challengeId, setChallengeId] = useState("");
  const [code, setCode] = useState("");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    let active = true;

    async function initialize() {
      try {
        const {
          data: { user },
          error: userError,
        } = await supabase.auth.getUser();

        if (userError) {
          throw userError;
        }

        if (!user) {
          router.replace("/auth?mode=signin");
          return;
        }

        const {
          data: assurance,
          error: assuranceError,
        } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();

        if (assuranceError) {
          throw assuranceError;
        }

        if (
          !requiresMfaChallenge(
            assurance.currentLevel,
            assurance.nextLevel,
          )
        ) {
          router.replace(getSafeAuthReturnPath(searchParams.get("next")));
          router.refresh();
          return;
        }

        const { data, error: factorsError } =
          await supabase.auth.mfa.listFactors();

        if (factorsError) {
          throw factorsError;
        }

        const verified = (data?.totp ?? []).filter(
          (factor) => factor.status === "verified",
        ) as TotpFactor[];

        if (verified.length === 0) {
          throw new Error(
            "This account requires a second factor, but no verified authenticator is available. Contact Agoré Support.",
          );
        }

        if (!active) {
          return;
        }

        setFactors(verified);
        setFactorId(verified[0].id);

        const { data: challenge, error: challengeError } =
          await supabase.auth.mfa.challenge({
            factorId: verified[0].id,
          });

        if (challengeError || !challenge) {
          throw challengeError ?? new Error(
            "Unable to prepare authenticator verification.",
          );
        }

        if (active) {
          setChallengeId(challenge.id);
        }
      } catch (caughtError) {
        if (active) {
          setError(
            caughtError instanceof Error
              ? caughtError.message
              : "Unable to prepare second-factor verification.",
          );
        }
      } finally {
        if (active) {
          setLoading(false);
        }
      }
    }

    void initialize();

    return () => {
      active = false;
    };
  }, [router]);

  async function createNewChallenge(nextFactorId: string) {
    setError("");
    setChallengeId("");
    setCode("");

    try {
      const { data, error: challengeError } =
        await supabase.auth.mfa.challenge({
          factorId: nextFactorId,
        });

      if (challengeError || !data) {
        throw challengeError ?? new Error(
          "Unable to prepare a new authenticator challenge.",
        );
      }

      setChallengeId(data.id);
    } catch (caughtError) {
      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "Unable to prepare authenticator verification.",
      );
    }
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();

    if (!factorId || !challengeId || busy) {
      return;
    }

    const normalizedCode = code.replace(/\s/g, "");

    if (!/^\d{6}$/.test(normalizedCode)) {
      setError("Enter the six-digit code from your authenticator app.");
      return;
    }

    setError("");
    setBusy(true);

    try {
      const { error: verifyError } =
        await supabase.auth.mfa.verify({
          factorId,
          challengeId,
          code: normalizedCode,
        });

      if (verifyError) {
        throw verifyError;
      }

      const {
        data: assurance,
        error: assuranceError,
      } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();

      if (assuranceError) {
        throw assuranceError;
      }

      if (assurance.currentLevel !== "aal2") {
        throw new Error(
          "The second factor was accepted, but the session did not reach the required security level. Try again.",
        );
      }

      router.replace(getSafeAuthReturnPath(searchParams.get("next")));
      router.refresh();
    } catch (caughtError) {
      setError(
        caughtError instanceof Error
          ? caughtError.message
          : "The authenticator code could not be verified.",
      );
      setCode("");
    } finally {
      setBusy(false);
    }
  }

  const callbackError = searchParams.get("error");

  return (
    <main className="flex min-h-screen items-center bg-[var(--background)] px-4 py-8 text-[var(--foreground)] sm:px-6">
      <div className="mx-auto w-full max-w-md">
        <Link
          href="/auth"
          className="inline-flex items-center gap-2 text-sm font-medium text-[var(--muted)] hover:text-[var(--foreground)]"
        >
          Return to sign in
        </Link>

        <section className="mt-8 rounded-3xl border border-[var(--border)] bg-[var(--surface)] p-5 sm:p-8">
          <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-[var(--accent-soft)] text-[var(--accent)]">
            <ShieldCheck size={22} />
          </div>

          <p className="mt-6 text-xs font-bold uppercase tracking-[0.18em] text-[var(--accent)]">
            Account security
          </p>

          <h1 className="mt-2 text-3xl font-semibold tracking-tight">
            Verify it’s you
          </h1>

          <p className="mt-3 text-sm leading-6 text-[var(--muted)]">
            Enter a current code from your authenticator app to finish signing in to Agoré.
          </p>

          {loading ? (
            <div role="status" className="mt-7 flex items-center gap-3 text-sm text-[var(--muted)]">
              <Loader2 size={18} className="animate-spin" />
              Preparing secure verification…
            </div>
          ) : (
            <form onSubmit={handleSubmit} className="mt-7 space-y-5">
              {factors.length > 1 ? (
                <label className="block">
                  <span className="mb-2 block text-sm font-medium">
                    Authenticator
                  </span>
                  <select
                    value={factorId}
                    onChange={(event) => {
                      const nextId = event.target.value;
                      setFactorId(nextId);
                      void createNewChallenge(nextId);
                    }}
                    className="w-full rounded-xl border border-[var(--border)] bg-[var(--background)] px-4 py-3 outline-none focus:border-[var(--accent)]"
                  >
                    {factors.map((factor) => (
                      <option key={factor.id} value={factor.id}>
                        {factor.friendly_name || "Authenticator app"}
                      </option>
                    ))}
                  </select>
                </label>
              ) : null}

              <label className="block">
                <span className="mb-2 block text-sm font-medium">
                  Six-digit code
                </span>
                <input
                  required
                  type="text"
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  pattern="[0-9]{6}"
                  maxLength={6}
                  value={code}
                  onChange={(event) =>
                    setCode(event.target.value.replace(/\D/g, "").slice(0, 6))
                  }
                  placeholder="000000"
                  className="w-full rounded-xl border border-[var(--border)] bg-[var(--background)] px-4 py-3 text-center text-xl tracking-[0.35em] outline-none focus:border-[var(--accent)]"
                />
              </label>

              {error ? (
                <p role="alert" className="rounded-xl border border-[var(--danger)]/30 bg-[var(--danger-soft)] px-4 py-3 text-sm leading-6">
                  {error}
                </p>
              ) : null}

              {callbackError === "assurance" ? (
                <p className="text-xs leading-5 text-[var(--muted)]">
                  We could not confirm the session’s security level. Complete the verification below to continue.
                </p>
              ) : null}

              <button
                type="submit"
                disabled={busy || !challengeId || code.length !== 6}
                className="flex w-full items-center justify-center gap-2 rounded-xl bg-[var(--accent)] px-4 py-3 font-semibold text-white transition hover:bg-[var(--accent-strong)] disabled:cursor-not-allowed disabled:opacity-60"
              >
                {busy ? (
                  <>
                    <Loader2 size={18} className="animate-spin" />
                    Verifying…
                  </>
                ) : (
                  <>
                    <KeyRound size={18} />
                    Verify and continue
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={() => void createNewChallenge(factorId)}
                disabled={busy || !factorId}
                className="w-full text-sm font-semibold text-[var(--accent)] hover:underline disabled:opacity-50"
              >
                Generate a fresh challenge
              </button>
            </form>
          )}
        </section>
      </div>
    </main>
  );
}
