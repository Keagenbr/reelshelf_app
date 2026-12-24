<h1 align="center">Reelshelf</h1>

<p align="center">Your downloaded movies and series in one place: a library that finds posters and episode names, a wishlist, watched status, trailers, and sync between your devices.</p>

<p align="center">
  <a href="https://github.com/Keagenbr/reelshelf_app/releases/latest/download/Reelshelf-windows.zip"><img alt="Download for Windows" src="https://img.shields.io/badge/Download-Windows-0078D4?style=for-the-badge&logo=windows&logoColor=white"></a>
  <a href="https://github.com/Keagenbr/reelshelf_app/releases/latest/download/Reelshelf-linux.tar.gz"><img alt="Download for Linux" src="https://img.shields.io/badge/Download-Linux-FCC624?style=for-the-badge&logo=linux&logoColor=black"></a>
  <a href="https://github.com/Keagenbr/reelshelf_app/releases/latest/download/Reelshelf-android.apk"><img alt="Download for Android" src="https://img.shields.io/badge/Download-Android-3DDC84?style=for-the-badge&logo=android&logoColor=white"></a>
</p>

<p align="center">All downloads and older versions: <a href="https://github.com/Keagenbr/reelshelf_app/releases">Releases</a>. On a phone you can also use the web app from your own server (see Setup below) and add it to your home screen.</p>

## Info

| | |
| --- | --- |
| **What it does** | Finds your videos, matches them on TMDB, shows posters, episode names and trailers, keeps a wishlist and watched status, groups movie series together |
| **Apps** | Windows, Linux and Android (Flutter), plus an installable web app (PWA) |
| **Same design everywhere** | One look and feel on every platform |
| **Sync** | Private, invite-only server on Cloudflare (free tier) |
| **Anime** | Own tab, two-way sync with AniList |
| **Downloads (torrents)** | Desktop apps only. Android and web show your library and wishlist |
| **Privacy** | Your library and watch history live on your own server and devices |

---

Library, wishlist and watched tracker for downloaded movies and series, in two apps that share one private server:

- **Desktop app (Flutter, Windows and Linux)** in the project root: scans your disk, matches titles on TMDB, plays with VLC, renames files, and (when switched on) downloads torrents you supply.
- **Mobile web app (installable PWA)** in `server/public/`: your library, wishlist, watched flags and link sources on a phone, with local playback of videos you pick. Works offline. Does not download.
- **Server** in `server/`: a Cloudflare Worker + D1 database for login and sync. It also serves the web app, so there is nothing else to host.

| Path | Contents |
| --- | --- |
| `lib/`, `test/`, `pubspec.yaml` | Flutter desktop app |
| `windows/`, `linux/` | Flutter platform runners |
| `server/src`, `server/schema.sql`, `server/wrangler.toml` | The Worker and its database |
| `server/public/` | Mobile web app (plain HTML/JS, no build step) |
| `server/test/` | Server and web-logic tests |
| `optional/torrent/`, `tool/` | The real torrent engine and the scripts that switch it on |

**Status:** the Dart code has not been compiled by its author (no Flutter SDK was available), so expect a few small errors on the first `flutter analyze`. The server has 18 tests and the web logic 13 (`cd server && npm test && node --no-warnings test/web-tests.mjs`).

## Setup: what you need to do, in order

Do these once. Each step says what you should see when it worked. The app also has a **Settings > Setup checklist** screen that shows which of the in-app steps are still open.

### What you need

| You need | Where to get it | Cost |
| --- | --- | --- |
| A Cloudflare account | https://dash.cloudflare.com/sign-up (no domain needed) | Free |
| Node.js 22 or newer | https://nodejs.org (check with `node --version`) | Free |
| Flutter (recent stable, with Windows or Linux desktop enabled; on Windows also Visual Studio with "Desktop development with C++") | https://docs.flutter.dev/get-started/install (check with `flutter doctor`) | Free |
| A TMDB account and API key | https://www.themoviedb.org/signup | Free |
| VLC player | https://www.videolan.org/vlc/ | Free |

### A. Put the private server online (about 10 minutes)

Run these in the `server/` folder of this repository, one at a time.

| # | Command | What you should see |
| --- | --- | --- |
| 1 | `npm install` | It finishes without errors |
| 2 | `npx wrangler login` | A browser opens. Click Allow. The terminal says "Successfully logged in" |
| 3 | `npx wrangler d1 create reelshelf` | It prints a block containing `database_id = "..."` |
| 4 | Open `wrangler.toml`, replace `PASTE_YOUR_DATABASE_ID_HERE` with that id, save | |
| 5 | `npx wrangler d1 execute reelshelf --remote --file=schema.sql` | It lists the tables it created |
| 6 | `npx wrangler secret put BOOTSTRAP_CODE` | It asks for a value. Type a long random phrase (nothing shows while you type) and write it down: it is your first sign-up code |
| 7 | `npx wrangler deploy` | It prints your server address, for example `https://reelshelf-api.yourname.workers.dev` |
| 8 | Open `<your address>/health` in a browser | It shows `{"ok":true}`. Opening `<your address>/` shows the web app's sign-in page |

Keep two things: **the server address** and **the bootstrap code**.

### B. Get a TMDB API key (about 5 minutes)

1. Create a free account at https://www.themoviedb.org/signup and confirm your email.
2. Go to https://www.themoviedb.org/settings/api and choose **Create** (or Request an API key), then **Developer**. Personal use is fine; the form asks for an app name and a short description.
3. Copy the value called **API Key**. It is about 32 characters. Do not use the long "API Read Access Token".

### C. Build and start the app

1. In the project root run `flutter pub get`, then `flutter run -d windows` (or `linux`). Phones use the web app instead (next section).
2. Downloads are off in the default build. To switch them on see "Turn on downloads" below.
3. On the first screen enter your server address, choose **Sign up**, pick a username and a password of 10 or more characters, and use the bootstrap code as the invite code. This first account becomes the admin.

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
The web app cannot download, scan your disk, rename files on disk, or open VLC. Use the desktop app for those.

### D. Finish in the app (Settings > Setup checklist)

| Step | What to do |
| --- | --- |
| TMDB API key | Paste the key from section B |
| Video folders | Add the folders that hold your movies and series, then open the Scan tab and tap Scan |
| VLC | Install VLC if the checklist says it was not found |
| Country and link sites | Pick your country code (for example ZA or US) and add any search sites you want, using `{title}` where the film name goes |
| Downloads (after you turn them on) | Check Wi-Fi only, the speed limits and the download folder |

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


## Turn on downloads

The default build has no torrent engine, so it builds everywhere. The real engine uses the native `libtorrent_flutter` library (GPL v3: check the licence before sharing builds).

- Windows: `powershell -ExecutionPolicy Bypass -File tool\enable_torrents.ps1`
- Linux: `./tool/enable_torrents.sh`

The script adds the package, copies `optional/torrent/libtorrent_engine.dart` into `lib/services/`, and points the download manager at it. Then `flutter run -d windows`.

**If the Windows build then fails** with "prebuilt download failed ... Could not find LibtorrentRasterbar": the package could not download its prebuilt library and tried to build libtorrent from source. Download `windows-native-lib-x64.zip` from the package's GitHub release for the version in `pubspec.lock`, unzip it into `prebuilt\windows\x64\` inside the package folder (`%LOCALAPPDATA%\Pub\Cache\hosted\pub.dev\libtorrent_flutter-<version>\`), and run again. To switch downloads back off, delete `lib/services/libtorrent_engine.dart`, undo the two edits in `lib/state/download_manager.dart`, and remove the package from `pubspec.yaml`.

## Updating an existing server (needed for the newest version)

Run these in the `server` folder, in order. Both are safe to repeat:

```
npx wrangler d1 execute reelshelf --remote --file=schema.sql
npx wrangler deploy
```

The first adds the tables (your computer's library list). The second publishes the new server and web app.

## Android app and web app

The Android app is the same Flutter app as the desktop one, with the same screens, icons and floating bottom bar. The web app (open the server address in a phone browser and use Add to Home Screen) looks and works the same, for phones where you do not want to install an APK.

Set up Android once (Flutter and the Android SDK must be installed):

```
flutter pub get
dart run tool/android_setup.dart      # creates android/ and adds the permissions and magnet: link support
flutter run                           # phone plugged in with USB debugging, or: flutter build apk --release
```

On first scan Android asks for access to files; allow it so the app can read your videos. Tapping Play hands the file to the phone's video player. Downloading torrents is desktop only (Windows and Linux). On the phone, the Wishlist shows what is on your computer.

## Posters and search without a key per device

Put one TMDB key on the server and every signed-in device gets posters, episode names, wishlist suggestions and streaming availability with no setup:

```
cd server
npx wrangler secret put TMDB_KEY      # paste your free TMDB v3 API key
npx wrangler deploy
```

A device can still use its own key (Settings), which is used instead of the server's.

## Anime tab and AniList

- The **Anime** tab holds titles TMDB lists as Animation with Japanese original language. Any title can be moved in or out: the "Count as anime" switch on its page (desktop) or its ⋮ menu (phone). Press Settings > Refresh cached data once so the existing library gets flagged.
- **AniList two-way sync (runs on your device, not the server).** AniList blocks the shared Cloudflare server addresses, so the apps talk to AniList directly and the token never reaches your server. On anilist.co open Settings > Developer > Create new client and set its Redirect URL to exactly the address the web app shows in Profile > AniList (it is your site's address plus `/anilist-link`, for example `https://movie.example.com/anilist-link`). Paste the Client ID in the web app and tap Connect. For the desktop or Android app, tap Copy token on the page you land on and paste it into Profile > AniList there. "Sync AniList now" pulls your AniList progress and pushes newer local progress; the newest change wins per title. Only titles marked anime take part, and the desktop app must have synced its library list first. If you linked AniList with an older version, run `npx wrangler d1 execute reelshelf --remote --file=schema.sql` once: it deletes the old server-side token table.

## Episode names and live wishlist search

Series pages show episode thumbnails and names from TMDB (IMDb has no free public API; TMDB's names normally match). "Change view" switches between list, grid and compact. "Rename files with episode names" renames files to `Title - S01E02 - Name.ext`. Adding to the wishlist searches as you type and suggests what is trending; both need a TMDB key in Settings.

## Passwords and account security

- New passwords need 12 to 200 characters, must not contain your username, and are checked against a list of common passwords and (privately, only the first 5 characters of a hash are sent) against known data breaches.
- Profile > **Change password** (desktop app and web app) asks for the current password. Every other device is signed out; the one you used stays signed in.
- Too many wrong passwords lock the account and the address for 15 minutes.
- Passwords are stored only as salted hashes; sign-in tokens are stored hashed and expire after 60 days.

## Your computer's library on your phone

The desktop app uploads a plain list of the files it has (title, year, episode, quality, file name) after each sync. The web app shows it under **Library** as a list; use Refresh to pull the latest. The web app cannot play those files, they stay on the computer.

## Marking things watched

Each title can be **To watch**, **Watching** or **Watched**. Desktop: hover a poster and use the pill at the bottom of the card. Web: tap the three dots on a tile. The status syncs between devices (no server update needed).

## Finding a download

In **Add download**, the **Search for download** button opens your own saved sites (Profile > link sources) with the title filled in. Copy the magnet link from the site and paste it into the box. Reelshelf has no built-in torrent search.

## Settings > Refresh cached data

Forgets every saved TMDB answer, looks up unmatched or under-review titles again, and re-downloads all posters. Matches you confirmed or typed by hand, and posters you picked by hand, are kept. Titles TMDB could not find are also retried automatically after 3 days.

## Test checklist

Put these files in a scanned folder (empty files are fine for the matching tests, but use one real video to test playback): `Dune.Part.Two.2024.1080p.WEBRip.x265.mkv`, `The.Bear.S02E05.720p.mp4`, `The.Bear.S02E06.720p.mp4`, and `Past_Lives_final_cut.mp4`.

- [ ] Scan finds all four files and groups the two Bear episodes into one series.
- [ ] Dune shows a poster and synopsis from TMDB, and The Bear shows an episode count.
- [ ] `Past_Lives_final_cut.mp4` appears under Needs review, and Pick with `Past Lives` fixes it.
- [ ] Add a wishlist entry for `Arrival (2016)`, then copy a file called `Arrival.2016.720p.mkv` into the folder and scan: the entry turns Downloaded without being touched.
- [ ] Turn on Offline mode, restart the app: the library, posters and synopses still show.
- [ ] Delete one file from disk and scan: it leaves the library.
- [ ] Play opens VLC on Windows and Linux. With VLC uninstalled, the player picker appears.
- [ ] Switch Playback to Ask me each time: a dialog appears on every Play.
- [ ] Resize the desktop window below 800 px: the side rail becomes a bottom bar.
- [ ] Add a wishlist title, open it: the chip says Want to download. Add a torrent you are allowed to download: it changes to Downloading with a moving ring.
- [ ] Set the download limit to 256 KB/s: the speed shown stays near it.
- [ ] Pick a different folder in the Add download sheet: the finished file is saved there and still appears in the library.
- [ ] When the download ends the chip changes to Downloaded, the poster appears, and Play works. Sign in on a second device: its info screen still says Want to download.
- [ ] Start the app with it as an argument (desktop): the Add download sheet opens with the link filled in.
- [ ] Change a poster with each of the four actions, restart the app, then Reset.
- [ ] Rename `The Bear` to `Bear Test`: both episodes move to the new name and keep S02E05 and S02E06, watched ticks stay, and the poster follows.
- [ ] Rename again with "Also rename the files on disk": the files become `Bear Test - S02E05.mp4` and so on, and a rescan keeps them in the same series.
- [ ] Open Settings > Setup checklist: every row ticks as you finish it.


## Known limits

| Limit | Why |
| --- | --- |
| No resume position | VLC does not report playback progress back to the app |
| A download fetches every file in the torrent | The torrent library documents no per-file selection |
| Wi-Fi only cannot detect roaming | The connectivity package reports the network type only |
| Last-write-wins sync needs roughly correct device clocks | The newest change wins |
| Pick re-matches one file, not a whole series | Each file is matched on its own |
| Web app cannot download, scan disks or rename files on disk | Browsers do not allow it |
| Web app forgets picked files on Safari/Firefox | No file-handle API there |
| PBKDF2 is capped at 100,000 rounds | Cloudflare Workers allow no more |
