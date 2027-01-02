<h1 align="center">Reelshelf</h1>

<p align="center">Your movies and series in one place: a library that finds posters and episode names, a wishlist, watched status, trailers, and sync between your devices.</p>

<p align="center">
  <a href="https://github.com/Keagenbr/reelshelf_app/releases/latest/download/Reelshelf-setup.exe"><img alt="Download for Windows" src="https://img.shields.io/badge/Download-Windows-0078D4?style=for-the-badge&logo=windows&logoColor=white"></a>
  <a href="https://github.com/Keagenbr/reelshelf_app/releases/latest/download/Reelshelf-android.apk"><img alt="Download for Android" src="https://img.shields.io/badge/Download-Android-3DDC84?style=for-the-badge&logo=android&logoColor=white"></a>
</p>

<p align="center">All downloads and older versions: <a href="https://github.com/Keagenbr/reelshelf_app/releases">Releases</a>. On a phone you can also use the web app from your own server (see Setup below) and add it to your home screen.</p>

## Info

| | |
| --- | --- |
| **What it does** | Finds your videos, matches them on TMDB, shows posters, episode names and trailers, keeps a wishlist and watched status, groups movie series together |
| **Apps** | Windows, Linux and Android (Flutter), plus an installable web app (PWA) |
| **Same design everywhere** | One look and feel on every platform |
| **Sync** | Private, invite-only server on Cloudflare (free tier). Each device sends and fetches only what changed |
| **Playback** | Windows plays inside the app (media_kit/mpv) with a mini-player, autoplay settings and intro and credits markers on the timeline, and marks titles Watching and Watched; your system's default video player is the fallback (VLC is optional). Android (beta) plays inside the app too, or hands the file to the phone's player (Settings > Playback) |
| **Anime** | Own tab, two-way sync with AniList |
| **Builds** | GitHub Actions builds Windows and Android when you push a tag like `v1.2.0` |
| **Friends** | Friend codes, invites that make friends automatically, optional sharing of your library (titles only) |
| **Privacy** | Your library and watch history live on your own server and devices |

---

Library, wishlist and watched tracker for your movies and series, in two apps that share one private server:

- **Desktop app (Flutter, Windows and Linux)** in the project root: scans your disk, matches titles on TMDB, plays in the app or in your default video player, and renames files.
- **Mobile web app (installable PWA)** in `server/public/`: your library, wishlist, watched flags and link sources on a phone, with local playback of videos you pick. Works offline.
- **Server** in `server/`: a Cloudflare Worker + D1 database for login and sync. It also serves the web app, so there is nothing else to host.

| Path | Contents |
| --- | --- |
| `lib/`, `test/`, `pubspec.yaml` | Flutter desktop app |
| `windows/`, `linux/` | Flutter platform runners |
| `server/src`, `server/schema.sql`, `server/wrangler.toml` | The Worker and its database |
| `server/public/` | Mobile web app (plain HTML/JS, no build step) |
| `server/test/` | Server and web-logic tests |
| `tool/` | One-time Android setup script |

**Status:** the Dart code has not been compiled by its author (no Flutter SDK was available), so expect a few small errors on the first `flutter analyze`. `cd server && npm test` runs 32 server tests, 17 web-logic tests and 7 AniList tests.

## Setup: what you need to do, in order

Do these once. Each step says what you should see when it worked. The app also has a **Settings > Setup checklist** screen that shows which of the in-app steps are still open. Its entry in Settings goes away once every step is done.

### What you need

| You need | Where to get it | Cost |
| --- | --- | --- |
| A Cloudflare account | https://dash.cloudflare.com/sign-up (no domain needed) | Free |
| Node.js 22 or newer | https://nodejs.org (check with `node --version`) | Free |
| Flutter (recent stable, with Windows or Linux desktop enabled; on Windows also Visual Studio with "Desktop development with C++") | https://docs.flutter.dev/get-started/install (check with `flutter doctor`) | Free |
| A TMDB account and API key | https://www.themoviedb.org/signup | Free |

### A. Put the private server online (about 10 minutes)

Run these in the `server/` folder of this repository, one at a time.

| # | Command | What you should see |
| --- | --- | --- |
| 1 | `npm install` | It finishes without errors |
| 2 | `npx wrangler login` | A browser opens. Click Allow. The terminal says "Successfully logged in" |
| 3 | `npx wrangler d1 create reelshelf` | It prints a block containing `database_id = "..."` |
| 4 | Copy `.env.example` to `.env`, set `D1_DATABASE_ID` to that id, save | |
| 5 | `npm run db -- --file=schema.sql` | It lists the tables it created |
| 6 | `npx wrangler secret put BOOTSTRAP_CODE` | It asks for a value. Type a long random phrase (nothing shows while you type) and write it down: it is your first sign-up code |
| 7 | `npm run deploy` | It prints your server address, for example `https://reelshelf-api.yourname.workers.dev` |
| 8 | Open `<your address>/health` in a browser | It shows `{"ok":true}`. Opening `<your address>/` shows the web app's sign-in page |

Keep two things: **the server address** and **the bootstrap code**.

### B. Get a TMDB API key (about 5 minutes)

1. Create a free account at https://www.themoviedb.org/signup and confirm your email.
2. Go to https://www.themoviedb.org/settings/api and choose **Create** (or Request an API key), then **Developer**. Personal use is fine; the form asks for an app name and a short description.
3. Copy the value called **API Key**. It is about 32 characters. Do not use the long "API Read Access Token".

### C. Build and start the app

1. In the project root run `flutter pub get`, then `flutter run -d windows` (or `linux`). Phones use the web app instead (next section).
2. On the first screen enter your server address, choose **Sign up**, pick a username and a password of 10 or more characters, and use the bootstrap code as the invite code. This first account becomes the admin.

### C2. Use the web app on your phone (no build needed)

1. On your phone open your server address (the one from step A7) in **Chrome (Android)** or **Safari (iPhone)**.
2. Choose **Create account** and sign up with an invite code (the first account uses the bootstrap code), or sign in with your existing account.
3. Install it: iPhone Share > Add to Home Screen. Android menu > Install app. It now opens offline.
4. **Settings**: paste your TMDB key, then **Add videos** (pick files, or a folder in Chrome/Edge).

| What works | Chrome / Edge (desktop, Android*) | Safari (iPhone), Firefox |
| --- | --- | --- |
| Library, wishlist, watched, sync, offline | Yes | Yes |
| Picked files remembered between visits | Yes (tap Play once per visit to re-allow) | No: re-select files each visit |
| Pick a whole folder | Yes where the folder picker exists | No |
| Plays MP4/WebM | Yes | Yes |
| Plays MKV or some HEVC files | Often not | No |

\*Support for the file pickers on Android Chrome is reported inconsistently by browser data sources; the app detects it and falls back to a normal file chooser.
The web app cannot scan your disk or rename files on disk. Use the desktop app for those.

### D. Finish in the app (Settings > Setup checklist)

| Step | What to do |
| --- | --- |
| TMDB API key | Paste the key from section B |
| Video folders | Add the folders that hold your movies and series, then open the Scan tab and tap Scan |
| Country and link sites | Pick your country code (for example ZA or US) and add any search sites you want, using `{title}` where the film name goes |

### E. Invite other people

Signed in as admin, open **Settings > Profile > Invite a friend**. Send them the code (it works once and lasts 7 days) and your server address.
They enter the address, choose Sign up and use that code.

### If something goes wrong

| Problem | Fix |
| --- | --- |
| The app says it cannot reach the server | The address must start with `https://`. Open `/health` in a browser to check it |
| "Invalid invite code" for the first account | The bootstrap code must match exactly. Run step A6 again to set a new one |
| TMDB shows no posters | Check the key is the short API Key, TMDB lookups are on, and Offline mode is off. Then scan again |
| Wrangler says you are not logged in | Run `npx wrangler login` again |



## Updating an existing server (needed for the newest version)

Run these in the `server` folder, in this order, before the deploy. The first is safe to repeat:

```
npm run db -- --file=schema.sql
```

Then run these once each, only if your server was set up before the version that needs them. Do not run 0006 on a server set up after 4.1.6: it fails with "duplicate column", which is harmless. Do not run 0005 again after the first time: it would bring back friendships you have removed.

```
npm run db -- --file=migrations/0005_invite_friends.sql   # servers set up before 4.1.5
npm run db -- --file=migrations/0006_changed_at.sql       # servers set up before 4.1.6
```

Then publish the new server and web app:

```
npm run deploy
```

`0005` makes everyone who already joined with one of your invites your friend (new sign-ups do this themselves). `0006` lets devices sync only what changed.

For the invite-friends change, run this once as well (it makes friends of everyone who already joined with one of your invites; running it again would bring back friendships you have since removed):

```
npm run db -- --file=migrations/0005_invite_friends.sql
```

## Android app and web app

The Android app is the same Flutter app as the desktop one, with the same screens, icons and floating bottom bar. The web app (open the server address in a phone browser and use Add to Home Screen) looks and works the same, for phones where you do not want to install an APK.

Set up Android once (Flutter and the Android SDK must be installed):

```
flutter pub get
dart run tool/android_setup.dart      # creates android/ and adds the permissions
flutter run                           # phone plugged in with USB debugging, or: flutter build apk --release
```

On first scan Android asks for access to files; allow it so the app can read your videos. Tapping Play hands the file to the phone's video player. On the phone, the Wishlist shows what is on your computer.

## Posters and search without a key per device

Put one TMDB key on the server and every signed-in device gets posters, episode names, wishlist suggestions and streaming availability with no setup:

```
cd server
npx wrangler secret put TMDB_KEY      # paste your free TMDB v3 API key
npm run deploy
```

A device can still use its own key (Settings), which is used instead of the server's.

## Anime tab and AniList

- The **Anime** tab holds titles TMDB lists as Animation with Japanese original language. Any title can be moved in or out: the "Count as anime" switch on its page (desktop) or its ⋮ menu (phone). Press Settings > Refresh cached data once so the existing library gets flagged.
- **AniList (public profile, read only).** In the web app open Settings > Profile > Connect AniList and enter your AniList user name (your list must be public: AniList Settings > Anime & Manga, "Private" off). No login or token is needed and nothing is written to AniList. The Library > Anime tab then shows your Watching, Plan to watch and Watched anime with covers; a download icon marks the ones you already have as files, and tapping one opens an info card with details and the trailer. The desktop and Android apps have the same box in Profile and pull your AniList progress into their watch status. AniList is called from your device, never from the server, because AniList blocks shared Cloudflare Workers addresses. If you linked AniList with an older version, run `npm run db -- --file=schema.sql` once: it deletes the old server-side token table.

## Episode names and live wishlist search

Series pages show episode thumbnails and names from TMDB (IMDb has no free public API; TMDB's names normally match). "Change view" switches between list, grid and compact. "Rename files with episode names" renames files to `Title - S01E02 - Name.ext`. Adding to the wishlist searches as you type and suggests what is trending; both need a TMDB key in Settings. In Scan, accepted matches stay accepted when the app opens again, and **Accept all** accepts and renames every file waiting for review.

## Passwords and account security

- New passwords need 12 to 200 characters, must not contain your username, and are checked against a list of common passwords and (privately, only the first 5 characters of a hash are sent) against known data breaches.
- Profile > **Change password** (desktop app and web app) asks for the current password. Every other device is signed out; the one you used stays signed in.
- Too many wrong passwords lock the account and the address for 15 minutes.
- Passwords are stored only as salted hashes; sign-in tokens are stored hashed and expire after 60 days.

## Your computer's library on your phone

The desktop app uploads a plain list of the files it has (title, year, episode, quality, file name) after each sync. The web app shows it under **Library** as a list; use Refresh to pull the latest. The web app cannot play those files, they stay on the computer.

## Marking things watched

Each title can be **To watch**, **Watching**, **Watched** or **Re-watch** (a title you are watching again: it shows in Continue Watching, and a series starts again at the first episode). Desktop: hover a poster and use the pill at the bottom of the card. Web: tap the three dots on a tile. The status syncs between devices, and only what changed is sent.


## Settings > Refresh cached data

Forgets every saved TMDB answer, looks up unmatched or under-review titles again, and re-downloads all posters. Matches you confirmed or typed by hand, and posters you picked by hand, are kept. Titles TMDB could not find are also retried automatically after 3 days.

## Friends

- **Friend codes:** open the Friends screen (the people icon in the Library) and tap **Generate friend code**. Give the code to someone, and they enter it under **Connect friend**. The connection works both ways. Generating a new code replaces the old one.
- **Invites make friends:** whoever joins with your invite code becomes your friend straight away, and you become theirs.
- **Sharing:** friends can see your library (titles, years and posters only, never file names or paths) when you turn on **Let friends view my library** in Profile. Turn on **Let friends copy my sites** to let them copy your link sources. Until you turn these on, friends see nothing. Someone who is not connected to you, or who is not sharing, sees "not sharing" and nothing else.
- **Removing:** either side can **Remove friend** at any time.

## Video playback

- **Play** opens the file in the app's own player. A series or film collection plays as one playlist.
- **Mini-player:** press the mini-player button (or the **I** key) to shrink the video into a small window that stays above the app while you browse. Click the window to return to full screen.
- **Autoplay** (Settings > Playback) has two switches:
  - **Autoplay next episode:** when an episode ends, the next one starts by itself. When it is off, the episode pauses just before its end and an info card offers the next episode with a **Play next** button.
  - **Autoplay when an episode opens:** when it is off, an episode opens paused at its start or at its resume point.
- **Intro, recap and credits:** the seek bar shows coloured bands for them, taken from the chapters saved when the file was scanned, from the player's own chapter list, or from TheIntroDB (see Settings > Skip intro and credits). A **Skip** button appears during an intro or recap, and a **Play next** card appears during the credits.

## Chapters

When a video file is scanned, Reelshelf reads the chapter list stored inside it. Supported files are **MKV**, **WebM**, **MP4** and **MOV**. The chapter names drive the intro, recap and credits markers, so a file with chapters named "Intro" or "Credits" shows them without a TheIntroDB lookup.

- **How it is read:** the app reads only the parts of the file that hold the chapters, not the whole film. MKV and WebM use the Chapters section. MP4 and MOV use the chapter list (udta > chpl) or the chapter text track, whichever the file has.
- **When:** each scan reads files that are new or have changed since the last scan. Other files are left alone, so a rescan stays quick.
- **Kept on this device only:** chapters are saved in the app's local database on the device that scanned the file. They are never synced and never sent to the server, so other devices read their own files.
- **Name matching (not case-sensitive):**
  - Intro: a name that starts with "intro", "opening", "op" or "title". Counts only in the first half of the film.
  - Recap: a name containing "recap" or "previously". Counts only in the first half of the film.
  - Credits: a name containing "credits", "outro", "ending", "end roll" or "closing". Counts only in the second half of the film.
  - An intro or recap lasts until the next chapter starts.
- **Where they show:** the seek bar in the Windows in-app player. Android and the default video player have no seek bar, so the chapters are read but not drawn there.
- **No chapters, or an unsupported file:** nothing is saved for it beyond a note that it was checked, and the player's own chapter list (or TheIntroDB) is used as before.
- **Episode lists:** tapping anywhere on an episode row plays it. The checkbox marks it watched.

### Android (beta, 4.2.0-beta.1)

- The Android beta plays files inside the app (the same engine as Windows), with resume and watched tracking. Settings > Playback chooses **In-app player** (the default) or **Phone's video player**.
- It is the core player only: no mini-player, intro, recap and credits markers, chapters or next-episode card yet. The autoplay settings are Windows-only for now.
- Beta builds are pre-releases with the file `Reelshelf-android-beta.apk`. The in-app updater does not offer them, so download it from https://github.com/Keagenbr/reelshelf_app/releases/tag/v4.2.0-beta.1.
- Android will not install an older build over a newer one. To go back to the stable app, uninstall the beta first.

## Test checklist

Put these files in a scanned folder (empty files are fine for the matching tests, but use one real video to test playback): `Dune.Part.Two.2024.1080p.WEBRip.x265.mkv`, `The.Bear.S02E05.720p.mp4`, `The.Bear.S02E06.720p.mp4`, and `Past_Lives_final_cut.mp4`.

- [ ] Scan finds all four files and groups the two Bear episodes into one series.
- [ ] Dune shows a poster and synopsis from TMDB, and The Bear shows an episode count.
- [ ] `Past_Lives_final_cut.mp4` appears under Needs review, and Pick with `Past Lives` fixes it.
- [ ] Add a wishlist entry for `Arrival (2016)`, then copy a file called `Arrival.2016.720p.mkv` into the folder and scan: the entry turns In library without being touched.
- [ ] Turn on Offline mode, restart the app: the library, posters and synopses still show.
- [ ] Delete one file from disk and scan: it leaves the library.
- [ ] Play opens the default video player on Windows and Linux. With Playback set to Ask me each time, a dialog appears on every Play.
- [ ] Switch Playback to Ask me each time: a dialog appears on every Play.
- [ ] Resize the desktop window below 800 px: the side rail becomes a bottom bar.
- [ ] Change a poster with each of the four actions, restart the app, then Reset.
- [ ] Rename `The Bear` to `Bear Test`: both episodes move to the new name and keep S02E05 and S02E06, watched ticks stay, and the poster follows.
- [ ] Rename again with "Also rename the files on disk": the files become `Bear Test - S02E05.mp4` and so on, and a rescan keeps them in the same series.
- [ ] Open Settings > Setup checklist: every row ticks as you finish it, and the entry disappears from Settings once all are done.
- [ ] Turn off "Autoplay next episode", then let an episode reach its end: it pauses and the "Next episode" card appears. Turn off "Autoplay when an episode opens": a new episode opens paused.
- [ ] Press the mini-player button with a menu open: the full-size video closes and the small window stays.
- [ ] Tap the middle of an episode row in the list view: it plays.
- [ ] On an episode with intro or credits markers, the seek bar shows coloured bands, and hovering shows their names.
- [ ] Scan a folder with an MKV and an MP4 that both have chapters named Intro and Credits: after the scan, the Windows in-app player shows both bands on each file, and the chapters are not synced to your other devices.
- [ ] Invite someone and let them sign up: each of you appears in the other's Friends list.
- [ ] Change a title's status on the phone: it reaches Windows at the next sync, and an unchanged library does not re-download anything.
- [ ] Start a download on the phone: it appears on the Windows Downloads tab.
- [ ] Android beta: a new install plays files inside the app by default, and Settings > Playback can switch to Phone's video player.
- [ ] Android beta: an MKV and an MP4 both play, seeking and pausing work, and closing then reopening resumes where it stopped.
- [ ] The stable 4.1.6 app does not offer the beta as an update, and the beta does not appear in the stable update check.
- [ ] On Android, a release whose notes have only a Windows list is not offered as an update, and the "What's new" popup shows only the Phone list.


## Release notes and updates

Each version's notes in `assets/CHANGELOG.md` have a `### Windows` list and a `### Phone` list. The Windows app (and Linux) shows the Windows list and the Android app shows the Phone list, in the "What's new" popup and in the update dialog. A release with no items for an app is skipped by that app's update check, so a Windows-only change does not offer an Android update. Both files are still built and attached to every release, so the "latest" download links keep working. Notes with no `###` heading apply to every app.

## Known limits

| Limit | Why |
| --- | --- |
| No resume position in other players | Default players and VLC do not report playback progress back to the app (the in-app player does resume) |
| Wi-Fi only cannot detect roaming | The connectivity package reports the network type only |
| Last-write-wins sync needs roughly correct device clocks | The newest change wins |
| Pick re-matches one file, not a whole series | Each file is matched on its own |
| Web app cannot scan disks or rename files on disk | Browsers do not allow it |
| Web app forgets picked files on Safari/Firefox | No file-handle API there |
| PBKDF2 is capped at 100,000 rounds | Cloudflare Workers allow no more |
| Android beta is the core player only | No mini-player, skip bands, chapters, autoplay settings or next-episode card on Android yet |
| Chapters are not synced | By design: they come from each device's own files, and the server never sees them |
| Chapter bands only in the Windows in-app player | Android and the default player have no seek bar to draw them on |
| Only MKV, WebM, MP4 and MOV carry chapters here | Other containers (for example AVI) are not read |

## Torrent downloads (Android only)

The Android app has a **Downloads** tab: add a magnet link (or a `.torrent` file), watch progress, pause,
resume, reorder the queue. Finished files go to your video folder and the library scans them by itself.

- **Magnet links:** tap a `magnet:` link in any browser or app and choose Reelshelf.
- **Network:** Wi-Fi only, only on chosen Wi-Fi networks, speed limits (separate for mobile data), a schedule (for example overnight).
- **Queue:** choose how many run at once, drag to reorder, "Move to top".
- **Sharing:** stop right away, at a share ratio, after some hours, or keep sharing.
- **Notification:** a foreground notification keeps downloads running in the background, with Pause all / Resume all.
- **Status on other devices:** the Downloads tab on Windows and Linux shows what the phone is downloading, read only, through your server. Tap a download to open its Info page. Friends never see it. Download settings > Saver sends this once a minute instead of every 10 seconds.

The torrent engine is [libtorrent4j](https://github.com/aldenml/libtorrent4j) (libtorrent for Java, from Maven
Central), wrapped in `android/app/src/main/kotlin/com/example/reelshelf/TorrentBridge.kt`. Nothing extra to install:
the Android build downloads it by itself. Windows and Linux builds do not include it.
