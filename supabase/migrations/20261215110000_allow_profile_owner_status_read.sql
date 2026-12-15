-- Keep account-status checks reliable without exposing inactive profiles to others.
-- A user may read their own profile row even when the account is restricted.

BEGIN;

DROP POLICY IF EXISTS profiles_select_active
  ON public.profiles;

CREATE POLICY profiles_select_active
ON public.profiles
FOR SELECT
TO authenticated
USING (
  (SELECT auth.uid()) = id
  OR account_status = 'active'
);

COMMIT;
