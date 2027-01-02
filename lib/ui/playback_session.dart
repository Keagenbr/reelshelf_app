// One running video: the mpv player plus everything the app does around it (marking files Watching /
// Watched, saving the resume position, the playlist position, hover thumbnails).
//
// It lives outside the player SCREEN so the video can keep playing when the screen is closed into the
// floating mini-player. Exactly one session is active at a time ([activeSession]).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'video_controls.dart';

/// Share of the file that must have played before it counts as watched.
const watchedFraction = 0.9;

/// The video that is playing (full screen or mini), or null.
final ValueNotifier<PlaybackSession?> activeSession = ValueNotifier(null);

/// Makes [next] the active session and disposes the previous one (after the frame, so no widget still
/// draws from a disposed player).
void replaceSession(PlaybackSession? next) {
  final old = activeSession.value;
  activeSession.value = next;
  if (old != null && !identical(old, next)) {
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }
}

/// Ends [session]: it stops playing and the mini-player goes away.
void closeSession(PlaybackSession session) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (identical(activeSession.value, session)) activeSession.value = null;
    session.dispose();
  });
}

class PlaybackSession {
  PlaybackSession(this.app, this.items, int startIndex)
      : index = startIndex.clamp(0, items.length - 1);

  final AppState app;

  /// The playlist, in order.
  final List<LibraryItem> items;

  final Player player = Player();
  late final VideoController video = VideoController(player);
  final ThumbnailMaker thumbs = ThumbnailMaker(); // hover previews on the seek bar

  /// True while the video is shown in the floating mini-player instead of the full screen.
  final ValueNotifier<bool> mini = ValueNotifier(false);

  /// Called when the file could not be opened before anything played (the caller falls back to the default player).
  VoidCallback? onFailed;

  int index; // which file of the playlist is playing
  bool opened = false; // open() has been called
  bool started = false; // playback has really begun at least once
  bool disposed = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final _watched = <int>{}; // playlist positions already marked watched
  final _subs = <StreamSubscription<dynamic>>[];
  Timer? _saveTimer;

  /// Starts playing. Safe to call once.
  void open() {
    if (opened) return;
    opened = true;

    // The player reports which file of the playlist is current.
    _subs.add(player.stream.playlist.listen((list) {
      if (list.index == index) return;
      // Did the file we just left run to its end? Then the move was autoplay, not the person's choice.
      final endedByItself = _duration.inSeconds > 0 && _position >= _duration - const Duration(seconds: 1);
      _closeOutCurrent(); // the file we just left may have finished
      index = list.index.clamp(0, items.length - 1);
      _position = Duration.zero;
      _duration = Duration.zero;
      if (started) app.markStarted(items[index]);
      // Autoplay to the next episode is switched off: stay on its first frame until the person presses play.
      if (endedByItself && !app.settings.autoplayNext) player.pause();
    }));
    _subs.add(player.stream.duration.listen((d) => _duration = d));
    _subs.add(player.stream.position.listen((p) {
      _position = p;
      // Almost at the end counts as watched (credits do not have to be sat through).
      if (_duration.inSeconds > 0 && p.inMilliseconds >= _duration.inMilliseconds * watchedFraction) {
        _markWatched(index);
      }
    }));
    // First time it plays: the file is now "Watching".
    _subs.add(player.stream.playing.listen((playing) {
      if (playing && !started) {
        started = true;
        app.markStarted(items[index]);
      }
    }));
    // The last file ended.
    _subs.add(player.stream.completed.listen((done) {
      if (done) _markWatched(index);
    }));
    // An error before anything played means this player cannot handle the file.
    _subs.add(player.stream.error.listen((message) {
      if (!started) onFailed?.call();
    }));

    // Remember where we are every 5 seconds so the file can be resumed later.
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveResume());
    player.setVolume(app.settings.playerVolume); // the volume used last time
    _open();
  }

  Future<void> _open() async {
    try {
      await player.open(Playlist([for (final i in items) Media(i.path)], index: index), play: app.settings.autoplayOpen);
      // Continue where the starting file was stopped last time (if it was at least 30 s in).
      final saved = app.settings.resumeMs(items[index].path);
      if (saved >= 30000) {
        final total = await player.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 8));
        if (saved < total.inMilliseconds * watchedFraction) {
          await player.seek(Duration(milliseconds: saved));
        }
      }
    } catch (_) {
      if (!started) onFailed?.call();
    }
  }

  /// Stores the playback position of the current file (cleared once it is watched).
  void _saveResume() {
    if (!started || index >= items.length) return;
    final nearEnd = _duration.inSeconds > 0 &&
        _position.inMilliseconds >= _duration.inMilliseconds * watchedFraction;
    app.settings.setResumeMs(items[index].path, nearEnd ? 0 : _position.inMilliseconds);
  }

  /// Marks one file of the playlist as watched (once).
  void _markWatched(int i) {
    if (i < 0 || i >= items.length || !_watched.add(i)) return;
    app.setWatched(items[i], true);
  }

  /// Called when moving on to another file: the one we leave counts as watched if it was nearly done.
  void _closeOutCurrent() {
    if (_duration.inSeconds > 0 && _position.inMilliseconds >= _duration.inMilliseconds * watchedFraction) {
      _markWatched(index);
    }
  }

  /// Whether playlist entry [i] is watched (already, or during this session).
  bool watchedAt(int i) => items[i].watched || _watched.contains(i);

  /// Name of one playlist entry, for the "Play next" card and the playlist.
  String labelOf(int i) {
    final item = items[i];
    if (item.kind == MediaKind.episode) return '${item.title}  S${item.season} E${item.episode}';
    return item.year == null ? item.title : '${item.title} (${item.year})';
  }

  /// Name of the file playing now.
  String title() => labelOf(index.clamp(0, items.length - 1));

  /// The file playing now.
  LibraryItem get current => items[index.clamp(0, items.length - 1)];

  /// Stops playback and frees the native player. Safe to call twice.
  void dispose() {
    if (disposed) return;
    disposed = true;
    _saveResume();
    _saveTimer?.cancel();
    thumbs.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    mini.dispose();
    player.dispose(); // frees the native player
  }
}
