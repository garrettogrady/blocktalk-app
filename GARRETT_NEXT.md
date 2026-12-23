# Garrett: what's needed next

Written 2026-12-21. This is the short current list; it replaces nothing in `GARRETT_HANDOFF.md`.

## 1. Run two scripts, in order

Both are safe to run more than once.

### `Supabase/00048_short_invite_codes.sql`

- Codes made in the app become 4 characters, like `F8X9`, the same format the admin page makes. No "BT-" prefix. Old `BT-XXXXXX` codes keep working until used.
- Typing a code ignores lower case, spaces and hyphens.
- Fixes a lockout: the code is redeemed on the code screen but the profile is created three screens later. If someone closed the app in between, their own code was refused as already used. Now a person can re-enter the code they already redeemed.

Please test after running: one new code made in the app (Settings, Invite Friends), one old `BT-` code typed in lower case without the hyphen, and re-entering a code you already used on the same account.

### `Supabase/00049_report_replies.sql`

- Reporting a reply failed every time: the app sent the reply's id as `post_id`, and `reports.post_id` had to be a post.
- After this, a report points at a post or a reply (new `reply_id` column, exactly one of the two set), the same shape as the `votes` table.
- The app in this branch sends reply reports with `reply_id`. Until the script is run, reporting a reply keeps failing the way it does today, so nothing gets worse in between.
- The 3-reports auto-hide still applies to posts only. A reported reply is recorded for review and nothing hides it automatically. The script's header has a query that lists reported replies.

Please test after running: report a reply from a build of this branch, and check the row lands in `reports` with `reply_id` set.

## 2. Website

`website/join.html` and its mirror `admin/public/join.html` are fixed in this branch: the Download button pointed at a dead App Store link and now points at `https://apps.apple.com/us/app/blocktalk-nyc/id6756016069`. It needs whatever deploy the website normally gets.

## 3. Things that changed in the app that you may notice

- Vote arrows now remember how you voted. The app reads the person's own rows from `votes` once per sign-in (the existing "Users can view own votes" policy allows it). No database change.
- Weekly prompt answer counts use a real count query. No database change.
- Search switches between the neighborhood and All NYC in place.
- The push prompt no longer appears just for opening the app.
- "Drop a thought" on the map is now "Post on the map", a two-step flow.
- The invite message people share includes the App Store link.
- Debug builds have more simulator demo shortcuts: `-feedDemo` with `-feedDemoYou`, `-feedDemoCompose`, `-feedDemoNotifications`, `-feedDemoHowItWorks`, `-feedDemoDrop`, `-feedDemoAllRead`. None of it ships.

The roadmap (built, to build, backlog): https://claude.ai/artifact/BxtfCpQitgQBiTDS2vBT6K
