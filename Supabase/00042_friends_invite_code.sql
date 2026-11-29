-- 00042_friends_invite_code.sql
-- A reusable invite code for the friends-and-family phase.
--
-- Until now every invite code worked once (00035). For the first few weeks
-- of pre-launch one code, "1234", is shared with friends and must keep
-- working for everyone who enters it. Flyer, poster and card codes stay
-- single-use.
--
-- What this does:
--   * Adds invite_codes.reusable (off for every existing code) and
--     invite_codes.use_count (how many times a reusable code has been used).
--   * redeem_invite_code() accepts a reusable code any number of times and
--     counts each use. Single-use codes behave exactly as before.
--   * Creates the code "1234" as reusable.
--
-- No app change is needed: every build that has the invite screen works with
-- this. Independent of 00041. Safe to run more than once.
--
-- TO TURN THE FRIENDS CODE OFF (before flyers go up; "1234" is the first
-- thing a stranger would guess):
--   DELETE FROM invite_codes WHERE code = '1234';
--
-- To see how many friends have used it:
--   SELECT use_count FROM invite_codes WHERE code = '1234';

ALTER TABLE invite_codes ADD COLUMN IF NOT EXISTS reusable  BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE invite_codes ADD COLUMN IF NOT EXISTS use_count INT     NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION redeem_invite_code(p_code TEXT, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_code TEXT := upper(trim(p_code));
  v_id   UUID;
BEGIN
  -- Reusable codes: count the use and let the person in. A plain UPDATE
  -- waits its turn, so two friends entering it at the same moment both pass.
  UPDATE invite_codes
  SET use_count = use_count + 1
  WHERE code = v_code AND reusable
  RETURNING id INTO v_id;

  IF v_id IS NOT NULL THEN
    RETURN true;
  END IF;

  -- Single-use codes: unchanged from 00035.
  SELECT id INTO v_id
  FROM invite_codes
  WHERE code = v_code
    AND redeemed_by IS NULL
  FOR UPDATE SKIP LOCKED;

  IF v_id IS NULL THEN
    RETURN false;
  END IF;

  UPDATE invite_codes
  SET redeemed_by = p_user_id,
      redeemed_at = now()
  WHERE id = v_id;

  RETURN true;
END;
$$;

INSERT INTO invite_codes (code, reusable) VALUES ('1234', true)
ON CONFLICT (code) DO UPDATE SET reusable = true;
