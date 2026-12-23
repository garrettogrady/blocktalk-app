-- 00049_report_replies.sql
-- Let people report a reply.
--
-- Run in the Supabase SQL Editor after 00048. Safe to run more than once.
--
-- Before this, a report could only point at a post (reports.post_id was
-- NOT NULL and referenced posts). The app's "report" on a reply sent the
-- reply's id as post_id, so every one failed with a foreign key error and the
-- person saw "Couldn't send your report."
--
-- After this, a report points at a post OR a reply, never both, in the same
-- shape as the votes table. The app (from the build that ships with this
-- script) sends reply reports with reply_id.
--
-- What does NOT change: the 3-reports auto-hide still applies to posts only.
-- A reported reply is recorded for you to review; nothing hides it
-- automatically. To see reported replies, newest first:
--
--   SELECT r.created_at, r.reason, r.free_text, rep.text AS reply_text,
--          u.username AS reply_author, rep.post_id
--   FROM reports r
--   JOIN replies rep ON rep.id = r.reply_id
--   JOIN users u ON u.id = rep.user_id
--   ORDER BY r.created_at DESC;

ALTER TABLE reports
  ADD COLUMN IF NOT EXISTS reply_id UUID REFERENCES replies(id) ON DELETE CASCADE;

ALTER TABLE reports ALTER COLUMN post_id DROP NOT NULL;

-- Exactly one target.
ALTER TABLE reports DROP CONSTRAINT IF EXISTS reports_one_target;
ALTER TABLE reports ADD CONSTRAINT reports_one_target CHECK (
  (post_id IS NOT NULL AND reply_id IS NULL) OR
  (post_id IS NULL AND reply_id IS NOT NULL)
);

-- One report per person per reply (posts already have UNIQUE(reporter_id, post_id)).
ALTER TABLE reports DROP CONSTRAINT IF EXISTS reports_reporter_reply_unique;
ALTER TABLE reports ADD CONSTRAINT reports_reporter_reply_unique UNIQUE (reporter_id, reply_id);

CREATE INDEX IF NOT EXISTS idx_reports_reply ON reports (reply_id) WHERE reply_id IS NOT NULL;

-- The post auto-hide trigger: skip reply reports outright. (It was already
-- harmless for them, since "post_id = NULL" matches nothing; this makes the
-- intent plain and saves two no-op updates.)
CREATE OR REPLACE FUNCTION check_report_threshold()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INT;
BEGIN
  IF NEW.post_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT COUNT(*) INTO v_count FROM reports WHERE post_id = NEW.post_id;

  UPDATE posts
     SET report_count = v_count,
         status = CASE WHEN v_count >= 3 THEN 'under_review' ELSE status END
   WHERE id = NEW.post_id
     AND status = 'live';

  -- Already-hidden, deleted or removed posts still get the count for the queue.
  UPDATE posts SET report_count = v_count WHERE id = NEW.post_id AND status <> 'live';
  RETURN NEW;
END;
$$;
