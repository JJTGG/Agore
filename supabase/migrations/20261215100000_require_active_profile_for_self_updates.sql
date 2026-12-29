-- Disabled accounts must not retain direct PostgREST profile-write access.
-- The API proxy is an additional boundary, not a replacement for RLS.

BEGIN;

DROP POLICY IF EXISTS profiles_update_self
  ON public.profiles;

CREATE POLICY profiles_update_self
ON public.profiles
FOR UPDATE
TO authenticated
USING (
  (SELECT auth.uid()) = id
  AND account_status = 'active'
)
WITH CHECK (
  (SELECT auth.uid()) = id
  AND account_status = 'active'
);

COMMIT;
