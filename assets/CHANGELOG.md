# Reelshelf changelog
# One section per version, newest first: "## <version> - <date>" then "- " lines.
# The app shows the newest section once after each update, and the release notes on GitHub use it too.
# Under a version, "### Windows" and "### Phone" list the changes for each app. The Windows app and Linux
# show the Windows list; the Android app shows the Phone list. Bullets with no "###" heading apply to every app.

## 4.2.0-beta.1 - 2027-01-02
### Phone
- Beta: the in-app video player now works on Android. Files play inside the app, with resume and watched tracking. Settings > Playback chooses between the in-app player and the phone's video player.
- Beta limits: no mini-player, intro, recap and credits markers, chapters, or next-episode card on Android yet. Autoplay settings are Windows-only for now.

## 4.1.6 - 2027-01-02
### Windows
- Autoplay settings (Settings > Playback): "Autoplay next episode" and "Autoplay when an episode opens". With the next-episode setting off, an episode pauses just before its end and an info card offers the next one.
- The mini-player reliably closes the full-size screen, even when a menu or dialog is open.
- Intro, recap and credits show as coloured bands on the seek bar.
- Chapters: when a video is scanned, its chapters are read from the file (MKV, WebM, MP4 and MOV) and kept on this device. Intro, recap and credits markers use them first. Only new or changed files are read again, and chapters are not synced.
- No VLC needed: "Default video player" opens files in the program your system uses for videos.
- Setup checklist: no VLC step, and its Settings entry goes away once every step is done.
- Tapping anywhere on an episode row plays it.
- Sync only sends and fetches what changed: your changes go up, and the server returns only what changed since your last sync.
- Friends: a friend who is not connected to you, or not sharing, sees "not sharing".
### Phone
- Sync only sends and fetches what changed: your changes go up, and the server returns only what changed since your last sync.
- Tapping anywhere on an episode row plays it.
- Setup checklist: its Settings entry goes away once every step is done.
- Downloads: a "Saver" option in Download settings updates your other devices once a minute instead of every 10 seconds.
- Friends: a friend who is not connected to you, or not sharing, sees "not sharing".

## 4.1.5 - 2026-12-31
- New "Re-watch" watch status for titles you are watching again. They show in Continue Watching, and a series starts again at the first episode.
- Downloads: tap a download, or choose "Info" in its menu, to open Download info.
- Paused downloads no longer show a moving progress bar.
- Windows and Linux: a new Downloads tab shows what your phone is downloading.
- Scan: "Accept all" accepts and renames every file waiting for review.
- Fixed accepted matches returning to "Needs review" the next time the app opened.
- Friends: anyone who joins with your invite code is now your friend automatically.

## 4.1.4 - 2026-12-30
- Wishlist: Windows and Linux rows have a "Remove from wishlist" button; phones and tablets show a "Swipe to remove" hint on every row.
- TheIntroDB: Settings has a "Test connection" button that says plainly whether the service and your key work. Lookups retry once when the server is busy or the connection drops, and a refused key falls back to reading without it.
- Fixed an error ("[Player] has been disposed") when a click on the video was handled just after the player closed.
- Fixed highlighted playlist and episode rows hiding their tap effect.

## 4.1.2 - 2026-12-30
- Video player (Windows): a single click plays or pauses, a double click toggles fullscreen.
- Video player: a "Play next" card shows for 20 seconds as the credits begin.
- Video player: "View playlist" lists every episode of the series, or every film of the collection, and jumps to the one you pick. Playing any episode now queues the whole series.
- Video player: a mini-player button (or the I key) shrinks the video into a small floating window that you can drag around while you browse the library. Expand returns to full screen.
- The playlist popup now shows thumbnails (episode pictures or posters) in the same layout as the series sheet, grouped by season, and opens at the item playing now.
- "Play next" now finds the credits by itself when the file has a Credits/Outro/Ending chapter, and shows the card as they begin. The fixed 10 and 5 minute timers are gone.
- New "Skip intro" (and "Skip recap") button, using chapters in the file or TheIntroDB, a community timestamp database. The credits time for "Play next" also comes from TheIntroDB. Settings has a switch and an optional API key (not needed for reading).
- Mini-player: one click opens the full player, and the mini window no longer stays on screen after it opens.
- Series: seasons that are not in your library are listed with "Wishlist" and "Download" buttons.
- Title settings: "Count as anime" and "Hide from friends" show a ticked or empty box, and there is a new "Delete file" (remove from library, or delete from the device).
- Downloads: the download screen now follows the design (progress ring, speeds, time left, Pause and Cancel). Wishlist rows have pause/resume and cancel buttons and the new row style.

## 4.1.1 - 2026-12-30
- Extras (featurettes, deleted scenes ...) are listed under their title on every device, in an "Extras" dropdown, and no longer show up as separate tiles on Android or the web.
- Series now show one dropdown per season. The season with your earliest unwatched episode opens first, and that episode is highlighted.
- Fixed the Windows start-up error "duplicate column name: content_name".
- Android releases are signed with one permanent key, so updates install over the previous version.

## 4.0.2 - 2026-12-29
- Fixed the Windows start-up error "duplicate column name: content_name" when the library database was upgraded.
- Android releases are now signed with one permanent key, so updates install over the previous version.
- If the library cannot be opened at start-up, a message with Try again is shown instead of a spinner that never ends.
- Films that are still downloading no longer show up in your library or "Continue watching". They appear there once they finish.
- Wishlist: a title that is downloading is marked "Downloading" with live progress, and it leaves the wishlist when the download finishes.
- The wishlist "view more" sheet shows the download status, and the "Your sites" list is gone.
- Movie series: the sheet now lists every film in the series, with Wishlist, Download and link-a-file buttons for the ones you do not have yet.
- The download notification lists every active download when you pull it down.
- Wishlist: titles that arrived through the app's downloader leave the wishlist; titles you already had move to a separate "On this device" section.
- Info popup: new "Play now" button.
- Details page: Rename sits next to Play when the file name does not follow the TMDB name, and Rename, Thumbnail, Count as anime and Hide from friends are grouped in a Settings menu.
- Movie series: films stored in the same folder (a "... Collection" folder, or films whose names start the same) now form a series first; TMDB fills in the rest. The series popup shows a watch-status icon on each film and the whole row opens the film.
- Details page: the Settings section is now a gear menu at the top right.
- Bonus videos in "Featurettes", "Extras", "Deleted Scenes" and similar folders now belong to the title next to them (for example Loki) and are listed under Extras on its page, instead of showing as separate films.
- Series page: choose a season (or all seasons) and flip the episode order between oldest and newest first.
- A download that is still waiting (for example for Wi-Fi) no longer shows in the library.

## 4.0.1 - 2026-12-29
- New Windows installer (Reelshelf-setup.exe). Updates now install themselves in one click.
- Crash reports: Settings has a new "Crash reports" screen. Copy a report, or send it to your own server.
- Fixed the Android crash that closed the app a few seconds after starting a download.
- Fixed errors that flashed on every start while the app was loading.
- Fixed a crash when opening a magnet link from the browser.
- Collections: a film that is in your library now shows "In your library" even if it was matched wrongly. Tap the link icon next to a film to point one of your files at it.
- You now get an "Update available" popup, and a "What's new" popup after updating.
- New public welcome page on your server (/welcome) with a demo, sign in and a self-hosting guide.

## 4.0.0 - 2026-12-01
- Android download manager with limits, schedule and Wi-Fi only.
- Modern Download settings page and a shortcut in Settings.
- Continue watching and watch status sync between your devices.
