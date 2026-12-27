<h1 align="center">Reelshelf</h1>

<p align="center">Your movies and series in one place: a library that finds posters and episode names, a wishlist, watched status and trailers. Everything stays on your device.</p>

## Info

| | |
| --- | --- |
| **What it does** | Finds your videos, matches them on TMDB, shows posters, episode names and trailers, keeps a wishlist and watched status, groups movie series together |
| **Apps** | Windows, Linux and Android (Flutter) |
| **Data** | Stored on the device only. No login, no account, no sync server |
| **Anime** | Own tab, two-way sync with your public AniList profile |
| **Downloads** | None. Reelshelf only reads files that are already in your folders |
| **Builds** | GitHub Actions builds Windows and Android when you push a tag like `v1.2.0` (`.github/workflows/release.yml`) |

## Project layout

| Path | Contents |
| --- | --- |
| `lib/`, `test/`, `pubspec.yaml` | The Flutter app |
| `windows/`, `linux/`, `android/` | Flutter platform runners |
| `tool/android_setup.dart` | One-time Android setup (permissions) |
| `server/` | Old Cloudflare Worker and web app. **The app no longer connects to it.** It is kept only as an archive and can be deleted |

**Status:** the Dart code has not been compiled by its author (no Flutter SDK was available), so expect a few small errors on the first `flutter analyze`.

## Setup

You need Flutter (recent stable, with Windows or Linux desktop enabled; on Windows also Visual Studio with "Desktop development with C++"), a free TMDB API key, and VLC.

1. Get a TMDB key: create an account at https://www.themoviedb.org/signup, open https://www.themoviedb.org/settings/api, choose **Developer**, and copy the short value called **API Key** (not the long Read Access Token).
2. In the project root run `flutter pub get`, then `flutter run -d windows` (or `linux`).
3. In the app open **Settings > Setup checklist**: paste the TMDB key, add the folders that hold your movies and series, then open the Scan tab and tap Scan.
4. Pick your country code (for example ZA or US) in Profile and add any search sites you want, using `{title}` where the film name goes.

### Android

```
flutter pub get
dart run tool/android_setup.dart      # creates android/ and adds the permissions
flutter run                           # phone plugged in with USB debugging, or: flutter build apk --release
```

On first scan Android asks for access to files; allow it so the app can read your videos. Tapping Play hands the file to the phone's video player.

### Building a release

```
flutter build windows --release       # build\windows\x64\runner\Release
flutter build linux --release
flutter build apk --release
```

Pushing a tag such as `v1.2.0` makes GitHub Actions build `Reelshelf-windows.zip` and `Reelshelf-android.apk` and attach them to a release; the in-app update check reads those two names. You can also run it from the Actions tab.

## Anime tab and AniList

- The **Anime** tab holds titles TMDB lists as Animation with Japanese original language. Any title can be moved in or out with the "Count as anime" switch on its page. Press Settings > Refresh cached data once so the existing library gets flagged.
- **AniList (public profile, read only).** In Profile enter your AniList user name (your list must be public). No login or token is needed and nothing is written to AniList. The Anime tab shows your Watching, Plan to watch and Watched anime with covers, and your AniList progress is pulled into the watch status. The list refreshes every time the app opens.

## Episode names and wishlist search

Series pages show episode thumbnails and names from TMDB. "Change view" switches between list, grid and compact. "Rename files with episode names" renames files to `Title - S01E02 - Name.ext`. Adding to the wishlist searches as you type and suggests what is trending; both need a TMDB key in Settings.

## Marking things watched

Each title can be **To watch**, **Watching** or **Watched**. Hover a poster and use the pill at the bottom of the card (desktop), or use the menu on the tile (phone).

## Settings > Refresh cached data

Forgets every saved TMDB answer, looks up unmatched or under-review titles again, and re-downloads all posters. Matches you confirmed or typed by hand, and posters you picked by hand, are kept. Titles TMDB could not find are also retried automatically after 3 days.

## Test checklist

Put these files in a scanned folder (empty files are fine for the matching tests, but use one real video to test playback): `Dune.Part.Two.2024.1080p.WEBRip.x265.mkv`, `The.Bear.S02E05.720p.mp4`, `The.Bear.S02E06.720p.mp4`, and `Past_Lives_final_cut.mp4`.

- [ ] Scan finds all four files and groups the two Bear episodes into one series.
- [ ] Dune shows a poster and synopsis from TMDB, and The Bear shows an episode count.
- [ ] `Past_Lives_final_cut.mp4` appears under Needs review, and Pick with `Past Lives` fixes it.
- [ ] Add a wishlist entry for `Arrival (2016)`, then copy a file called `Arrival.2016.720p.mkv` into the folder and scan: the entry turns In library without being touched.
- [ ] Turn on Offline mode, restart the app: the library, posters and synopses still show.
- [ ] Delete one file from disk and scan: it leaves the library.
- [ ] Play opens VLC on Windows and Linux. With VLC uninstalled, the player picker appears.
- [ ] Resize the desktop window below 800 px: the side rail becomes a bottom bar.
- [ ] Change a poster with each of the four actions, restart the app, then Reset.
- [ ] Rename `The Bear` to `Bear Test`: both episodes move to the new name and keep S02E05 and S02E06, watched ticks stay, and the poster follows.
- [ ] Open Settings > Setup checklist: every row ticks as you finish it.

## Known limits

| Limit | Why |
| --- | --- |
| No resume position | VLC does not report playback progress back to the app |
| Pick re-matches one file, not a whole series | Each file is matched on its own |
| Everything is per device | There is no sync; each install keeps its own library, wishlist and watched list |
