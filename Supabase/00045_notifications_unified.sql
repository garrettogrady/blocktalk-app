-- 00045_notifications_unified.sql
-- One source for the in-app notification list and the push.
--
-- Before this script the two were written by separate triggers with different
-- wording and different audiences (see 00011 and 00019/00022). After it, every
-- event writes the list row and the push together, with the same two lines:
--   line one  = notifications.title   = push title   ("@name replied to your comment")
--   line two  = notifications.preview = push body    (the words themselves)
--
-- Who is notified when a comment is added (most specific case wins, one per person):
--   1. the author of the comment that was answered   "replied to your comment"   now
--   2. the post's author                             "replied to your post"      now
--   3. the post's author comments without a target:
--      everyone following who has commented          "replied in their thread"   now
--   4. everyone else following the post              "also replied to @author" / "replied on a post you follow"
--                                                    spaced out: now, +1h, +4h, +24h
-- Upvotes on posts and comments are grouped into one row ("4 people upvoted your
-- post") with at most one push per target per hour. Downvotes are silent.
-- Moderation notices now also send a push.
--
-- Also: commenting follows the post on the server (the pin screen never did), and
-- nothing is sent to someone who has blocked the person acting.
--
-- Safe to re-run.
--
-- AFTER RUNNING: redeploy the send-push function (supabase functions deploy send-push).
-- It now passes reply_id to the phone and raises the daily cap from 8 to 20.

-- ============================================================
-- 1. Columns
-- ============================================================

-- The comment a notification is about, so a tap can scroll to it.
ALTER TABLE notifications
  ADD COLUMN IF NOT EXISTS related_reply_id UUID REFERENCES replies(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_notifications_unread_post
  ON notifications(user_id, related_post_id) WHERE unread;

ALTER TABLE notification_queue ADD COLUMN IF NOT EXISTS reply_id UUID;

ALTER TABLE notification_queue DROP CONSTRAINT IF EXISTS notification_queue_kind_check;
ALTER TABLE notification_queue ADD CONSTRAINT notification_queue_kind_check
  CHECK (kind IN ('reply', 'follow', 'vote', 'moderation', 'weekly_prompt', 'authority'));

ALTER TABLE notification_preferences
  ADD COLUMN IF NOT EXISTS votes BOOLEAN NOT NULL DEFAULT true;

-- ============================================================
-- 2. kick_send_push(): wake the send-push function right away
-- ============================================================
-- The deployed enqueue_push_on_reply() already holds the real service_role key
-- (the repo copy has a placeholder). Rather than pasting the key again, this reads
-- it from that function once and builds a small helper every trigger below calls.
-- The key stays in the database and out of the repo, as before.
DO $$
DECLARE
  v_src TEXT;
  v_key TEXT;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'kick_send_push') THEN
    RETURN;
  END IF;

  SELECT prosrc INTO v_src FROM pg_proc WHERE proname = 'enqueue_push_on_reply' LIMIT 1;
  v_key := substring(v_src from 'Bearer ([A-Za-z0-9._-]+)');

  IF v_key IS NULL THEN
    RAISE EXCEPTION 'Could not find the service_role key in the deployed enqueue_push_on_reply(). Create kick_send_push() by hand (see the template in this script) and run the script again.';
  END IF;

  -- Template, if creating by hand: same body with the key in place of %L.
  EXECUTE format($f$
    CREATE FUNCTION kick_send_push() RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
    AS $k$
    BEGIN
      PERFORM net.http_post(
        url     := 'https://sxwhldbjizzeesexsurh.supabase.co/functions/v1/send-push',
        headers := jsonb_build_object('Authorization', 'Bearer ' || %L, 'Content-Type', 'application/json'),
        body    := '{}'::jsonb
      );
    EXCEPTION WHEN OTHERS THEN
      -- A failed wake-up must never block a comment or a vote; the scheduled
      -- sweep delivers the push instead.
      NULL;
    END;
    $k$
  $f$, v_key);
END $$;

REVOKE ALL ON FUNCTION kick_send_push() FROM PUBLIC, anon, authenticated;

-- ============================================================
-- 3. Helpers
-- ============================================================

-- Does this person want a push of this kind? No preferences row means defaults (on).
CREATE OR REPLACE FUNCTION push_allowed(p_user UUID, p_category TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v notification_preferences%ROWTYPE;
BEGIN
  IF p_category = 'moderation' THEN
    RETURN true;   -- always on for account safety
  END IF;
  SELECT * INTO v FROM notification_preferences WHERE user_id = p_user;
  IF NOT FOUND THEN
    RETURN true;
  END IF;
  IF NOT v.master_enabled THEN
    RETURN false;
  END IF;
  RETURN CASE p_category
    WHEN 'replies'           THEN v.replies
    WHEN 'replied_to'        THEN v.replied_to
    WHEN 'manually_followed' THEN v.manually_followed
    WHEN 'votes'             THEN v.votes
    ELSE true
  END;
END;
$$;

CREATE OR REPLACE FUNCTION queue_push(
  p_user UUID, p_post UUID, p_reply UUID, p_kind TEXT,
  p_title TEXT, p_body TEXT, p_delay INTERVAL
)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public
AS $$
  INSERT INTO notification_queue (user_id, post_id, reply_id, kind, title, body, send_after)
  VALUES (p_user, p_post, p_reply, p_kind, p_title, COALESCE(NULLIF(p_body, ''), ' '),
          apply_push_quiet_hours(now() + p_delay));
$$;

-- A reply aimed at one person: always a list row, plus an immediate push when
-- they still follow the post (bell off mutes pushes from that thread).
CREATE OR REPLACE FUNCTION notify_direct(
  p_user UUID, p_actor UUID, p_post UUID, p_reply UUID,
  p_title TEXT, p_preview TEXT, p_category TEXT
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM user_blocks WHERE blocker_id = p_user AND blocked_id = p_actor) THEN
    RETURN;
  END IF;

  INSERT INTO notifications (user_id, kind, title, preview, related_post_id, related_reply_id)
  VALUES (p_user, 'reply', p_title, p_preview, p_post, p_reply);

  IF EXISTS (SELECT 1 FROM enrollments WHERE user_id = p_user AND post_id = p_post)
     AND push_allowed(p_user, p_category) THEN
    PERFORM queue_push(p_user, p_post, p_reply, 'reply', p_title, p_preview, INTERVAL '0');
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION push_allowed(UUID, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION queue_push(UUID, UUID, UUID, TEXT, TEXT, TEXT, INTERVAL) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION notify_direct(UUID, UUID, UUID, UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;

-- ============================================================
-- 4. Comments: list row + push from one trigger
-- ============================================================

CREATE OR REPLACE FUNCTION notify_on_reply()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_post_author   UUID;
  v_author_name   TEXT;
  v_parent_author UUID;
  v_who           TEXT;
  v_preview       TEXT := LEFT(COALESCE(NEW.text, ''), 200);
  v_done          UUID[] := ARRAY[NEW.user_id];
  v_commented     BOOLEAN;
  v_category      TEXT;
  v_title         TEXT;
  v_body          TEXT;
  v_row           notifications%ROWTYPE;
  v_n             INT;
  v_sent_today    INT;
  v_delay         INTERVAL;
  r               RECORD;
BEGIN
  SELECT user_id INTO v_post_author FROM posts WHERE id = NEW.post_id;
  IF v_post_author IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT '@' || COALESCE(username, 'someone') INTO v_who FROM users WHERE id = NEW.user_id;
  v_who := COALESCE(v_who, '@someone');
  SELECT COALESCE(username, 'someone') INTO v_author_name FROM users WHERE id = v_post_author;

  -- Commenting follows the post, from every screen.
  INSERT INTO enrollments (user_id, post_id) VALUES (NEW.user_id, NEW.post_id)
  ON CONFLICT DO NOTHING;

  -- 1. The author of the comment that was answered.
  IF NEW.parent_reply_id IS NOT NULL THEN
    SELECT user_id INTO v_parent_author FROM replies WHERE id = NEW.parent_reply_id;
    IF v_parent_author IS NOT NULL AND NOT (v_parent_author = ANY(v_done)) THEN
      PERFORM notify_direct(v_parent_author, NEW.user_id, NEW.post_id, NEW.id,
                            v_who || ' replied to your comment', v_preview, 'replies');
      v_done := v_done || v_parent_author;
    END IF;
  END IF;

  -- 2. The post's author.
  IF NOT (v_post_author = ANY(v_done)) THEN
    PERFORM notify_direct(v_post_author, NEW.user_id, NEW.post_id, NEW.id,
                          v_who || ' replied to your post', v_preview, 'replies');
    v_done := v_done || v_post_author;
  END IF;

  -- 3. The author answering in their own thread without tapping reply on a
  --    comment: that is an answer to the commenters, so they hear right away.
  IF NEW.user_id = v_post_author AND NEW.parent_reply_id IS NULL THEN
    FOR r IN
      SELECT e.user_id
      FROM enrollments e
      WHERE e.post_id = NEW.post_id
        AND NOT (e.user_id = ANY(v_done))
        AND EXISTS (SELECT 1 FROM replies c
                    WHERE c.post_id = NEW.post_id AND c.user_id = e.user_id AND c.id <> NEW.id)
    LOOP
      PERFORM notify_direct(r.user_id, NEW.user_id, NEW.post_id, NEW.id,
                            v_who || ' replied in their thread', v_preview, 'replied_to');
      v_done := v_done || r.user_id;
    END LOOP;
  END IF;

  -- 4. Everyone else following the post. One list row per thread while unread
  --    (it counts up instead of stacking), and pushes are spaced out.
  FOR r IN
    SELECT e.user_id
    FROM enrollments e
    WHERE e.post_id = NEW.post_id
      AND NOT (e.user_id = ANY(v_done))
  LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM user_blocks
                          WHERE blocker_id = r.user_id AND blocked_id = NEW.user_id);

    v_commented := EXISTS (SELECT 1 FROM replies c
                           WHERE c.post_id = NEW.post_id AND c.user_id = r.user_id);
    v_category := CASE WHEN v_commented THEN 'replied_to' ELSE 'manually_followed' END;

    SELECT * INTO v_row FROM notifications
    WHERE user_id = r.user_id AND kind = 'reply' AND unread
      AND related_post_id = NEW.post_id AND meta LIKE 'follow:%'
    ORDER BY created_at DESC LIMIT 1;

    IF FOUND THEN
      v_n     := COALESCE(NULLIF(split_part(v_row.meta, ':', 2), '')::INT, 1) + 1;
      v_title := v_n || ' new replies on @' || v_author_name || '''s post';
      v_body  := LEFT(v_who || ': ' || v_preview, 200);
      UPDATE notifications
         SET title = v_title, preview = v_body, meta = 'follow:' || v_n,
             related_reply_id = NEW.id, created_at = now()
       WHERE id = v_row.id;
    ELSE
      v_title := CASE
        WHEN NEW.user_id = v_post_author THEN v_who || ' replied in their thread'
        WHEN v_commented                 THEN v_who || ' also replied to @' || v_author_name
        ELSE                                  v_who || ' replied on a post you follow'
      END;
      v_body := v_preview;
      INSERT INTO notifications (user_id, kind, title, preview, meta, related_post_id, related_reply_id)
      VALUES (r.user_id, 'reply', v_title, v_body, 'follow:1', NEW.post_id, NEW.id);
    END IF;

    IF push_allowed(r.user_id, v_category) THEN
      SELECT COUNT(*) INTO v_sent_today
      FROM notification_queue
      WHERE user_id = r.user_id AND post_id = NEW.post_id AND kind = 'follow'
        AND created_at > now() - INTERVAL '24 hours'
        AND status IN ('pending', 'sent');

      v_delay := CASE v_sent_today
        WHEN 0 THEN INTERVAL '0'
        WHEN 1 THEN INTERVAL '1 hour'
        WHEN 2 THEN INTERVAL '4 hours'
        ELSE        INTERVAL '24 hours'
      END;
      PERFORM queue_push(r.user_id, NEW.post_id, NEW.id, 'follow', v_title, v_body, v_delay);
    END IF;
  END LOOP;

  PERFORM kick_send_push();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_on_reply ON replies;
CREATE TRIGGER trg_notify_on_reply
  AFTER INSERT ON replies
  FOR EACH ROW EXECUTE FUNCTION notify_on_reply();

-- The old push-only trigger is replaced by the one above. Its function stays in
-- place (unused) because it is where the service_role key is read from.
DROP TRIGGER IF EXISTS trg_enqueue_push_on_reply ON replies;

-- ============================================================
-- 5. Upvotes: posts and comments, grouped. Downvotes are silent.
-- ============================================================

CREATE OR REPLACE FUNCTION notify_on_vote()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_owner  UUID;
  v_post   UUID;
  v_text   TEXT;
  v_what   TEXT;
  v_row    notifications%ROWTYPE;
  v_total  INT;
  v_n      INT;
  v_title  TEXT;
BEGIN
  IF NEW.direction <> 1 THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.direction = 1 THEN
    RETURN NEW;
  END IF;

  IF NEW.reply_id IS NOT NULL THEN
    SELECT user_id, post_id, text INTO v_owner, v_post, v_text FROM replies WHERE id = NEW.reply_id;
    v_what := 'comment';
    SELECT COUNT(*) INTO v_total FROM votes
    WHERE reply_id = NEW.reply_id AND direction = 1 AND user_id <> v_owner;
  ELSE
    SELECT user_id, text INTO v_owner, v_text FROM posts WHERE id = NEW.post_id;
    v_post := NEW.post_id;
    v_what := 'post';
    SELECT COUNT(*) INTO v_total FROM votes
    WHERE post_id = NEW.post_id AND direction = 1 AND user_id <> v_owner;
  END IF;

  IF v_owner IS NULL OR v_owner = NEW.user_id THEN
    RETURN NEW;
  END IF;
  IF EXISTS (SELECT 1 FROM user_blocks WHERE blocker_id = v_owner AND blocked_id = NEW.user_id) THEN
    RETURN NEW;
  END IF;

  -- One unread row per post or comment; it counts up. The count can never pass
  -- the real number of upvotes, so tapping the arrow on and off cannot inflate it.
  SELECT * INTO v_row FROM notifications
  WHERE user_id = v_owner AND kind = 'vote' AND unread
    AND related_post_id = v_post
    AND related_reply_id IS NOT DISTINCT FROM NEW.reply_id
    AND meta LIKE 'up:%'
  ORDER BY created_at DESC LIMIT 1;

  IF FOUND THEN
    v_n := LEAST(COALESCE(NULLIF(split_part(v_row.meta, ':', 2), '')::INT, 1) + 1,
                 GREATEST(v_total, 1));
    v_title := CASE WHEN v_n > 1 THEN v_n || ' people upvoted your ' || v_what
                    ELSE 'Someone upvoted your ' || v_what END;
    UPDATE notifications
       SET title = v_title, meta = 'up:' || v_n, created_at = now()
     WHERE id = v_row.id;
  ELSE
    v_title := 'Someone upvoted your ' || v_what;
    INSERT INTO notifications (user_id, kind, title, preview, meta, related_post_id, related_reply_id)
    VALUES (v_owner, 'vote', v_title, LEFT(COALESCE(v_text, ''), 200), 'up:1', v_post, NEW.reply_id);
  END IF;

  -- At most one push per post or comment per hour.
  IF push_allowed(v_owner, 'votes')
     AND NOT EXISTS (
       SELECT 1 FROM notification_queue
       WHERE user_id = v_owner AND kind = 'vote' AND post_id = v_post
         AND reply_id IS NOT DISTINCT FROM NEW.reply_id
         AND created_at > now() - INTERVAL '1 hour'
     ) THEN
    PERFORM queue_push(v_owner, v_post, NEW.reply_id, 'vote', v_title,
                       LEFT(COALESCE(v_text, ''), 200), INTERVAL '0');
    PERFORM kick_send_push();
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notify_on_vote ON votes;
CREATE TRIGGER trg_notify_on_vote
  AFTER INSERT OR UPDATE OF direction ON votes
  FOR EACH ROW EXECUTE FUNCTION notify_on_vote();

-- ============================================================
-- 6. Moderation: same list row as before, now with a push
-- ============================================================

CREATE OR REPLACE FUNCTION notify_on_moderation()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_title   TEXT;
  v_preview TEXT := LEFT(COALESCE(NEW.text, ''), 200);
BEGIN
  IF NEW.status = 'removed' THEN
    v_title := 'Your post was removed';
  ELSIF NEW.status = 'under_review' THEN
    v_title := 'Your post is under review';
  ELSE
    RETURN NEW;
  END IF;

  INSERT INTO notifications (user_id, kind, title, preview, related_post_id)
  VALUES (NEW.user_id, 'moderation', v_title, v_preview, NEW.id);

  PERFORM queue_push(NEW.user_id, NEW.id, NULL, 'moderation', v_title, v_preview, INTERVAL '0');
  PERFORM kick_send_push();

  RETURN NEW;
END;
$$;
-- trg_notify_on_moderation (00011) already points at this function.
