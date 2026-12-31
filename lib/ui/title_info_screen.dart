// Info screen for a wishlist title. It shows one of two states, each with its own icon:
//   Wanted      -> bookmark   (the file is not on this device yet)
//   In library  -> check mark (the file is on this device)
// The state is worked out from the files on THIS device only.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'download_settings_screen.dart';
import 'download_status.dart';
import 'find_online_sheet.dart';
import 'play_helper.dart';
import 'poster_sheet.dart';
import 'status_chip.dart';
import 'status_pill.dart';
import 'theme.dart';

class TitleInfoScreen extends StatefulWidget {
  const TitleInfoScreen({super.key, required this.wishUid});

  // We pass the uid (not the entry) so the screen follows changes to the wishlist.
  final String wishUid;

  @override
  State<TitleInfoScreen> createState() => _TitleInfoScreenState();
}

class _TitleInfoScreenState extends State<TitleInfoScreen> {
  // Poster for titles that are not in the library yet. Loaded once, reloaded after a poster change.
  Future<String?>? _wishPoster;

  WishlistEntry? _find(AppState app) {
    for (final w in app.wishlist) {
      if (w.uid == widget.wishUid) return w;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final w = _find(app);
    if (w == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
          child: Text('This title is no longer on your wishlist.'),
        ),
      );
    }

    final badge = app.badgeFor(w);
    final group = app.groupForWish(w);
    _wishPoster ??= app.posterForWish(w);

    return Scaffold(
      appBar: AppBar(
        title: Text(w.title),
        actions: [
          IconButton(
            tooltip: 'Change poster',
            icon: const Icon(Icons.image_outlined),
            onPressed: () async {
              await showPosterSheet(
                context,
                group != null
                    ? app.posterTargetFor(group)
                    : app.posterTargetForWish(w),
              );
              // Load the wishlist poster again in case it changed.
              if (mounted) setState(() => _wishPoster = app.posterForWish(w));
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Poster(
                title: w.title,
                libraryPath: group?.posterLocal,
                wishPoster: _wishPoster!,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w.title,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (w.year != null)
                      Text(
                        '${w.year}',
                        style: const TextStyle(color: Palette.muted),
                      ),
                    const SizedBox(height: 10),
                    TitleStatusChip(badge),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          switch (badge) {
            TitleBadge.want => _WantBody(wish: w),
            TitleBadge.downloading => _WishDownloadBody(wish: w),
            TitleBadge.downloaded => _DownloadedBody(group: group),
          },
        ],
      ),
    );
  }
}

// The poster: the library's copy when the title is on the device, otherwise the loaded wishlist poster.
class _Poster extends StatelessWidget {
  const _Poster({
    required this.title,
    required this.libraryPath,
    required this.wishPoster,
  });
  final String title;
  final String? libraryPath;
  final Future<String?> wishPoster;

  @override
  Widget build(BuildContext context) {
    Widget image(String? path) {
      final fallback = Container(color: tintFor(title));
      return path == null
          ? fallback
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => fallback,
            );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 120,
        height: 180,
        child: libraryPath != null
            ? image(libraryPath)
            : FutureBuilder<String?>(
                future: wishPoster,
                builder: (_, snap) => image(snap.data),
              ),
      ),
    );
  }
}

// ---- State 1: Wanted ----

class _WantBody extends StatelessWidget {
  const _WantBody({required this.wish});
  final WishlistEntry wish;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'On your wishlist. Once the file is in one of your scanned folders it moves into your library by itself.',
          style: TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          icon: const Icon(Icons.travel_explore),
          label: const Text('Find online'),
          onPressed: () => showFindOnline(context, wish),
        ),
      ],
    );
  }
}

// ---- State: Downloading ----

// Finds the wishlist title's download and shows the shared details for it.
class _WishDownloadBody extends StatelessWidget {
  const _WishDownloadBody({required this.wish});
  final WishlistEntry wish;

  @override
  Widget build(BuildContext context) {
    final r = context.watch<AppState>().downloadForWish(wish);
    return r == null ? const SizedBox.shrink() : DownloadDetails(record: r);
  }
}

/// Progress ring, speeds, buttons and save folder for one download.
/// Shared by the title info screen and the Download info screen.
class DownloadDetails extends StatelessWidget {
  const DownloadDetails({super.key, required this.record});
  final DownloadRecord record;

  // A bordered card like the ones in the design.
  Widget _card(Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Palette.surface,
          border: Border.all(color: Palette.border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: child,
      );

  Widget _info(IconData icon, String text, Color color) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: color))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final r = record;
    final finished = r.finished;
    final failed = r.status == DownloadStatus.error;
    final pct = (r.progress.clamp(0.0, 1.0) * 100).round();
    final paused = isPausedDownload(r);
    final eta = etaText(r);
    final peers = '${r.peers} peers';
    final btnStyle = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      side: const BorderSide(color: Palette.border),
      foregroundColor: Palette.text,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Progress ring, sizes, speeds and the Pause / Cancel buttons.
        _card(
          Column(
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 84,
                    height: 84,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox.expand(
                          child: CircularProgressIndicator(
                            value: r.indeterminate ? null : r.progress.clamp(0.0, 1.0), // still when paused
                            strokeWidth: 8,
                            strokeCap: StrokeCap.round,
                            color: Palette.teal,
                            backgroundColor: Palette.border,
                          ),
                        ),
                        Text('$pct%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: DefaultTextStyle(
                      style: const TextStyle(fontSize: 13, color: Color(0xFFC9CDD6), height: 1.5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (r.totalBytes > 0)
                            Text.rich(TextSpan(children: [
                              TextSpan(
                                text: formatBytes(r.doneBytes),
                                style: const TextStyle(color: Palette.text, fontWeight: FontWeight.w700),
                              ),
                              TextSpan(text: ' of ${formatBytes(r.totalBytes)}'),
                            ]))
                          else
                            Text(downloadStatusLine(r)),
                          if (failed)
                            Text(r.error ?? 'Failed')
                          else if (finished)
                            const Text('Finished')
                          else ...[
                            Text(paused ? 'Paused' : '${formatRate(r.downRate)} down · ${formatRate(r.upRate)} up'),
                            Text([if (!paused && eta != null) eta, peers].join(' · ')),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  // A finished download has nothing to pause; a failed one can be retried.
                  if (!finished) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        style: btnStyle,
                        icon: Icon(
                          failed ? Icons.refresh_rounded : paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                          size: 20,
                        ),
                        label: Text(failed ? 'Try again' : paused ? 'Resume' : 'Pause'),
                        onPressed: () => failed ? app.downloads.resume(r) : togglePause(context, r),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: OutlinedButton(
                      style: btnStyle,
                      // Removing a finished download keeps its files, so it needs no warning.
                      onPressed: () => finished ? app.downloads.cancel(r) : confirmCancelDownload(context, r),
                      child: Text(finished ? 'Remove from list' : 'Cancel'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Network rule, save folder and a shortcut to the speed settings.
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (app.settings.dlWifiOnly)
                _info(Icons.wifi_rounded, 'Wi-Fi only is on. Pauses on mobile data.', Palette.teal)
              else
                _info(Icons.wifi_rounded, 'Downloads on Wi-Fi and mobile data.', const Color(0xFFC9CDD6)),
              _info(Icons.folder_outlined, r.savePath, const Color(0xFFC9CDD6)),
              InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DownloadSettingsScreen()),
                ),
                child: const SizedBox(
                  height: 44,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Speed and data settings',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.amber),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---- State 2: In library ----

class _DownloadedBody extends StatelessWidget {
  const _DownloadedBody({required this.group});
  final TitleGroup? group; // null for a moment, until a scan finds the file

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final g = group;

    // The file is not in the library yet.
    if (g == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Waiting for the file to show up in your library.',
            style: TextStyle(color: Palette.muted),
          ),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: app.scan, child: const Text('Scan now')),
        ],
      );
    }

    final next = g.nextUnwatched ?? g.items.first;
    final vlc = app.settings.player == 'vlc';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'This title is on this device and in your library.',
          style: TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(vlc ? 'Play in VLC' : 'Play'),
          onPressed: () => playItem(context, next),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusPill(
                  status: g.status,
                  onSelected: (s) => app.setGroupStatus(g, s),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => _confirmDelete(context, app, g),
                child: const Text('Delete file'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Saved to: ${g.items.first.path}',
                  style: const TextStyle(fontSize: 13, color: Palette.muted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    AppState app,
    TitleGroup g,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete from this device?'),
        content: Text(
          '${g.items.length == 1 ? 'The file' : 'All ${g.items.length} files'} will be deleted. '
          'The title stays on your wishlist.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await app.deleteTitleFiles(g);
  }
}
