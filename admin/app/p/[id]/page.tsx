import type { Metadata } from "next";
import { getSharedPost, isPrelaunchOpen } from "@/lib/shared-post";

// The public page behind a shared post link. People without the app read the
// post here (author hidden, replies kept in the app). People with the app
// never see it: the link opens the post in BlockTalk.

export const dynamic = "force-dynamic";

const SITE = "https://blocktalk.nyc";
// Absolute, so the preview card finds it from any deployment.
const OG_IMAGE = `${SITE}/og-post.png`;
const APP_STORE_ID = "6756016069";
const APP_STORE_URL = `https://apps.apple.com/us/app/blocktalk-nyc/id${APP_STORE_ID}`;

interface Props {
  params: { id: string };
}

function firstLine(text: string, max = 90): string {
  const flat = text.replace(/\s+/g, " ").trim();
  return flat.length > max ? flat.slice(0, max - 1).trimEnd() + "…" : flat;
}

function plural(n: number, one: string, many: string): string {
  return `${n.toLocaleString("en-US")} ${n === 1 ? one : many}`;
}

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const post = await getSharedPost(params.id);
  const url = `${SITE}/p/${params.id}`;
  const title = post ? `“${firstLine(post.text)}”` : "This post is gone";
  const description = post
    ? `Overheard in ${post.neighborhood ?? "New York City"}. Anonymous NYC commentary on BlockTalk.`
    : "Anonymous NYC commentary on BlockTalk.";
  return {
    metadataBase: new URL(SITE),
    title,
    description,
    // Shared posts are for the people they were sent to, not for search results.
    robots: { index: false, follow: false },
    openGraph: {
      title,
      description,
      url,
      siteName: "BlockTalk",
      type: "article",
      images: [{ url: OG_IMAGE, width: 1200, height: 630, alt: "block.talk, anonymous NYC commentary" }],
    },
    twitter: { card: "summary_large_image", title, description, images: [OG_IMAGE] },
    // Safari's own "open in the app" strip at the top of the page.
    itunes: { appId: APP_STORE_ID, appArgument: url },
  };
}

const css = `
html,body{margin:0;background:#0F100E!important;color:#ECEAE1!important;min-height:100%}
.sp{--ink:#0F100E;--cream:#ECEAE1;--on:#0A0A0C;--dim:#9B998E;--line:rgba(236,234,225,.18);--field:#17181B;--lime:#C9F24E;--pink:#F27C9B;
  font:16px/1.45 -apple-system,BlinkMacSystemFont,"Helvetica Neue",Helvetica,Arial,sans-serif;-webkit-font-smoothing:antialiased;
  min-height:100dvh;display:flex;flex-direction:column;gap:18px;max-width:560px;margin:0 auto;
  padding:calc(env(safe-area-inset-top,0px) + 22px) 20px calc(env(safe-area-inset-bottom,0px) + 28px)}
.sp *{box-sizing:border-box}
.sp .mono{font-family:ui-monospace,"SF Mono",Menlo,Consolas,monospace}
.sp .wordmark{font-weight:800;font-size:22px;letter-spacing:-.02em;color:var(--cream);text-decoration:none;align-self:flex-start}
.sp .wordmark i{font-style:normal;color:var(--lime)}
.sp .where{font-size:11px;font-weight:700;letter-spacing:.14em;text-transform:uppercase;color:var(--lime);margin-top:10px}
.sp .card{background:var(--field);border:1px solid var(--line);border-radius:16px;padding:18px;display:flex;flex-direction:column;gap:14px}
.sp .who{font-size:13px;font-weight:600;color:var(--dim)}
.sp .text{font-size:19px;line-height:1.42;white-space:pre-wrap;overflow-wrap:anywhere;margin:0}
.sp .counts{display:flex;align-items:center;gap:8px;font-size:12px;font-weight:700}
.sp .pill{display:inline-flex;align-items:center;gap:6px;height:30px;padding:0 12px;border-radius:999px;border:1px solid var(--line)}
.sp .pill.up{color:var(--lime);border-color:rgba(201,242,78,.45);background:rgba(201,242,78,.10)}
.sp .pill.dn{color:var(--pink)}
.sp .more{border:1px dashed var(--line);border-radius:14px;padding:14px;font-size:14px;color:var(--dim);text-align:center}
.sp .gone h1{font-size:28px;line-height:1.1;letter-spacing:-.02em;margin:0 0 8px}
.sp .gone p{margin:0;color:var(--dim)}
.sp .cta{margin-top:auto;padding-top:14px;display:flex;flex-direction:column;gap:10px}
.sp .cta .k{font-size:11px;font-weight:700;letter-spacing:.14em;color:var(--lime)}
.sp .cta p{margin:0;font-size:14px;color:var(--dim)}
.sp .btn{display:flex;align-items:center;justify-content:center;min-height:54px;border-radius:14px;background:var(--lime);color:var(--on);font-weight:800;font-size:16px;text-decoration:none;text-align:center;padding:0 16px}
.sp .btn:focus-visible,.sp .wordmark:focus-visible{outline:2px solid var(--cream);outline-offset:3px}
`;

export default async function SharedPostPage({ params }: Props) {
  const [post, prelaunch] = await Promise.all([getSharedPost(params.id), isPrelaunchOpen()]);
  const place = post?.neighborhood ?? "New York City";
  const inPlace = post?.neighborhood ? `the ${place}`.replace(/^the The /, "The ") : place;

  return (
    <main className="sp">
      <style dangerouslySetInnerHTML={{ __html: css }} />
      <a className="wordmark" href="/" aria-label="BlockTalk home">
        block<i>.</i>talk
      </a>

      {post ? (
        <>
          <div className="where mono">Overheard in {place}</div>
          <article className="card">
            <div className="who">Someone in {inPlace}</div>
            <p className="text">{post.text}</p>
            <div className="counts mono">
              <span className="pill up" aria-label={plural(post.upvotes, "upvote", "upvotes")}>
                ▲ {post.upvotes.toLocaleString("en-US")}
              </span>
              <span className="pill dn" aria-label={plural(post.downvotes, "downvote", "downvotes")}>
                ▽ {post.downvotes.toLocaleString("en-US")}
              </span>
            </div>
          </article>
          {(post.replyCount > 0 || post.hasPhoto) && (
            <div className="more">
              {[
                post.hasPhoto ? "There's a photo on this post." : null,
                post.replyCount > 0 ? `${plural(post.replyCount, "reply", "replies")}.` : null,
              ]
                .filter(Boolean)
                .join(" ")}{" "}
              {post.hasPhoto && post.replyCount === 0 ? "See it in the app." : "See the rest in the app."}
            </div>
          )}
        </>
      ) : (
        <div className="gone">
          <h1>This post is gone.</h1>
          <p>It was deleted or taken down. There's plenty more being said.</p>
        </div>
      )}

      {prelaunch ? (
        <div className="cta">
          <div className="k mono">PRE-LAUNCH</div>
          <p>BlockTalk is in pre-launch. You need a code to get in.</p>
          <a className="btn" href="/">
            Take the survey to get a code
          </a>
        </div>
      ) : (
        <div className="cta">
          <p>Anonymous NYC commentary, written by people who were standing there.</p>
          <a className="btn" href={APP_STORE_URL}>
            Get BlockTalk
          </a>
        </div>
      )}
    </main>
  );
}
