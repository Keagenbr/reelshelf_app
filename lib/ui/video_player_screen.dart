// The in-app video player (Windows only), built on media_kit (the mpv player).
//
// What it does for the library:
//  - when playback starts, the file is marked "Watching"
//  - when a file is (almost) finished, it is marked "Watched"
//  - several files (the next episodes) play one after the other as a playlist
// If the file cannot be opened, the screen closes with `false` so the caller can fall back to VLC.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'video_controls.dart';

/// Set to true in main() once the player library started correctly. While it is false
/// (not Windows, or the native library failed to load) the app uses VLC instead.
bool inAppPlayerReady = false;

/// Share of the file that must have played before it counts as watched.
const _watchedFraction = 0.9;

class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({super.key, required this.items, this.startIndex = 0});

  /// The files to play, in order. The first one starts straight away.
  final List<LibraryItem> items;

  /// Which file of [items] starts playing (earlier ones stay in the playlist).
  final int startIndex;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final Player _player;
  late final VideoController _video;
  final _thumbs = ThumbnailMaker(); // hover previews on the seek bar
  Timer? _saveTimer; // saves the position now and then, for resuming
  late final AppState _app;
  final _subs = <StreamSubscription<dynamic>>[];

  late int _index = widget.startIndex.clamp(0, widget.items.length - 1); // which file of the playlist is playing
  bool _started = false; // playback has really begun at least once
  bool _closed = false; // the screen has already been popped
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final _watched = <int>{}; // playlist positions already marked watched

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _player = Player();
    _video = VideoController(_player);

    // The player reports which file of the playlist is current.
    _subs.add(_player.stream.playlist.listen((list) {
      if (list.index == _index) return;
      _closeOutCurrent(); // the file we just left may have finished
      _index = list.index.clamp(0, widget.items.length - 1);
      _position = Duration.zero;
      _duration = Duration.zero;
      if (_started) _app.markStarted(widget.items[_index]);
    }));

    _subs.add(_player.stream.duration.listen((d) => _duration = d));

    _subs.add(_player.stream.position.listen((p) {
      _position = p;
      // Almost at the end counts as watched (credits do not have to be sat through).
      if (_duration.inSeconds > 0 &&
          p.inMilliseconds >= _duration.inMilliseconds * _watchedFraction) {
        _markWatched(_index);
      }
    }));

    // First time it plays: the file is now "Watching".
    _subs.add(_player.stream.playing.listen((playing) {
      if (playing && !_started) {
        _started = true;
        _app.markStarted(widget.items[_index]);
      }
    }));

    // The last file ended.
    _subs.add(_player.stream.completed.listen((done) {
      if (done) _markWatched(_index);
    }));

    // An error before anything played means this player cannot handle the file.
    _subs.add(_player.stream.error.listen((message) {
      if (!_started) _close(false);
    }));

    // Remember where we are every 5 seconds so the file can be resumed later.
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _saveResume());
    _player.setVolume(_app.settings.playerVolume); // the volume used last time
    _open();
  }

  /// Stores the playback position of the current file (cleared once it is watched).
  void _saveResume() {
    if (!_started || _index >= widget.items.length) return;
    final path = widget.items[_index].path;
    final nearEnd = _duration.inSeconds > 0 &&
        _position.inMilliseconds >= _duration.inMilliseconds * _watchedFraction;
    _app.settings.setResumeMs(path, nearEnd ? 0 : _position.inMilliseconds);
  }

  Future<void> _open() async {
    try {
      await _player.open(
        Playlist([for (final i in widget.items) Media(i.path)], index: _index),
      );
      // Continue where the starting file was stopped last time (if it was at least 30 s in).
      final saved = _app.settings.resumeMs(widget.items[_index].path);
      if (saved >= 30000) {
        final total = await _player.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 8));
        if (saved < total.inMilliseconds * _watchedFraction) {
          await _player.seek(Duration(milliseconds: saved));
        }
      }
    } catch (_) {
      _close(false);
    }
  }

  /// Marks one file of the playlist as watched (once).
  void _markWatched(int i) {
    if (i < 0 || i >= widget.items.length || !_watched.add(i)) return;
    _app.setWatched(widget.items[i], true);
  }

  /// Called when moving on to another file: the one we leave counts as watched if it was nearly done.
  void _closeOutCurrent() {
    if (_duration.inSeconds > 0 &&
        _position.inMilliseconds >= _duration.inMilliseconds * _watchedFraction) {
      _markWatched(_index);
    }
  }

  void _close(bool ok) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(ok);
  }

  @override
  void dispose() {
    _saveResume();
    _saveTimer?.cancel();
    _thumbs.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose(); // frees the native player
    super.dispose();
  }

  /// Name shown in the top bar (episodes show season and episode).
  String _title() {
    final item = widget.items[_index.clamp(0, widget.items.length - 1)];
    return item.kind == MediaKind.episode
        ? '${item.title}  S${item.season} E${item.episode}'
        : item.title;
  }

  /// Name of one playlist entry, for the playlist list and the "Play next" card.
  String _labelOf(int i) {
    final item = widget.items[i];
    if (item.kind == MediaKind.episode) return '${item.title}  S${item.season} E${item.episode}';
    return item.year == null ? item.title : '${item.title} (${item.year})';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Video(
        controller: _video,
        // We draw our own controls (seek bar with previews, double-click, keys, menus ...).
        controls: (state) => VideoControls(
          player: _player,
          thumbs: _thumbs,
          settings: _app.settings,
          title: _title,
          currentPath: () => widget.items[_index.clamp(0, widget.items.length - 1)].path,
          onBack: () => _close(true),
          playlistLength: widget.items.length,
          labels: [for (var i = 0; i < widget.items.length; i++) _labelOf(i)],
          currentIndex: () => _index,
          watchedAt: (i) => widget.items[i].watched || _watched.contains(i),
        ),
      ),
    );
  }
}
