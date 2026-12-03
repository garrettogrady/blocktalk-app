// Tells iOS that links to blocktalk.nyc/p/<post id> may open in the BlockTalk
// app instead of Safari (universal links). Takes effect once the app build
// also lists applinks:blocktalk.nyc under Associated Domains.
// App ID = Apple team ID + bundle ID (project.yml).

export const dynamic = "force-static";

export function GET() {
  return Response.json({
    applinks: {
      details: [
        {
          appIDs: ["H2ZR82JW28.com.blocktalk.nyc"],
          components: [{ "/": "/p/*", comment: "A shared post" }],
        },
      ],
    },
  });
}
