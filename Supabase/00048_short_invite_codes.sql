-- 00048_short_invite_codes.sql
-- Simpler invite codes, and two fixes to entering them.
--
-- Run in the Supabase SQL Editor after 00047. Safe to run more than once.
--
--   1. Codes people make in the app are now 4 characters (like "F8X9"), the
--      same format the admin page already makes. No "BT-" prefix, no hyphen,
--      and no characters that look alike (no O, 0, I, 1 or L).
--      Old "BT-XXXXXX" codes keep working until they are used.
--   2. Entering a code is forgiving: lower case, spaces and hyphens are
--      ignored, so "bt x7k2m4" matches "BT-X7K2M4".
--   3. A person can re-enter the code they already used. Before this, closing
--      the app between the code screen and the end of sign-up locked them out:
--      the code was already marked used (by them), so it was refused.

-- ============================================================
-- 1. Four-character codes from the app
-- ============================================================

CREATE OR REPLACE FUNCTION generate_invite_code()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_count   INT;
  v_chars   TEXT := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code    TEXT;
  v_tries   INT := 0;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  SELECT COUNT(*) INTO v_count
  FROM invite_codes
  WHERE created_by = v_user_id AND redeemed_by IS NULL;

  IF v_count >= 5 THEN
    RAISE EXCEPTION 'invite_limit: You can have up to 5 unused invites at a time. Share or wait for someone to use one.' USING ERRCODE = 'P0001';
  END IF;

  LOOP
    v_code := '';
    FOR i IN 1..4 LOOP
      v_code := v_code || substr(v_chars, floor(random() * length(v_chars) + 1)::int, 1);
    END LOOP;
    BEGIN
      INSERT INTO invite_codes (code, created_by) VALUES (v_code, v_user_id);
      RETURN v_code;
    EXCEPTION WHEN unique_violation THEN
      v_tries := v_tries + 1;
      IF v_tries > 20 THEN
        RAISE EXCEPTION 'Could not generate a unique code. Try again.' USING ERRCODE = 'P0001';
      END IF;
    END;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION generate_invite_code() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION generate_invite_code() TO authenticated;

-- ============================================================
-- 2 and 3. Forgiving entry, and your own code works twice
-- ============================================================

CREATE OR REPLACE FUNCTION redeem_invite_code(p_code TEXT, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  -- Letters and digits only, upper case: "bt x7k2-m4" becomes "BTX7K2M4".
  v_code TEXT := regexp_replace(upper(coalesce(p_code, '')), '[^A-Z0-9]', '', 'g');
  v_id   UUID;
BEGIN
  IF v_code = '' THEN
    RETURN false;
  END IF;

  -- Reusable codes: count the use and let the person in. A plain UPDATE
  -- waits its turn, so two friends entering it at the same moment both pass.
  UPDATE invite_codes
  SET use_count = use_count + 1
  WHERE replace(code, '-', '') = v_code AND reusable
  RETURNING id INTO v_id;

  IF v_id IS NOT NULL THEN
    RETURN true;
  END IF;

  -- The code this same person already used: let them back in. They closed
  -- the app before finishing sign-up and are entering it again.
  IF EXISTS (
    SELECT 1 FROM invite_codes
    WHERE replace(code, '-', '') = v_code AND redeemed_by = p_user_id
  ) THEN
    RETURN true;
  END IF;

  -- Single-use codes.
  SELECT id INTO v_id
  FROM invite_codes
  WHERE replace(code, '-', '') = v_code
    AND redeemed_by IS NULL
    AND NOT reusable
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
