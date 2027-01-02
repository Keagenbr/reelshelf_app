// The controls drawn on top of the in-app video player (Windows).
//
//  - seek bar with a preview thumbnail and time while you hover it, and click or drag to seek
//  - click the picture to pause / play, double-click for fullscreen, mouse wheel for volume
//  - mini-player button (I): the video keeps playing in a small floating window inside the app
//  - play/pause, previous/next file, volume, time (click to show time left), speed, audio and
//    subtitle tracks, fullscreen
//  - controls and mouse pointer hide after a few seconds without movement
//  - keys: Space or K play/pause, Left/Right or J/L jump 10 s (Shift: 60 s), Up/Down volume,
//          M mute, F fullscreen, Esc leave fullscreen or go back, N / P next / previous file,
//          0 to 9 jump to that tenth of the video

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/models.dart';
import '../services/chapter_reader.dart';
import '../services/segment_service.dart';
import '../services/settings_store.dart';
import 'playlist_sheet.dart';

/// Makes the small preview pictures for the seek bar. It uses a second, silent player that is
/// moved to the hovered time and photographed. Any failure just means "no picture".
class ThumbnailMaker {
  Player? _player;
  VideoController? _controller; // the player needs a video output for screenshots to work
  String? _path;
  final _cache = <int, Uint8List>{}; // 5 second steps -> picture
  final image = ValueNotifier<Uint8List?>(null); // the picture for the latest hover
  Timer? _debounce;
  int _wanted = 0;
  bool _busy = false;
  bool _broken = false;
  bool _disposed = false;

  static const _step = 5; // seconds per picture

  /// Points the maker at a file (a new player is made only when the file changes).
  Future<void> use(String path) async {
    if (_broken || _disposed || path == _path) return;
    _path = path;
    _cache.clear();
    image.value = null;
    try {
      await _player?.dispose();
      final p = Player();
      _player = p;
      _controller = VideoController(p);
      await p.setVolume(0);
      await p.open(Media(path), play: false);
      // Wait until the length is known, so seeking works.
      await p.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      _broken = true;
    }
  }

  /// Asks for the picture at [at]; the result appears in [image].
  void request(Duration at) {
    if (_broken || _disposed) return;
    _wanted = at.inSeconds ~/ _step;
    final hit = _cache[_wanted];
    if (hit != null) {
      image.value = hit;
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 120), _grab);
  }

  Future<void> _grab() async {
    final p = _player;
    if (_busy || p == null || _broken || _disposed) return;
    _busy = true;
    try {
      while (!_disposed) {
        final bucket = _wanted;
        var bytes = _cache[bucket];
        if (bytes == null) {
          await p.seek(Duration(seconds: bucket * _step));
          await Future<void>.delayed(const Duration(milliseconds: 220)); // let the frame decode
          bytes = await p.screenshot();
          if (bytes != null) {
            _cache[bucket] = bytes;
            if (_cache.length > 80) _cache.remove(_cache.keys.first);
          }
        }
        if (bucket == _wanted) {
          image.value = bytes;
          break;
        }
      }
    } catch (_) {
      _broken = true;
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _player?.dispose();
    image.dispose();
  }
}

/// Formats a time as 1:02:03 (long videos) or 02:03 (short ones).
String formatClock(Duration d) {
  if (d.isNegative) d = Duration.zero;
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

// Android beta is the core player only: no mini-player, skip and credits markers, chapters or next-episode card yet.
bool get _fullPlayer => !Platform.isAndroid;

class VideoControls extends StatefulWidget {
  const VideoControls({
    super.key,
    required this.player,
    required this.thumbs,
    required this.settings,
    required this.title,
    required this.currentPath,
    required this.onBack,
    required this.onMini,
    required this.playlistLength,
    required this.items,
    required this.labels,
    required this.currentIndex,
    required this.watchedAt,
    required this.loadSegments,
    required this.loadChapters,
  });

  // The chapters saved when the file was scanned (null when none are saved for it).
  final Future<List<Chapter>?> Function(String path) loadChapters;
  final Player player;
  final ThumbnailMaker thumbs;
  final SettingsStore settings;
  final String Function() title; // the file name shown in the top bar
  final String Function() currentPath; // the file playing now (for thumbnails)
  final VoidCallback onBack;
  final VoidCallback onMini; // shrink into the floating mini-player
  final int playlistLength;
  final List<LibraryItem> items; // the playlist files (for the playlist popup)
  final List<String> labels; // one name per playlist entry
  final int Function() currentIndex; // the entry playing now
  final bool Function(int) watchedAt; // is that entry already watched?
  // Asks TheIntroDB about the entry at an index (second argument: file length in ms).
  final Future<Segments?> Function(int index, int durationMs) loadSegments;

  @override
  State<VideoControls> createState() => _VideoControlsState();
}

class _VideoControlsState extends State<VideoControls> {
  Player get _p => widget.player;

  bool _visible = true;
  Timer? _hideTimer;
  String? _toast; // short message in the middle ("+10 s", "Volume 70%")
  Timer? _toastTimer;
  double _lastVolume = 100; // to come back to after un-muting
  late bool _remaining = widget.settings.timeRemaining;
  bool _nextCard = false; // the "Play next" card is showing
  bool _nextAtEnd = false; // the card is offering the next episode because autoplay is off (paused just before the end)
  StreamSubscription<Duration>? _posSub;

  @override
  void initState() {
    super.initState();
    _posSub = _p.stream.position.listen(_checkNextCard);
  }

  // ---- Credits, intro and recap detection ----
  // Two sources, read once per file:
  //  1. Chapter markers saved when the file was scanned (names like "Credits", "Outro", "Intro", "Recap"),
  //     or read from the player when nothing is saved.
  //  2. TheIntroDB timestamps (community database), used where the file has no matching chapter.
  Duration? _creditsAt; // where the credits start in the current file, or null when unknown
  final List<(Duration, Duration, String)> _skips = []; // (from, to, label) for intro and recap
  int _chaptersFor = -1; // the playlist entry the markers were read for
  bool _skipShown = false; // the Skip button is showing
  String _skipLabel = 'Skip intro';
  Duration _skipTo = Duration.zero;

  static final _creditsName = RegExp(r'credit|outro|ending|end roll|closing', caseSensitive: false);
  static final _introName = RegExp(r'^\s*(intro|opening|op|title)\b', caseSensitive: false);
  static final _recapName = RegExp(r'recap|previously', caseSensitive: false);

  Future<void> _readMarkers(int forIndex, Duration total) async {
    _chaptersFor = forIndex;
    _creditsAt = null;
    _skips.clear();
    if (_skipShown && mounted) setState(() => _skipShown = false);

    // 1. Chapters saved when the file was scanned (kept on this device). Without them, ask the player.
    List<Chapter>? saved;
    try {
      saved = await widget.loadChapters(widget.items[forIndex].path);
    } catch (_) {}
    if (_chaptersFor != forIndex) return; // the player moved on to another file meanwhile
    if (saved != null && saved.isNotEmpty) {
      _applyChapters([for (final c in saved) (c.ms, c.title)], total);
    } else {
      try {
        // mpv gives the chapter list as JSON text: [{"title": "...", "time": 12.5}, ...]
        final raw = await (_p.platform as dynamic).getProperty('chapter-list') as String;
        final list = (jsonDecode(raw) as List).cast<Map>();
        final parsed = <(int, String)>[];
        for (final m in list) {
          final time = (m['time'] as num?)?.toDouble();
          if (time == null) continue; // a chapter without a start time cannot be used
          parsed.add(((time * 1000).round(), '${m['title'] ?? ''}'));
        }
        if (_chaptersFor == forIndex) _applyChapters(parsed, total);
      } catch (_) {
        // no chapters, or this player cannot say: TheIntroDB is the other source
      }
    }
    if (mounted) setState(() {}); // the chapter markers can be drawn now

    // 2. TheIntroDB (only fills in what the chapters did not give).
    try {
      final seg = await widget.loadSegments(forIndex, total.inMilliseconds);
      if (seg == null || _chaptersFor != forIndex || !mounted) return;
      if (_creditsAt == null) {
        for (final c in seg.credits) {
          final st = c.startMs ?? 0;
          if (st > total.inMilliseconds * 0.5) {
            _creditsAt = Duration(milliseconds: st);
            break;
          }
        }
      }
      void addSkips(List<Seg> segs, String label) {
        for (final x in segs) {
          final end = x.endMs;
          if (end == null) continue; // an open end cannot be skipped to
          _skips.add((Duration(milliseconds: x.startMs ?? 0), Duration(milliseconds: end), label));
        }
      }

      // Only add database stretches that do not overlap one already found in the chapters.
      final have = List.of(_skips);
      final before = _skips.length;
      addSkips(seg.recap, 'Skip recap');
      addSkips(seg.intro, 'Skip intro');
      for (var i = _skips.length - 1; i >= before; i--) {
        final n = _skips[i];
        if (have.any((h) => h.$1 < n.$2 && n.$1 < h.$2)) _skips.removeAt(i);
      }
    } catch (_) {}
    if (mounted) setState(() {}); // the database markers too
  }

  // Sets the credits time and the intro / recap stretches from a chapter list of (start in ms, name).
  void _applyChapters(List<(int, String)> list, Duration total) {
    for (var i = 0; i < list.length; i++) {
      final title = list[i].$2;
      final at = Duration(milliseconds: list[i].$1);
      // A credits chapter only counts in the second half (a "Previously on ..." is not the credits).
      if (_creditsName.hasMatch(title) && at.inMilliseconds > total.inMilliseconds * 0.5) {
        _creditsAt ??= at;
      }
      // Intro / recap chapters in the first half end where the next chapter starts.
      final isIntro = _introName.hasMatch(title);
      final isRecap = _recapName.hasMatch(title);
      if ((isIntro || isRecap) && at.inMilliseconds < total.inMilliseconds * 0.5 && i + 1 < list.length) {
        _skips.add((at, Duration(milliseconds: list[i + 1].$1), isRecap ? 'Skip recap' : 'Skip intro'));
      }
    }
  }

  // Runs on every position update:
  //  - "Skip intro / recap" button while inside such a stretch (first 3 s of the stretch onward, until it ends).
  //  - "Play next" card for 20 s from the start of the credits, when there is a next file.
  // With no chapter and no database entry there is no credits time, so no card shows.
  void _checkNextCard(Duration pos) {
    if (!_fullPlayer) return; // Android beta: no skip buttons, markers or next-episode card yet
    final total = _p.state.duration;
    final index = widget.currentIndex();
    final hasNext = index < widget.playlistLength - 1;
    if (total > Duration.zero && _chaptersFor != index) _readMarkers(index, total);

    // Skip button
    var skipShown = false;
    for (final k in _skips) {
      if (pos >= k.$1 && pos < k.$2 - const Duration(seconds: 2)) {
        skipShown = true;
        _skipLabel = k.$3;
        _skipTo = k.$2;
        break;
      }
    }

    // Play next card
    var show = false;
    final credits = _creditsAt;
    if (hasNext && credits != null && total > Duration.zero && pos > const Duration(seconds: 30)) {
      show = pos >= credits && pos < credits + const Duration(seconds: 20);
    }
    // Autoplay to the next episode is off: stop just before the end and offer the next one in the card,
    // so the next episode never starts by itself.
    final endingSoon = !widget.settings.autoplayNext &&
        hasNext &&
        total > Duration.zero &&
        pos >= total - const Duration(milliseconds: 1500);
    if (endingSoon) {
      show = true;
      if (_p.state.playing) _p.pause();
    }
    if ((show != _nextCard || skipShown != _skipShown || endingSoon != _nextAtEnd) && mounted) {
      setState(() {
        _nextCard = show;
        _nextAtEnd = endingSoon;
        _skipShown = skipShown;
      });
    }
  }

  // Opens the playlist popup (thumbnails, same layout as the series sheet); tap one to jump to it.
  Future<void> _showPlaylist() async {
    final current = widget.currentIndex();
    final picked = await showPlaylistSheet(
      context,
      items: widget.items,
      current: current,
      watchedAt: widget.watchedAt,
    );
    if (picked != null && picked != current) {
      await _p.jump(picked);
      _wake();
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _hideTimer?.cancel();
    _toastTimer?.cancel();
    super.dispose();
  }

  // ---- showing and hiding ----

  void _wake() {
    if (!_visible) setState(() => _visible = true);
    _hideTimer?.cancel();
    // Only hide while playing; a paused video keeps its controls.
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _p.state.playing) setState(() => _visible = false);
    });
  }

  void _say(String text) {
    setState(() => _toast = text);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  // ---- actions ----

  void _playPause() {
    // A single click is only delivered after the double-click wait, so the player may be gone by then
    // (the screen was closed in between). Ignore it instead of touching a disposed player.
    if (!mounted) return;
    try {
      _p.playOrPause();
    } catch (_) {
      return; // "[Player] has been disposed"
    }
    _wake();
  }

  void _jump(Duration by) {
    final total = _p.state.duration;
    var to = _p.state.position + by;
    if (to < Duration.zero) to = Duration.zero;
    if (total > Duration.zero && to > total) to = total;
    _p.seek(to);
    _say('${by.isNegative ? '-' : '+'}${by.inSeconds.abs()} s');
    _wake();
  }

  void _setVolume(double v) {
    v = v.clamp(0, 100).toDouble();
    _p.setVolume(v);
    widget.settings.playerVolume = v;
    if (v > 0) _lastVolume = v;
  }

  void _volumeBy(double delta) {
    _setVolume(_p.state.volume + delta);
    _say('Volume ${_p.state.volume.round()}%');
    _wake();
  }

  void _toggleMute() {
    if (_p.state.volume > 0) {
      _lastVolume = _p.state.volume;
      _setVolume(0);
      _say('Muted');
    } else {
      _setVolume(_lastVolume > 0 ? _lastVolume : 100);
      _say('Volume ${_p.state.volume.round()}%');
    }
    _wake();
  }

  Future<void> _fullscreen() async {
    await toggleFullscreen(context);
    _wake();
  }

  Future<void> _back() async {
    // Leave fullscreen first, otherwise only the fullscreen page would close.
    if (isFullscreen(context)) await exitFullscreen(context);
    widget.onBack();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final big = Duration(seconds: shift ? 60 : 10);

    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      if (event is KeyDownEvent) _playPause();
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyJ) {
      _jump(-big);
    } else if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.keyL) {
      _jump(big);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _volumeBy(5);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _volumeBy(-5);
    } else if (key == LogicalKeyboardKey.keyM) {
      if (event is KeyDownEvent) _toggleMute();
    } else if (key == LogicalKeyboardKey.keyF) {
      if (event is KeyDownEvent) _fullscreen();
    } else if (key == LogicalKeyboardKey.keyI) {
      if (event is KeyDownEvent && _fullPlayer) widget.onMini();
    } else if (key == LogicalKeyboardKey.keyN) {
      if (event is KeyDownEvent && widget.playlistLength > 1) _p.next();
    } else if (key == LogicalKeyboardKey.keyP) {
      if (event is KeyDownEvent && widget.playlistLength > 1) _p.previous();
    } else if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) {
        if (isFullscreen(context)) {
          exitFullscreen(context);
        } else {
          _back();
        }
      }
    } else if (event is KeyDownEvent && event.character != null && RegExp(r'^[0-9]$').hasMatch(event.character!)) {
      final tenth = int.parse(event.character!);
      final total = _p.state.duration;
      if (total > Duration.zero) {
        _p.seek(total * (tenth / 10));
        _say('${tenth * 10}%');
        _wake();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---- layout ----

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: _visible ? SystemMouseCursors.basic : SystemMouseCursors.none,
        onHover: (_) => _wake(),
        child: Listener(
          // Mouse wheel changes the volume.
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) _volumeBy(e.scrollDelta.dy < 0 ? 5 : -5);
          },
          child: Stack(
            children: [
              // The picture: a single click plays / pauses, a double click toggles fullscreen.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _playPause,
                  onDoubleTap: _fullscreen,
                  child: const SizedBox.expand(),
                ),
              ),
              // Waiting / buffering spinner.
              Positioned.fill(
                child: IgnorePointer(
                  child: StreamBuilder<bool>(
                    stream: _p.stream.buffering,
                    initialData: _p.state.buffering,
                    builder: (_, b) => Center(
                      child: (b.data ?? false)
                          ? const CircularProgressIndicator(color: Colors.white70)
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              // A pause icon in the middle while paused.
              Positioned.fill(
                child: IgnorePointer(
                  child: StreamBuilder<bool>(
                    stream: _p.stream.playing,
                    initialData: _p.state.playing,
                    builder: (_, pl) => AnimatedOpacity(
                      duration: const Duration(milliseconds: 150),
                      opacity: (pl.data ?? true) ? 0 : 1,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.all(18),
                          decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                          child: const Icon(Icons.pause_rounded, color: Colors.white, size: 44),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // "Skip intro" / "Skip recap" button (bottom left, see _checkNextCard).
              if (_skipShown)
                Positioned(
                  left: 20,
                  bottom: 120,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.fast_forward_rounded),
                    label: Text(_skipLabel),
                    onPressed: () {
                      // Jump to the end of the stretch and hide the button.
                      _p.seek(_skipTo);
                      setState(() => _skipShown = false);
                    },
                  ),
                ),
              // "Play next" card (see _checkNextCard for when it shows).
              if (_nextCard && widget.currentIndex() < widget.playlistLength - 1)
                Positioned(
                  right: 20,
                  bottom: 120,
                  child: Material(
                    color: const Color(0xE61B1E26),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_nextAtEnd ? 'Next episode' : 'Up next', style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                Text(
                                  widget.labels[widget.currentIndex() + 1],
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 14),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          FilledButton.icon(
                            icon: const Icon(Icons.skip_next_rounded),
                            label: const Text('Play next'),
                            onPressed: () {
                              setState(() {
                                _nextCard = false;
                                _nextAtEnd = false;
                              });
                              _p.next();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              // Short message ("+10 s", "Volume 70%").
              if (_toast != null)
                Positioned(
                  top: 90,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
                        child: Text(_toast!, style: const TextStyle(color: Colors.white, fontSize: 16)),
                      ),
                    ),
                  ),
                ),
              // Top bar: back and the file name.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _fade(
                  const [Colors.black87, Colors.transparent],
                  Alignment.topCenter,
                  Alignment.bottomCenter,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
                    child: Row(
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'Back (Esc)',
                          icon: const Icon(Icons.arrow_back),
                          onPressed: _back,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          // Rebuilt when the playlist moves to the next file.
                          child: StreamBuilder<Playlist>(
                            stream: _p.stream.playlist,
                            builder: (_, __) => Text(
                              widget.title(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 15),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Bottom bar: seek bar and buttons.
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: _fade(
                  const [Colors.transparent, Colors.black87],
                  Alignment.topCenter,
                  Alignment.bottomCenter,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 28, 12, 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SeekBar(
                          player: _p,
                          thumbs: widget.thumbs,
                          currentPath: widget.currentPath,
                          skips: _skips, // intro and recap stretches
                          creditsAt: _creditsAt, // where the credits start, if known
                        ),
                        _buttons(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Fades a bar in and out with the controls, and ignores the mouse while hidden.
  Widget _fade(List<Color> colors, Alignment begin, Alignment end, Widget child) {
    return IgnorePointer(
      ignoring: !_visible,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: _visible ? 1 : 0,
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: LinearGradient(begin: begin, end: end, colors: colors)),
          child: child,
        ),
      ),
    );
  }

  Widget _buttons() {
    return Row(
      children: [
        if (widget.playlistLength > 1)
          IconButton(
            tooltip: 'Previous (P)',
            icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
            onPressed: _p.previous,
          ),
        StreamBuilder<bool>(
          stream: _p.stream.playing,
          initialData: _p.state.playing,
          builder: (_, pl) => IconButton(
            tooltip: (pl.data ?? true) ? 'Pause (Space)' : 'Play (Space)',
            iconSize: 30,
            icon: Icon((pl.data ?? true) ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white),
            onPressed: _playPause,
          ),
        ),
        if (widget.playlistLength > 1)
          IconButton(
            tooltip: 'Next (N)',
            icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
            onPressed: _p.next,
          ),
        // Volume: speaker (click to mute) and a slider.
        StreamBuilder<double>(
          stream: _p.stream.volume,
          initialData: _p.state.volume,
          builder: (_, v) {
            final vol = v.data ?? 100;
            return Row(
              children: [
                IconButton(
                  tooltip: 'Mute (M)',
                  icon: Icon(
                    vol == 0 ? Icons.volume_off_rounded : (vol < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
                    color: Colors.white,
                  ),
                  onPressed: _toggleMute,
                ),
                SizedBox(
                  width: 90,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(value: vol.clamp(0, 100).toDouble(), min: 0, max: 100, onChanged: _setVolume),
                  ),
                ),
              ],
            );
          },
        ),
        _timeLabel(),
        const Spacer(),
        if (widget.playlistLength > 1)
          IconButton(
            tooltip: 'View playlist',
            icon: const Icon(Icons.queue_music_rounded, color: Colors.white),
            onPressed: _showPlaylist,
          ),
        if (_fullPlayer) IconButton(
          tooltip: 'Mini-player (I)',
          icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
          onPressed: widget.onMini,
        ),
        _speedMenu(),
        _tracksMenu(),
        IconButton(
          tooltip: 'Fullscreen (F)',
          icon: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 28),
          onPressed: _fullscreen,
        ),
      ],
    );
  }

  /// "elapsed / total". Click it to show the time left instead (with a minus), like VLC.
  Widget _timeLabel() {
    return StreamBuilder<Duration>(
      stream: _p.stream.position,
      initialData: _p.state.position,
      builder: (_, pos) => StreamBuilder<Duration>(
        stream: _p.stream.duration,
        initialData: _p.state.duration,
        builder: (_, dur) {
          final position = pos.data ?? Duration.zero;
          final total = dur.data ?? Duration.zero;
          final right = _remaining ? '-${formatClock(total - position)}' : formatClock(total);
          return Tooltip(
            message: 'Click to switch between total and remaining time',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _remaining = !_remaining);
                  widget.settings.timeRemaining = _remaining;
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(
                    '${formatClock(position)} / $right',
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _speedMenu() {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    return StreamBuilder<double>(
      stream: _p.stream.rate,
      initialData: _p.state.rate,
      builder: (_, r) {
        final rate = r.data ?? 1.0;
        return PopupMenuButton<double>(
          tooltip: 'Playback speed',
          color: const Color(0xFF1B1E26),
          onSelected: (v) {
            _p.setRate(v);
            _say('Speed ${v}x');
          },
          itemBuilder: (_) => [
            for (final s in speeds)
              CheckedPopupMenuItem<double>(
                value: s,
                checked: (rate - s).abs() < 0.01,
                child: Text(s == 1.0 ? 'Normal' : '${s}x'),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Text('${rate}x', style: const TextStyle(color: Colors.white, fontSize: 14)),
          ),
        );
      },
    );
  }

  /// Audio and subtitle choices, built from the tracks found in the file.
  Widget _tracksMenu() {
    return StreamBuilder<Tracks>(
      stream: _p.stream.tracks,
      initialData: _p.state.tracks,
      builder: (_, t) {
        final tracks = t.data ?? const Tracks();
        // "auto" and "no" are built-in pseudo tracks; only real ones are listed.
        final audio = tracks.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
        final subs = tracks.subtitle.where((s) => s.id != 'auto' && s.id != 'no').toList();
        if (audio.length < 2 && subs.isEmpty) return const SizedBox.shrink();

        String name(String? title, String? language, String id) {
          final parts = [if (title != null && title.isNotEmpty) title, if (language != null && language.isNotEmpty) language];
          return parts.isEmpty ? 'Track $id' : parts.join(' - ');
        }

        final selectedAudio = _p.state.track.audio.id;
        final selectedSub = _p.state.track.subtitle.id;
        return PopupMenuButton<Object>(
          tooltip: 'Audio and subtitles',
          color: const Color(0xFF1B1E26),
          icon: const Icon(Icons.subtitles_outlined, color: Colors.white),
          onSelected: (v) {
            if (v is AudioTrack) _p.setAudioTrack(v);
            if (v is SubtitleTrack) _p.setSubtitleTrack(v);
            _wake();
          },
          itemBuilder: (_) => [
            if (audio.length > 1) ...[
              const PopupMenuItem<Object>(enabled: false, child: Text('Audio')),
              for (final a in audio)
                CheckedPopupMenuItem<Object>(
                  value: a,
                  checked: a.id == selectedAudio,
                  child: Text(name(a.title, a.language, a.id)),
                ),
            ],
            if (subs.isNotEmpty) ...[
              const PopupMenuItem<Object>(enabled: false, child: Text('Subtitles')),
              CheckedPopupMenuItem<Object>(
                value: SubtitleTrack.no(),
                checked: selectedSub == 'no',
                child: const Text('Off'),
              ),
              for (final s in subs)
                CheckedPopupMenuItem<Object>(
                  value: s,
                  checked: s.id == selectedSub,
                  child: Text(name(s.title, s.language, s.id)),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// The seek bar: shows played and loaded parts, a preview picture while hovering, click or drag to seek.
class _SeekBar extends StatefulWidget {
  const _SeekBar({
    required this.player,
    required this.thumbs,
    required this.currentPath,
    this.skips = const [],
    this.creditsAt,
  });
  final Player player;
  final ThumbnailMaker thumbs;
  final String Function() currentPath;
  final List<(Duration, Duration, String)> skips; // (from, to, label) for intro and recap
  final Duration? creditsAt; // where the credits start, or null when unknown

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _hover; // 0..1 along the bar while the mouse is over it
  double? _drag; // 0..1 while dragging

  Player get _p => widget.player;

  double _frac(double dx, double width) => (dx / width).clamp(0.0, 1.0);

  void _hoverAt(double dx, double width) {
    final f = _frac(dx, width);
    setState(() => _hover = f);
    final total = _p.state.duration;
    if (total <= Duration.zero) return;
    // Make the preview player ready the first time the bar is touched.
    // (use() does nothing when the file is unchanged, and switches when the next episode starts.)
    widget.thumbs.use(widget.currentPath());
    widget.thumbs.request(total * f);
  }

  void _seekTo(double f) {
    final total = _p.state.duration;
    if (total > Duration.zero) _p.seek(total * f);
  }

  // The marked stretches as (start, end) fractions of the file, with a name and a colour.
  List<(double, double, String, Color)> _bands(double totalMs) {
    if (totalMs <= 0) return const [];
    double frac(Duration d) => (d.inMilliseconds / totalMs).clamp(0.0, 1.0).toDouble();
    return [
      for (final s in widget.skips)
        (frac(s.$1), frac(s.$2), s.$3 == 'Skip recap' ? 'Recap' : 'Intro', const Color(0x99FFC107)),
      if (widget.creditsAt != null) (frac(widget.creditsAt!), 1.0, 'Credits', const Color(0x9990A4AE)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return StreamBuilder<Duration>(
          stream: _p.stream.position,
          initialData: _p.state.position,
          builder: (_, pos) => StreamBuilder<Duration>(
            stream: _p.stream.duration,
            initialData: _p.state.duration,
            builder: (_, dur) => StreamBuilder<Duration>(
              stream: _p.stream.buffer,
              initialData: _p.state.buffer,
              builder: (_, buf) {
                final total = (dur.data ?? Duration.zero).inMilliseconds.toDouble();
                double part(Duration? d) => total <= 0 ? 0 : ((d ?? Duration.zero).inMilliseconds / total).clamp(0.0, 1.0);
                final played = _drag ?? part(pos.data);
                final loaded = part(buf.data);
                final active = _hover != null || _drag != null;
                final barHeight = active ? 6.0 : 4.0;

                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onHover: (e) => _hoverAt(e.localPosition.dx, width),
                  onExit: (_) => setState(() => _hover = null),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _seekTo(_frac(d.localPosition.dx, width)),
                    onHorizontalDragStart: (d) => setState(() => _drag = _frac(d.localPosition.dx, width)),
                    onHorizontalDragUpdate: (d) {
                      final f = _frac(d.localPosition.dx, width);
                      setState(() {
                        _drag = f;
                        _hover = f;
                      });
                      widget.thumbs.request((_p.state.duration) * f);
                    },
                    onHorizontalDragEnd: (_) {
                      if (_drag != null) _seekTo(_drag!);
                      setState(() => _drag = null);
                    },
                    child: SizedBox(
                      height: 26,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.centerLeft,
                        children: [
                          // The bar: background, loaded, played.
                          Container(height: barHeight, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(3))),
                          FractionallySizedBox(
                            widthFactor: loaded,
                            child: Container(height: barHeight, decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(3))),
                          ),
                          FractionallySizedBox(
                            widthFactor: played,
                            child: Container(height: barHeight, decoration: BoxDecoration(color: const Color(0xFFFF0000), borderRadius: BorderRadius.circular(3))),
                          ),
                          // Intro, recap and credits stretches, drawn over the bar (name on hover).
                          for (final m in _bands(total))
                            Positioned(
                              left: width * m.$1,
                              width: (width * (m.$2 - m.$1)).clamp(3.0, double.infinity).toDouble(),
                              top: 8,
                              height: 10,
                              child: Tooltip(
                                message: m.$3,
                                child: Container(
                                  decoration: BoxDecoration(color: m.$4, borderRadius: BorderRadius.circular(3)),
                                ),
                              ),
                            ),
                          // The knob.
                          Positioned(
                            left: (width * played - 7).clamp(0.0, width - 14),
                            child: AnimatedOpacity(
                              duration: const Duration(milliseconds: 100),
                              opacity: active ? 1 : 0,
                              child: Container(width: 14, height: 14, decoration: const BoxDecoration(color: Color(0xFFFF0000), shape: BoxShape.circle)),
                            ),
                          ),
                          // The preview: picture and time above the hovered spot.
                          if (_hover != null && (dur.data ?? Duration.zero) > Duration.zero)
                            Positioned(
                              left: (width * _hover! - 85).clamp(0.0, (width - 170).clamp(0.0, double.infinity)),
                              bottom: 30,
                              child: IgnorePointer(child: _preview((dur.data ?? Duration.zero) * _hover!)),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _preview(Duration at) {
    return SizedBox(
      width: 170,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<Uint8List?>(
            valueListenable: widget.thumbs.image,
            builder: (_, bytes, __) => bytes == null
                ? const SizedBox.shrink()
                : Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white70),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: Image.memory(bytes, width: 168, height: 94, fit: BoxFit.cover, gaplessPlayback: true),
                    ),
                  ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)),
            child: Text(formatClock(at), style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
