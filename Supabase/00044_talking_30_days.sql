-- 00044_talking_30_days.sql
-- "N talking" on the map: count people over the last 30 days, and count them
-- all.
--
-- Until now (00005) the number was the people who posted, replied or voted in
-- a neighborhood in the last 24 hours. With a small group of early users that
-- is zero almost everywhere. Two changes, same definition otherwise:
--
--   1. The window is 30 days.
--   2. The functions run as SECURITY DEFINER. Before, they ran with the
--      viewer's own permissions, so any activity the viewer is not allowed to
--      read row by row (other people's votes, for one) was left out. They only
--      ever return a count, never who the people are.
--
-- The count is still real people: distinct users who posted, replied or voted
-- there. Nothing is padded.
--
-- Run in the Supabase SQL Editor after 00043. Safe to run more than once.
-- Works with every app build: the function names and results are unchanged.

CREATE OR REPLACE FUNCTION active_neighborhoods()
RETURNS TABLE(name TEXT, borough TEXT, talking_count BIGINT)
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    n.name,
    n.borough,
    COUNT(DISTINCT u.user_id) AS talking_count
  FROM neighborhoods n
  JOIN (
    SELECT user_id, neighborhood_id
    FROM posts
    WHERE created_at > now() - interval '30 days'
      AND status = 'live'

    UNION

    SELECT r.user_id, p.neighborhood_id
    FROM replies r
    JOIN posts p ON p.id = r.post_id
    WHERE r.created_at > now() - interval '30 days'

    UNION

    SELECT v.user_id, p.neighborhood_id
    FROM votes v
    JOIN posts p ON p.id = v.post_id
    WHERE v.created_at > now() - interval '30 days'
      AND v.post_id IS NOT NULL

    UNION

    SELECT v.user_id, p.neighborhood_id
    FROM votes v
    JOIN replies r ON r.id = v.reply_id
    JOIN posts p ON p.id = r.post_id
    WHERE v.created_at > now() - interval '30 days'
      AND v.reply_id IS NOT NULL
  ) u ON u.neighborhood_id = n.id
  GROUP BY n.id, n.name, n.borough
  ORDER BY talking_count DESC;
$$;

CREATE OR REPLACE FUNCTION neighborhood_talking(nid UUID)
RETURNS BIGINT
LANGUAGE sql STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COUNT(DISTINCT u.user_id)
  FROM (
    SELECT user_id
    FROM posts
    WHERE neighborhood_id = nid
      AND created_at > now() - interval '30 days'
      AND status = 'live'

    UNION

    SELECT r.user_id
    FROM replies r
    JOIN posts p ON p.id = r.post_id
    WHERE p.neighborhood_id = nid
      AND r.created_at > now() - interval '30 days'

    UNION

    SELECT v.user_id
    FROM votes v
    JOIN posts p ON p.id = v.post_id
    WHERE p.neighborhood_id = nid
      AND v.created_at > now() - interval '30 days'
      AND v.post_id IS NOT NULL

    UNION

    SELECT v.user_id
    FROM votes v
    JOIN replies r ON r.id = v.reply_id
    JOIN posts p ON p.id = r.post_id
    WHERE p.neighborhood_id = nid
      AND v.created_at > now() - interval '30 days'
      AND v.reply_id IS NOT NULL
  ) u;
$$;

REVOKE ALL ON FUNCTION active_neighborhoods() FROM PUBLIC;
REVOKE ALL ON FUNCTION neighborhood_talking(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION active_neighborhoods() TO authenticated;
GRANT EXECUTE ON FUNCTION neighborhood_talking(UUID) TO authenticated;
