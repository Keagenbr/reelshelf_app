# Reelshelf private server

A Cloudflare Worker plus a D1 database. It gives you invite-only accounts and syncs each user's
profile, wishlist and watched flags between their devices. Free Cloudflare plan is enough.

## Before you start

You need a free Cloudflare account (https://dash.cloudflare.com/sign-up, no domain needed) and Node.js 22 or newer (`node --version`).

## Deploy (once)

Run these in this folder, one at a time.

```bash
npm install                                   # installs wrangler. Expect: no errors
npx wrangler login                            # opens a browser: click Allow
npx wrangler d1 create reelshelf              # prints database_id = "..."
```

Copy `.env.example` to `.env` and set `D1_DATABASE_ID` to that id (or set it as an environment variable). Then:

```bash
npm run db -- --file=schema.sql               # creates the tables
npx wrangler secret put BOOTSTRAP_CODE        # type a long random phrase (hidden while typing) and write it down
npm run deploy                                # prints https://reelshelf-api.<you>.workers.dev
```

Check it: open `https://reelshelf-api.<you>.workers.dev/health` in a browser. It should show `{"ok":true}`.
To change the bootstrap code later, run the `secret put` line again. To redeploy after editing code, run `npm run deploy`.
Cloudflare Git builds: add `D1_DATABASE_ID` as a build variable and set the deploy command to `npm run deploy`.

## First account (admin)

Open the app, enter the Worker address, choose Sign up, and use the BOOTSTRAP_CODE as the invite code.
That first account is the admin. The bootstrap code is ignored once any account exists.

## Inviting people

Signed in as admin, open Profile > Invite a friend. The app shows a single-use code that expires
in 7 days. Send it to your friend with the server address.

## Security notes

- Passwords are hashed with PBKDF2-SHA256 (100,000 rounds, the Workers maximum) and need 10+ characters.
- Session tokens are random, stored only as hashes, expire after 60 days, and end on logout.
- Five wrong passwords lock a username for 15 minutes; guessing invite codes is throttled per address.
- Everything runs over HTTPS on workers.dev. Do not put the server on plain HTTP.
- For extra safety add a Cloudflare rate-limiting rule on `/auth/*` in the dashboard.
- To remove a user or revoke a session, run SQL with `npm run db -- --command "..."`.

## Test

```bash
npm test      # needs Node 22 or newer; no packages required
```

## Web app (v4)

`public/` holds the mobile web app. `wrangler.toml` serves it as static assets and only runs the Worker first for the API
paths (`/auth/*`, `/me`, `/sync`, `/admin/*`, `/users/*`, `/health`). Same origin means no CORS and one `npm run deploy`.
Tests: `node --no-warnings test/run-tests.mjs` (API) and `node --no-warnings test/web-tests.mjs` (web logic against the real Worker).
If you change a file in `public/`, bump `CACHE` in `public/sw.js` so phones pick up the new version.

## Newer endpoints

- `POST /auth/password` body `{currentPassword, newPassword, device}` returns a fresh `{token}`; all other sessions are deleted. A wrong current password returns 403 and counts toward the lockout.
- `PUT /library` body `{deviceId, deviceName, items[]}` stores a device's file list (replaced each time, up to 5000 items); `GET /library` returns every device's list for the signed-in user.
- `GET /tmdb/<path>`: signed-in read-only proxy to TMDB using the `TMDB_KEY` secret (search, trending, details, images, watch providers, season episodes only; the caller's own `api_key` is ignored).
- AniList is not handled by the server. The apps read a public AniList profile directly (the web app from the browser, the Flutter apps from the device), because AniList blocks shared Cloudflare Workers addresses. Library items carry an `anime` flag, used to mark which AniList entries are downloaded.
- `PWNED_CHECK = "off"` (environment variable) turns off the breach lookup, which otherwise fails open when the lookup service is unreachable.
- `public/_headers` sets the security headers (CSP, frame blocking, HSTS) for the web app.


## Friend connections migration

Before deploying the updated Worker, apply the additive migration to an existing D1 database:

```sh
npm run db -- --file=migrations/0002_friends.sql
```

Users generate a shareable friend code and give it to another Reelshelf account. Connecting creates a mutual relationship; it does not grant account access. A connected user can view titles only when the owner enables **Share my library** in Profile. The shared response contains titles, years, episode counts, and TMDB poster paths only—never local paths or filenames. Generating a new code invalidates the previous code.


## Crash reports and the welcome page

- Apply `server/migrations/0003_crash_reports.sql` to an existing database before deploying this version:
  `npm run db -- --file=migrations/0003_crash_reports.sql`
- `POST /reports` (signed in) stores a crash report sent by an app that has "Send crash reports" turned on. Admins read them with `GET /admin/reports` (shown in the web app under Settings) and clear them with `POST /admin/reports/clear`.
- `public/welcome.html` is a public page at `/welcome` with a sample-data demo, Sign in / Create account links and a self-hosting guide. It needs no account and calls no API.

## Download status migration

Apply this to an existing database before deploying the updated Worker:

```sh
npm run db -- --file=migrations/0004_downloads.sql
```

`PUT /downloads` stores what a signed-in phone is downloading (title, state, size, speed, peers) and `GET /downloads` returns it to the same account only. Magnet links and folder paths are never sent, and friends cannot see it.

## Invited friends migration

Anyone who signs up with your invite code is now your friend, and you are theirs. To do the same for people who already signed up, run this **once** after deploying (running it again would restore friendships that were removed since):

```sh
npm run db -- --file=migrations/0005_invite_friends.sql
```

Friends only see your library if you turn on **Share my library**.
