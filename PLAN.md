# Book Club — Build Plan

Started as a copy of Game Club (`../Game Club`), re-themed as a cozy mid-2000s book club for our
friends. Since 2026-12-01 it hosts **many clubs**: anyone can start their own (see "Many clubs").

## Many clubs (2026-12-01)
- **Welcome page** (`/`, `index.html`): "Start a Book Club" (club name, address, your name, secret
  password typed twice) and "Your clubs" for clubs this browser is signed in to. A browser that was
  signed in the old way gets sent straight to its club.
- **A club lives right at `/<address>`** (e.g. `/book-club`; `club.html`, via `vercel.json` rewrites;
  `scripts/dev_server.py` does the same locally). Until 2026-12-01 it was `/c/<address>`; those links
  (invite links too) forward to the new address. Addresses: 3–40 lowercase letters, numbers and
  dashes, picked at creation (made from the name), can't be changed from the site. A few are kept
  for the site's own pages (credits, login, help, pricing, ...: `private.slug_reserved`).
- **Remembering passwords:** sign-in, joining, starting a club and new-password links are real
  `<form>`s with a username box + password box (`autocomplete` username / current-password /
  new-password), and after a success the page also asks the browser to save it
  (`navigator.credentials.store`, Chrome/Edge). Safari, iPhones and Firefox offer to save from
  the form itself. Each device also stays signed in until you sign out.
- **Private:** only members can read a club's rows (RLS: `private.is_member(club_id)`). Visitors
  see just the club's name + look and a "Members only in here" page.
- **Sign-in:** every browser that starts, joins or signs in gets a Supabase Auth **anonymous** user.
  Typing your name + **password** links it to your member (`private.logins`). Real passwords
  (since 2026-12-01; `js/pw.js` + `private.password_problem`): at least 10 characters with a capital,
  a lowercase letter and a number; not an easy-to-guess one (Password1, Summer2024!, B00kclub...);
  can't include your name. The box ticks each rule off as you type, shows a strength bar
  (Too weak / Good / Strong / Very strong) and "They match". Matched exactly (capitals count),
  bcrypt cost 10. Passwords made before that (our friends' two-word ones, `code_v = 1`) still work
  the old way: capitals and punctuation ignored. 5 wrong guesses = 10-minute lockout. Email sign-in
  is next (needs our own domain + an email-sending account): it upgrades the same auth user.
- **Masthead:** the big crocheted "Book Club" is always on top; the club's own name sits under it,
  smaller (hidden when the club is just called "Book Club").
- **Joining:** the admin shares an invite link (`?join=<code>`, Admin → Members; "Make a new link"
  retires the old one). Up to 50 members per club. Names are unique inside a club.
- **Forgot your password:** the admin makes a one-time "new-password link" (`?reset=<code>`, 7 days).
  Picking a new password signs that person out everywhere else.
- **Admin → Members:** make/stop admin (at least one admin stays), take someone out (signed out,
  their pick comes off the shelf, history stays; the invite link lets them back in as the same
  member). **Page limit:** a number or blank for any length (new clubs start with no limit).
  **Delete this club:** type the address to confirm; deletes everything.
- Limits: 5 clubs per browser, 40 new clubs per hour site-wide; Supabase allows 30 anonymous
  sign-ins per hour per IP address (raise it in the dashboard before a big in-store event).
- "Who's here" is a private Realtime channel `club:<id>` (policies on `realtime.messages`).
- **Our club** is club #1 at `/book-club` (birthday 2026-11-15, for the Love Notes archive).
  Friends keep their passwords; browsers signed in before the change move over without typing.

## Members of our club
Hannah, Junior, Katie, Sarah, Anthony, Giselle, Michael, Kat, Kalon, Matt (admin).
Their secret words were copied from Game Club when Book Club was set up (2026-11-15). The old
`scripts/set_codes.py` is gone: a forgotten code now gets a new-code link from Admin → Members.

## Stack
- **Database / backend:** Supabase (free tier), project `book-club`, ref `jpykodpgyrwybapgnbrv`,
  region us-east-1, created 2026-11-15 via CLI. Keys + DB password live only in `.env.local`.
  Free projects pause after ~1 week of no activity; restore with one click.
- **Hosting:** Vercel, live at https://book-club-liart-six.vercel.app (Open Graph tags in `index.html` and `club.html` use this address; update them if the domain changes), imported from GitHub (github.com/matthewmajoba/book-club, public, no secrets).
  `.vercelignore` keeps secrets, scripts and supabase/ off the live site.
- **Book data:** Open Library (no account or key). Search + page counts via the `books` Edge
  Function (`number_of_pages_median` across editions). Covers from `covers.openlibrary.org`.
  Page counts are looked up on the server, never trusted from the browser.

## Rules
- One pick each on the shelf: a book, novella or short story under the club's page limit (`rounds.max_pages`;
  ours is **150**, new clubs start with none, so nothing waits for a page check there).
  - ≤ 150: fine. 151–180 (up to 20% over): "ok but just this once cause I love you!" Over 180: blocked.
  - **Short stories from inside a bigger book** (e.g. "Best New Horror" from 20th Century Ghosts): search the
    book, pick it, open "Just reading one story from this book?" (opens by itself when the book is too long) and type
    the story's title. It goes on the shelf as the story with the book's cover, labeled "from <book>"
    (`books.from_title`), after the admin types its page count (Open Library has no per-story lengths or
    tables of contents to read them from). "Can't find it?" also has an optional "the book it's in" box.
  - Open Library has no page count (or the book isn't there): goes to "page check" until the
    admin types the page count.
- 3 🔖 bookmarks per person to vote with; 2 in one book = a big vote.
- Returning your pick early = +1 late fee (`members.late_fees`), a "tsk tsk tsk" librarian, and a
  slip with a LATE stamp in the **Book Drop**.
- Admin crowns the most-bookmarked book; it goes to **📚 Books We've Read** and the shelf clears.

## Look (granny-square afghan, picked 2026-11-16 from 10 mockups in `mockups/grandma/`)
- Early-2000s website bones (one centered page on tiled wallpaper, framed boxes, a marquee,
  80x15 footer badges) dressed like grandma's crocheted afghan: campy, loud, never fake wood.
  Grandstander (chunky) headings and buttons, Nunito text, Courier Prime for typed bits.
- Wallpaper is a **real photo** of grandma's things, tiled (Wikimedia Commons, all CC BY / CC BY-SA /
  CC0 / public domain; `credits.html` names every photographer, linked from the footer).
  `scripts/make_wallpapers.py` copies them from the mockups into `img/wall/` with thumbnails.
- Every box is crocheted round and round (a border-image SVG drawn in `js/look.js`, 150px sliced at
  30); the chat + Daily Reading use a second set of yarn colors.
- Buttons are little granny squares (dark edge, two rounds, a dotted center), each a different color.
- **The admin picks the look** (Admin → The look): club name, tagline, yarn colors (7), photo
  wallpaper (15) and crochet border (5: three rounds, shell stitch, granny squares, ric-rac,
  blanket stitch). Clicking previews it only for the admin; Save writes `club_look` (one row per club,
  `set_look` RPC; columns colorway = yarn, wallpaper, frame) and everyone's page switches live.
  Unknown names fall back to the defaults (rainbow / granny / rounds). A small script in
  `club.html` puts that club's last-seen look (`bc_look:<address>`) back before first paint.
- Masthead: the club name huge with stacked yarn-colored shadows, the tagline,
  and a "now reading" tag. The menu
  is its own row of granny-square buttons under it, so nothing ever covers it.
- Ticker: BOOK FACTS typed on a strip of paper (~140 stupid-but-true facts in `facts`).
- Shelf: books faced out on a striped crocheted runner; each vote is a bookmark ribbon
  poking out of the top in the voter's color (big votes stand taller); bookseller shelf-talker
  cards under each book; "Still choosing: ..." line for members without a pick who have
  signed in at least once.
- Book Drop: a library date-due card with LATE stamps.
- Bookmark tiers (share of all bookmarks): DUSTY · SKIMMING · INTRIGUED · PAGE TURNER ·
  CAN'T PUT IT DOWN (shown as words on the shelf-talker).
- Names: each member's font, in a darkened shade of their color (no highlighter bar).
- Chat: a 2000s messenger window in the club's colors; a shop bell rings when someone comes in.
- **Daily Reading** (under the chat) and the **🔮 Crystal Ball of Encouragement and Love** archive
  work exactly like Game Club's (`js/pep.js` is a straight copy), with 30 book-flavored sayings.
  Love Notes start on 2026-11-15.

## Re-deploy after changes
- New migration file: `npx supabase db push`.
- Function: `npx supabase functions deploy books --no-verify-jwt --use-api`.
- Preview image + icons: `python scripts/make_share_images.py` (draws the default granny look).
  When the picture changes, give it a new file name in the script and in `index.html`'s and `club.html`'s og:image /
  twitter:image tags: chat apps cache link previews by the image's address.
