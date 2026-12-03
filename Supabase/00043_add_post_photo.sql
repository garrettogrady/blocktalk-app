-- 00043_add_post_photo.sql
-- Lets someone add a photo to their own post after posting it.
--
-- Until now editing changed text only (00024): "not the photo, not the pin".
-- The real case behind this change: someone posts, then realises they meant
-- to attach a photo. Deleting and reposting to fix that is clumsy.
--
-- The rule, enforced here (the app only mirrors it):
--   * Your own post, and it is live.
--   * It has no photo yet. A photo can be added once, never swapped.
--   * Nobody else has voted on it and nobody has replied. Once people have
--     reacted to a post, what they reacted to can't gain a picture.
--   * The photo must be one this person uploaded to the post-images bucket,
--     so the link can't point anywhere else.
--
-- Photos go through the same on-device check as photos on new posts before
-- they are uploaded. This script adds no new checking of its own.
--
-- Run in the Supabase SQL Editor after 00042. Safe to run more than once.
-- Needed only by app builds that include "Add a photo" on the edit screen;
-- older builds are unaffected.

CREATE OR REPLACE FUNCTION add_post_photo(p_post_id UUID, p_image_url TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post posts%ROWTYPE;
  v_url  TEXT := btrim(p_image_url);
BEGIN
  SELECT * INTO v_post FROM posts WHERE id = p_post_id;
  IF NOT FOUND OR v_post.user_id IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_owner',
      'message', 'You can only add a photo to your own posts.');
  END IF;
  IF v_post.status <> 'live' THEN
    RETURN jsonb_build_object('success', false, 'error', 'not_live',
      'message', 'This post can''t be changed.');
  END IF;
  IF v_post.image_url IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'has_photo',
      'message', 'This post already has a photo.');
  END IF;
  -- Uploads live at .../post-images/<the uploader's user id>/<file>.jpg
  IF lower(v_url) NOT LIKE
     '%/storage/v1/object/public/post-images/' || auth.uid()::text || '/%' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_photo',
      'message', 'That photo couldn''t be attached.');
  END IF;
  IF EXISTS (SELECT 1 FROM votes   WHERE post_id = p_post_id AND user_id <> auth.uid())
     OR EXISTS (SELECT 1 FROM replies WHERE post_id = p_post_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'engaged',
      'message', 'People have already voted or replied. To add a photo now, delete the post and post it again.');
  END IF;

  UPDATE posts SET image_url = v_url WHERE id = p_post_id;
  RETURN jsonb_build_object('success', true, 'image_url', v_url);
END;
$$;

REVOKE ALL ON FUNCTION add_post_photo(UUID, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION add_post_photo(UUID, TEXT) TO authenticated;
