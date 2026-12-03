import { supabaseAdmin } from "@/lib/supabase-admin";

/** What a shared post link (blocktalk.nyc/p/<id>) is allowed to show the
 *  public: the words, where they were said, and the counts. Never the
 *  author's alias or number, never replies, never the photo itself. */
export interface SharedPost {
  text: string;
  neighborhood: string | null;
  upvotes: number;
  downvotes: number;
  replyCount: number;
  hasPhoto: boolean;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The post behind a share link, or null when it should not be shown:
 *  bad id, deleted, removed, or under review. */
export async function getSharedPost(id: string): Promise<SharedPost | null> {
  if (!UUID.test(id)) return null;
  try {
    const { data, error } = await supabaseAdmin
      .from("posts")
      .select(
        "text, upvote_count, downvote_count, reply_count, status, image_url, neighborhood:neighborhoods!posts_neighborhood_id_fkey(name)"
      )
      .eq("id", id)
      .maybeSingle();
    if (error || !data || data.status !== "live") return null;
    const row: any = data;
    const hood = Array.isArray(row.neighborhood) ? row.neighborhood[0] : row.neighborhood;
    return {
      text: row.text ?? "",
      neighborhood: hood?.name ?? null,
      upvotes: row.upvote_count ?? 0,
      downvotes: row.downvote_count ?? 0,
      replyCount: row.reply_count ?? 0,
      hasPhoto: Boolean(row.image_url),
    };
  } catch {
    return null;
  }
}

/** The pre-launch switch from Supabase/00041. If it can't be read (the
 *  script hasn't run, or the database is unreachable) this says "open", so
 *  the page never sends people to an App Store listing they can't get past. */
export async function isPrelaunchOpen(): Promise<boolean> {
  try {
    const { data, error } = await supabaseAdmin
      .from("launch_state")
      .select("prelaunch_open")
      .limit(1)
      .maybeSingle();
    if (error || !data) return true;
    return (data as any).prelaunch_open !== false;
  } catch {
    return true;
  }
}
