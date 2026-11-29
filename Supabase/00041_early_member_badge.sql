-- 00041_early_member_badge.sql
-- Day One badge, new rule, plus the pre-launch switch. Replaces the rule from
-- 00032 (first 50 accounts to post per home neighborhood).
--
-- New rule (agreed Nov 2026):
--   * One badge. Every account created while pre-launch is open gets it.
--     Pre-launch access always needs an invite code, so no per-source
--     tracking is needed.
--   * No cap and no per-neighborhood slots. The number shown with the badge
--     is the member number every account already has (users.user_number).
--   * Seed accounts never get it. The founders do (the 00032 opt-out existed
--     only to save scarce slots, and there are no slots any more).
--   * It is permanent, and it cannot be earned once pre-launch is closed.
--   * The badge changes nothing else: no aura, no limits, no reach.
--   * The same switch decides whether sign-up needs an invite code: the app
--     calls is_prelaunch_open() and skips the code screen once it is off.
--     After launch the in-app invite screen shares the app with no code.
--
-- The app reads users.early_member along with the author of every post and
-- reply. RUN THIS BEFORE shipping an app build that includes the badge
-- change: that build asks for the early_member column and its feeds fail
-- without it. Older builds keep working after this runs (they read
-- day_one_slots, which is left in place and simply stops growing).
--
-- Run in the Supabase SQL Editor after 00040. Safe to run more than once.
--
-- AT LAUNCH, to stop awarding the badge and stop asking for invite codes, run:
--   UPDATE launch_state SET prelaunch_open = false;

-- One-row switch. No policies, so clients can neither read nor write it.
CREATE TABLE IF NOT EXISTS launch_state (
  id             BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
  prelaunch_open BOOLEAN NOT NULL DEFAULT true
);
ALTER TABLE launch_state ENABLE ROW LEVEL SECURITY;
INSERT INTO launch_state (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

-- The app's read of the switch. Open to signed-out visitors too: the sign-in
-- screen reads it to decide whether to show the "you'll need a code" note.
-- It gives away one true/false value and nothing else.
CREATE OR REPLACE FUNCTION is_prelaunch_open()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE((SELECT prelaunch_open FROM launch_state LIMIT 1), false);
$$;
REVOKE ALL ON FUNCTION is_prelaunch_open() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION is_prelaunch_open() TO anon, authenticated;

ALTER TABLE users ADD COLUMN IF NOT EXISTS early_member BOOLEAN NOT NULL DEFAULT false;

-- RLS lets users INSERT and UPDATE their own row. This trigger decides
-- early_member on insert and makes it unwritable afterwards, except by a
-- statement that sets blocktalk.early_write (the backfill below, or a manual
-- fix from this editor).
CREATE OR REPLACE FUNCTION guard_users_early_member()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.early_member := NOT COALESCE(NEW.is_seed, false)
      AND COALESCE((SELECT prelaunch_open FROM launch_state LIMIT 1), false);
  ELSIF NEW.early_member IS DISTINCT FROM OLD.early_member
        AND COALESCE(current_setting('blocktalk.early_write', true), '') <> 'on' THEN
    NEW.early_member := OLD.early_member;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_users_early_member ON users;
CREATE TRIGGER trg_guard_users_early_member
  BEFORE INSERT OR UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION guard_users_early_member();

-- Stop handing out Day One slots. The table and its rows stay, so older app
-- builds still show the badge to the people who already had one.
DROP TRIGGER IF EXISTS trg_claim_day_one_slot ON posts;

-- Backfill: everyone who already has an account joined before launch. Only
-- while pre-launch is still open, so re-running this after launch does not
-- hand the badge to later accounts.
DO $$
DECLARE v_count INT;
BEGIN
  IF (SELECT prelaunch_open FROM launch_state LIMIT 1) THEN
    PERFORM set_config('blocktalk.early_write', 'on', true);
    UPDATE users SET early_member = true WHERE NOT is_seed AND NOT early_member;
  END IF;
  SELECT count(*) INTO v_count FROM users WHERE early_member;
  RAISE NOTICE 'Early member badge ready. % accounts have it', v_count;
END $$;
