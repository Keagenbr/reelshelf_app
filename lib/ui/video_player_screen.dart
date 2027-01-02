// The in-app video player screen (Windows only), built on media_kit (the mpv player).
//
// What it does for the library:
//  - when playback starts, the file is marked "Watching"
//  - when a file is (almost) finished, it is marked "Watched"
//  - several files (a series or film collection) play one after the other as a playlist
// The playing itself is done by a PlaybackSession, so the video can carry on in the floating
// mini-player when this screen is closed with the mini-player button.
// If the file cannot be opened, the screen closes with `false` so the caller can fall back to the default player.

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_session.dart';
import 'video_controls.dart';

/// Set to true in main() once the player library started correctly. While it is false
/// (not Windows, or the native library failed to load) the app uses the default player instead.
bool inAppPlayerReady = false;

class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({super.key, required this.session});

  /// The video to show. A new session starts playing; one coming back from the mini-player carries on.
  final PlaybackSession session;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  PlaybackSession get _s => widget.session;
  bool _closed = false; // the screen has already been popped

  @override
  void initState() {
    super.initState();
    // Back from the mini-player (or a fresh start). Changing it while the tree is being built is not allowed
    // (the mini-player listens to it), so it is done right after this frame as well.
    if (_s.mini.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _s.mini.value = false;
      });
    }
    if (!_s.opened) {
      _s.onFailed = () => _close(false);
      _s.open();
    } else {
      _s.onFailed = null; // already playing: errors no longer mean "use another player"
    }
  }

  void _close(bool ok) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(ok);
  }

  /// Shrinks the video into the floating mini-player and returns to the app.
  void _toMini() {
    _s.mini.value = true; // set first, so dispose() below keeps the session alive
    if (_closed || !mounted) return;
    _closed = true;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route == null) return;
    if (route.isCurrent) {
      navigator.pop(true); // the usual case: a normal close with its animation
    } else {
      // Something sits on top of this screen (a menu or dialog), so a plain pop() would close that
      // instead and leave the full-size screen behind the mini-player. Remove this route directly.
      navigator.removeRoute(route);
    }
  }

  @override
  void dispose() {
    // Closing the screen any other way (back button, Esc, system back) ends the video.
    if (!_s.mini.value) closeSession(_s);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Video(
        controller: _s.video,
        // We draw our own controls (seek bar with previews, click, double-click, keys, menus ...).
        controls: (state) => VideoControls(
          player: _s.player,
          thumbs: _s.thumbs,
          settings: _s.app.settings,
          title: _s.title,
          currentPath: () => _s.current.path,
          onBack: () => _close(true),
          onMini: _toMini,
          playlistLength: _s.items.length,
          items: _s.items,
          labels: [for (var i = 0; i < _s.items.length; i++) _s.labelOf(i)],
          currentIndex: () => _s.index,
          watchedAt: _s.watchedAt,
          // TheIntroDB lookup for the entry at that index (intro / recap / credits times).
          loadSegments: (i, ms) => _s.app.segmentsFor(_s.items[i], durationMs: ms),
          // Chapters saved when the file was scanned (kept on this device only).
          loadChapters: (path) => _s.app.db.chaptersFor(path),
        ),
      ),
    );
  }
}
