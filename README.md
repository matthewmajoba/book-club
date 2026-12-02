# Book Club

A cozy little website for book clubs, in a deliberately mid-2000s-looking, granny-square style.
Anyone can start a club at `/<address>`: everyone puts one book on the shelf, spends 3 🔖
bookmarks on the ones they want to read, and chats in an old-school chat room.

- `index.html` + `js/welcome.js`: the welcome page (start a club, or get back to yours).
- `club.html` + `js/app.js`: one club's page (`/<address>`, see `vercel.json`).
- `js/pw.js`: password boxes, password rules, and asking the browser to save passwords.
- `js/db.js`: the database connection and this browser's sign-in. `js/look.js`: the club's look.
- `supabase/migrations/`: database tables, rules and seed data.
- `supabase/functions/books/`: server function for Open Library search + page counts.
- `scripts/make_share_images.py`: draws the link-preview image and app icons.
- `PLAN.md`: every decision made so far.

Secrets live only in `.env.local` and `member-codes.txt`, which are never committed.

To run it locally: `python scripts/dev_server.py`, then open http://localhost:8123. It talks to the
real database unless `js/config.local.js` exists (then it uses the local test database from
`npx supabase start`).
