-- ============================================================
-- 00046: Weekly prompt push, spacing reset, scheduled sender
-- ============================================================
-- Run AFTER 00045 (it uses kick_send_push(), queue_push() and push_allowed()
-- from that script).
--
-- What changes:
--   1. Followed-thread pushes (now, 1h, 4h, 24h) restart at "now" when the
--      person replies again or opens the thread.
--   2. When a weekly prompt goes live, everyone gets a list row and, with push
--      on and the "Weekly prompt" switch on, a push.
--   3. push_allowed() now honors the "Weekly prompt" and "Level ups" switches.
--   4. If pg_cron is enabled, two jobs are scheduled: one wakes the push sender
--      every 2 minutes (so pushes held overnight, spaced follow-ups and retries
--      actually leave), one checks every 5 minutes for a prompt that just went
--      live. If pg_cron is NOT enabled the script says so and skips this part:
--      enable pg_cron (Dashboard > Database > Extensions) and run it again, or
--      schedule the two calls another way.
--
-- Safe to re-run.
--
-- AFTER RUNNING: redeploy the send-push function (supabase functions deploy
-- send-push). It now sends the unread count as the app icon badge.

-- ============================================================
-- 1. Comments: same as 00045, with the spacing reset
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
  v_fresh         BOOLEAN;
  v_last_own      TIMESTAMPTZ;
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
    v_fresh := NOT FOUND;

    IF NOT v_fresh THEN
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
      -- Spacing restarts whenever the person shows they are back in the
      -- thread: they replied again, or they opened it (which marks their row
      -- read, so v_fresh is true). A live back-and-forth stays real time;
      -- only a thread they have walked away from slows down.
      IF v_fresh THEN
        v_delay := INTERVAL '0';
      ELSE
        SELECT MAX(created_at) INTO v_last_own FROM replies
        WHERE post_id = NEW.post_id AND user_id = r.user_id;

        SELECT COUNT(*) INTO v_sent_today
        FROM notification_queue
        WHERE user_id = r.user_id AND post_id = NEW.post_id AND kind = 'follow'
          AND created_at > GREATEST(now() - INTERVAL '24 hours',
                                    COALESCE(v_last_own, '-infinity'::timestamptz))
          AND status IN ('pending', 'sent');

        v_delay := CASE v_sent_today
          WHEN 0 THEN INTERVAL '0'
          WHEN 1 THEN INTERVAL '1 hour'
          WHEN 2 THEN INTERVAL '4 hours'
          ELSE        INTERVAL '24 hours'
        END;
      END IF;
      PERFORM queue_push(r.user_id, NEW.post_id, NEW.id, 'follow', v_title, v_body, v_delay);
    END IF;
  END LOOP;

  PERFORM kick_send_push();
  RETURN NEW;
END;
$$;

-- ============================================================
-- 2. Switches for the weekly prompt and level ups
-- ============================================================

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
    WHEN 'weekly_prompt'     THEN v.weekly_prompt
    WHEN 'authority'         THEN v.authority
    ELSE true
  END;
END;
$$;

REVOKE ALL ON FUNCTION push_allowed(UUID, TEXT) FROM PUBLIC, anon, authenticated;

-- ============================================================
-- 3. Weekly prompt: announce it once, when it goes live
-- ============================================================

ALTER TABLE daily_prompts ADD COLUMN IF NOT EXISTS announced_at TIMESTAMPTZ;

-- Prompts that are already live (or over) are treated as announced, so running
-- this script does not send a push about a prompt people have already seen.
UPDATE daily_prompts SET announced_at = now()
WHERE announced_at IS NULL AND active_from <= now();

CREATE OR REPLACE FUNCTION announce_weekly_prompt()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_prompt daily_prompts%ROWTYPE;
  v_title  TEXT := 'This week''s prompt is live';
  v_body   TEXT;
BEGIN
  -- Claim one live, unannounced prompt. SKIP LOCKED keeps two overlapping runs
  -- from announcing the same prompt twice.
  SELECT * INTO v_prompt FROM daily_prompts
  WHERE announced_at IS NULL AND active_from <= now() AND active_until > now()
  ORDER BY active_from DESC
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  UPDATE daily_prompts SET announced_at = now() WHERE id = v_prompt.id;
  v_body := LEFT(v_prompt.question, 200);

  -- The list row (and so the in-app banner) for everyone.
  INSERT INTO notifications (user_id, kind, title, preview, meta)
  SELECT u.id, 'weekly_prompt', v_title, v_body, 'prompt:' || v_prompt.id
  FROM users u;

  -- The push, only for people who have a phone registered and the switch on.
  PERFORM queue_push(u.id, NULL, NULL, 'weekly_prompt', v_title, v_body, INTERVAL '0')
  FROM users u
  WHERE EXISTS (SELECT 1 FROM device_tokens d WHERE d.user_id = u.id)
    AND push_allowed(u.id, 'weekly_prompt');

  PERFORM kick_send_push();
END;
$$;

REVOKE ALL ON FUNCTION announce_weekly_prompt() FROM PUBLIC, anon, authenticated;

-- ============================================================
-- 4. Scheduled jobs (needs the pg_cron extension)
-- ============================================================

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    RAISE NOTICE 'pg_cron is not enabled, so no jobs were scheduled. Held pushes and the weekly prompt push will NOT go out on time until kick_send_push() runs every 2 minutes and announce_weekly_prompt() every 5 minutes. Enable pg_cron and run this script again.';
    RETURN;
  END IF;

  -- Drop earlier copies of these two jobs so a re-run does not double them.
  PERFORM cron.unschedule(jobid) FROM cron.job
  WHERE jobname IN ('blocktalk-send-push', 'blocktalk-weekly-prompt');

  PERFORM cron.schedule('blocktalk-send-push', '*/2 * * * *', 'SELECT kick_send_push()');
  PERFORM cron.schedule('blocktalk-weekly-prompt', '*/5 * * * *', 'SELECT announce_weekly_prompt()');
END $$;
