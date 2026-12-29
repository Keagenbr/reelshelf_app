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
            TitleBadge.downloading => _DownloadingBody(wish: w),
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

class _DownloadingBody extends StatelessWidget {
  const _DownloadingBody({required this.wish});
  final WishlistEntry wish;

  @override
  Widget build(BuildContext context) {
    final r = context.watch<AppState>().downloadForWish(wish);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (r != null) DownloadProgress(r),
        const SizedBox(height: 12),
        const Text(
          'Downloading now. When it finishes it moves into your library and leaves the wishlist.',
          style: TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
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
