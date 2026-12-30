// The floating mini-player (Windows). When the player screen is closed with the mini-player button the
// video keeps playing in a small window above the rest of the app, so you can browse the library while
// watching. Drag it anywhere; the buttons expand it back to full screen or close it.

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_session.dart';
import 'video_player_screen.dart';

/// The app's root navigator, so the mini-player (which lives above the navigator) can open the full player.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Wraps the whole app: draws the mini-player over whatever screen is showing.
Widget withMiniPlayer(BuildContext context, Widget? child) {
  return Stack(
    children: [
      if (child != null) child,
      const _MiniPlayerHost(),
    ],
  );
}

class _MiniPlayerHost extends StatelessWidget {
  const _MiniPlayerHost();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PlaybackSession?>(
      valueListenable: activeSession,
      builder: (_, session, __) {
        if (session == null || session.disposed) return const SizedBox.shrink();
        // Only draw while the session is in mini mode (the full player screen draws itself otherwise).
        return ValueListenableBuilder<bool>(
          valueListenable: session.mini,
          builder: (_, isMini, __) => isMini ? _MiniPlayer(key: ValueKey(session), session: session) : const SizedBox.shrink(),
        );
      },
    );
  }
}

class _MiniPlayer extends StatefulWidget {
  const _MiniPlayer({super.key, required this.session});
  final PlaybackSession session;

  @override
  State<_MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<_MiniPlayer> {
  static const _w = 340.0;
  static const _h = 191.0; // 16:9
  Offset? _pos; // top-left corner; null until first placed (bottom-right of the window)
  bool _hover = false;

  PlaybackSession get _s => widget.session;

  void _expand() {
    // Back to the full player; the same session carries on from where it is.
    // Hide the mini window first so it is never drawn on top of the full screen.
    _s.mini.value = false;
    rootNavigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => VideoPlayerScreen(session: _s)));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final maxX = (size.width - _w).clamp(0.0, double.infinity);
    final maxY = (size.height - _h).clamp(0.0, double.infinity);
    final pos = _pos ?? Offset(maxX - 16, maxY - 16);
    final at = Offset(pos.dx.clamp(0.0, maxX), pos.dy.clamp(0.0, maxY)); // always inside the window

    return Positioned(
      left: at.dx,
      top: at.dy,
      width: _w,
      height: _h,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          // Drag the window by its picture.
          onPanUpdate: (d) => setState(() => _pos = at + d.delta),
          // A single click opens the full player (the buttons on top still pause, skip and close).
          onTap: _expand,
          child: Material(
            // A Material (and no tooltips) because this sits above the navigator, outside any Overlay.
            color: Colors.black,
            elevation: 12,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Video(controller: _s.video, controls: NoVideoControls),
                // Buttons and the name, shown while the pointer is over the mini-player (or paused).
                StreamBuilder<bool>(
                  stream: _s.player.stream.playing,
                  initialData: _s.player.state.playing,
                  builder: (_, playing) {
                    final isPlaying = playing.data ?? true;
                    return AnimatedOpacity(
                      duration: const Duration(milliseconds: 150),
                      opacity: (_hover || !isPlaying) ? 1 : 0,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.black54, Colors.transparent, Colors.black54],
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const SizedBox(width: 10),
                                Expanded(
                                  child: StreamBuilder<Object>(
                                    stream: _s.player.stream.playlist,
                                    builder: (_, __) => Text(
                                      _s.title(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 12),
                                    ),
                                  ),
                                ),
                                _btn(Icons.close_rounded, () => closeSession(_s)),
                              ],
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_s.items.length > 1) _btn(Icons.skip_previous_rounded, _s.player.previous),
                                _btn(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, _s.player.playOrPause, big: true),
                                if (_s.items.length > 1) _btn(Icons.skip_next_rounded, _s.player.next),
                                _btn(Icons.open_in_full_rounded, _expand),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // A small round icon button (InkResponse: no tooltip, which would need an Overlay).
  Widget _btn(IconData icon, VoidCallback onTap, {bool big = false}) => InkResponse(
        onTap: onTap,
        radius: 22,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, color: Colors.white, size: big ? 30 : 22),
        ),
      );
}
