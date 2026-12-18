-- SEC-09: preserve user reporting, but not user control of moderation state.
-- No existing report is rewritten or deleted. The unique index deliberately
-- fails if historical non-dismissed duplicates exist; reconcile those first.
REVOKE ALL ON public.reports FROM PUBLIC, anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.reports FROM authenticated;
GRANT INSERT (reporter_id, target_type, target_id, reason, details)
  ON public.reports TO authenticated;

-- Invoker-side target reads obey the existing target tables' RLS.
-- Reporters need not have active status: safety reporting is not social posting.
CREATE POLICY reports_insert_valid_target
ON public.reports AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (
  reporter_id = (SELECT auth.uid())
  AND status = 'pending'
  AND char_length(reason) BETWEEN 1 AND 100
  AND reason ~ '[^[:space:]]'
  AND (details IS NULL OR char_length(details) <= 2000)
  AND CASE target_type
    WHEN 'profile' THEN EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = reports.target_id AND p.id <> reports.reporter_id
        AND p.account_status = 'active'
    )
    WHEN 'post' THEN EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = reports.target_id AND p.author_id <> reports.reporter_id
        AND p.deleted_at IS NULL
    )
    WHEN 'comment' THEN EXISTS (
      SELECT 1 FROM public.comments c
      WHERE c.id = reports.target_id AND c.author_id <> reports.reporter_id
        AND c.deleted_at IS NULL
    )
    WHEN 'message' THEN EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.id = reports.target_id AND m.sender_id <> reports.reporter_id
        AND m.deleted_at IS NULL
    )
    WHEN 'group' THEN EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = reports.target_id AND c.type = 'group'
    )
    ELSE false
  END
);

-- Exactly mirrors the existing API duplicate-report semantics. Dismissed
-- reports remain in history and do not prevent a subsequent report.
CREATE UNIQUE INDEX reports_one_non_dismissed_per_target_idx
ON public.reports (reporter_id, target_type, target_id)
WHERE status IN ('pending', 'reviewed', 'actioned');
