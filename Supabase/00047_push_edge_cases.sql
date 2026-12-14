-- ============================================================
-- 00047: Push edge cases
-- ============================================================
-- Run after 00046. Safe to re-run. No app build needed for these two.
--
--   1. One phone, one account. A push token now belongs only to the account
--      that registered it last. Before, if sign-out could not remove the old
--      row, the previous account's pushes kept arriving on that phone (and were
--      readable by whoever signed in next).
--   2. Authors always follow their own post. The app enrolled the author from
--      the phone after posting; if that call failed, replies to their post
--      showed in the list but never pushed. The database now does it.
--
-- AFTER RUNNING: redeploy send-push. Moderation notices no longer count against
-- (or get dropped by) the 20-a-day cap.

-- 1. A token belongs to whoever registered it last.
CREATE OR REPLACE FUNCTION device_token_single_owner()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  DELETE FROM device_tokens WHERE token = NEW.token AND user_id <> NEW.user_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_device_token_single_owner ON device_tokens;
CREATE TRIGGER trg_device_token_single_owner
  AFTER INSERT OR UPDATE ON device_tokens
  FOR EACH ROW EXECUTE FUNCTION device_token_single_owner();

-- Clean up tokens already shared by more than one account: keep the row that
-- was registered most recently.
DELETE FROM device_tokens d
USING device_tokens newer
WHERE d.token = newer.token
  AND d.user_id <> newer.user_id
  AND d.created_at < newer.created_at;

-- 2. Posting follows your own post.
CREATE OR REPLACE FUNCTION enroll_author_on_post()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  INSERT INTO enrollments (user_id, post_id) VALUES (NEW.user_id, NEW.id)
  ON CONFLICT DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enroll_author_on_post ON posts;
CREATE TRIGGER trg_enroll_author_on_post
  AFTER INSERT ON posts
  FOR EACH ROW EXECUTE FUNCTION enroll_author_on_post();
