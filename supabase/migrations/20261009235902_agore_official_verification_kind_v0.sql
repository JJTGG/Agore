-- Agoré V0: explicitly scope the existing official verification
-- grant type to Agoré-operated accounts.
--
-- The application currently accepts both legacy "official" and
-- "agore_official" values during this transition. This migration
-- moves existing grants and makes the database use the explicit
-- value going forward. Paid verification remains supported but dormant.

ALTER TABLE public.profile_verifications
  DROP CONSTRAINT IF EXISTS profile_verifications_expiration_check;

ALTER TABLE public.profile_verifications
  DROP CONSTRAINT IF EXISTS profile_verifications_verification_kind_check;

UPDATE public.profile_verifications
SET verification_kind = 'agore_official'
WHERE verification_kind = 'official';

ALTER TABLE public.profile_verifications
  ADD CONSTRAINT profile_verifications_verification_kind_check
  CHECK (
    verification_kind = ANY (
      ARRAY['agore_official'::text, 'paid'::text]
    )
  );

ALTER TABLE public.profile_verifications
  ADD CONSTRAINT profile_verifications_expiration_check
  CHECK (
    (
      verification_kind = 'agore_official'
      AND expires_at IS NULL
    )
    OR
    (
      verification_kind = 'paid'
      AND expires_at IS NOT NULL
    )
  );

COMMENT ON CONSTRAINT profile_verifications_verification_kind_check
  ON public.profile_verifications IS
  'Agoré V0 verification kinds: Agoré-operated official accounts or paid verification.';

COMMENT ON CONSTRAINT profile_verifications_expiration_check
  ON public.profile_verifications IS
  'Agoré-operated official grants do not expire; paid verification must have an expiry.';