// Info screen for a wishlist title. It shows one of three states, each with its own icon:
//   Want to download  -> bookmark   (nothing on this device yet)
//   Downloading       -> arrow/ring (a download is running, paused or waiting for Wi-Fi)
//   Downloaded        -> check mark (the file is on this device)
// The state is worked out from files and downloads on THIS device only.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../state/download_manager.dart';
import 'add_download_sheet.dart';
import 'download_settings_screen.dart';
import 'find_online_sheet.dart';
import 'play_helper.dart';
import 'poster_sheet.dart';
import 'status_chip.dart';
import 'status_pill.dart';
import 'theme.dart';

class TitleInfoScreen extends StatefulWidget {
  const TitleInfoScreen({super.key, required this.wishUid});

  // We pass the uid (not the entry) so the screen follows changes from sync.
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
    final record = app.downloads.latestFor(w.uid);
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
            TitleBadge.want => _WantBody(
              wish: w,
              failed: record?.status == DownloadStatus.error ? record : null,
            ),
            TitleBadge.downloading => _DownloadingBody(record: record!),
            TitleBadge.downloaded => _DownloadedBody(
              group: group,
              record: record,
            ),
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

// ---- State 1: Want to download ----

class _WantBody extends StatelessWidget {
  const _WantBody({required this.wish, this.failed});
  final WishlistEntry wish;
  final DownloadRecord?
  failed; // a download that could not start, shown with a way to clear it

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'On your wishlist. Attach a torrent or magnet link to download it on this device.',
          style: TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
        ),
        const SizedBox(height: 16),
        if (failed != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.error_outline, color: Colors.redAccent),
              title: Text(failed!.error ?? 'The last download failed.'),
              trailing: TextButton(
                onPressed: () => app.downloads.cancel(failed!),
                child: const Text('Clear'),
              ),
            ),
          ),
        if (DownloadManager.supported)
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            icon: const Icon(Icons.download_rounded),
            label: const Text('Add download'),
            onPressed: () => showAddDownloadSheet(context, wish: wish),
          )
        else
          const Text(
            'Downloading inside the app is only available in the desktop app (Windows and Linux).',
            style: TextStyle(color: Palette.muted),
          ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          icon: const Icon(Icons.travel_explore),
          label: const Text('Find online'),
          onPressed: () => showFindOnline(context, wish),
        ),
        if (app.downloads.engineError != null) ...[
          const SizedBox(height: 12),
          Text(
            app.downloads.engineError!,
            style: TextStyle(color: Colors.red.shade300, fontSize: 12),
          ),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: FutureBuilder<String>(
              future: app.downloads.defaultFolder(),
              builder: (context, snap) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Where it will save',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    snap.data ?? '...',
                    style: const TextStyle(fontSize: 13, color: Palette.muted),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Downloads belong to this device. Your other devices still show Want to download.',
                    style: TextStyle(fontSize: 12, color: Palette.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---- State 2: Downloading ----

class _DownloadingBody extends StatelessWidget {
  const _DownloadingBody({required this.record});
  final DownloadRecord record;

  // One line that explains what the download is doing right now.
  String get _statusLine => switch (record.status) {
    DownloadStatus.fetchingInfo => 'Finding peers and file details...',
    DownloadStatus.paused => 'Paused',
    DownloadStatus.waitingForWifi => 'Waiting for Wi-Fi',
    _ =>
      '${formatRate(record.downRate)} down · ${formatRate(record.upRate)} up',
  };

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final dl = app.downloads;
    final percent = (record.progress * 100).floor();
    final eta = formatEta(
      record.totalBytes - record.doneBytes,
      record.downRate,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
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
                              // No value (a spinner) while the file size is still unknown.
                              value: record.totalBytes > 0
                                  ? record.progress
                                  : null,
                              strokeWidth: 8,
                              strokeCap: StrokeCap.round,
                              color: Palette.teal,
                              backgroundColor: Palette.border,
                            ),
                          ),
                          if (record.totalBytes > 0)
                            Text(
                              '$percent%',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (record.totalBytes > 0)
                            Text(
                              '${formatBytes(record.doneBytes)} of ${formatBytes(record.totalBytes)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          Text(
                            _statusLine,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Palette.muted,
                            ),
                          ),
                          if (record.running && eta != null)
                            Text(
                              'About $eta left · ${record.peers} peers',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Palette.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        icon: Icon(
                          record.status == DownloadStatus.paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause,
                        ),
                        label: Text(
                          record.status == DownloadStatus.paused
                              ? 'Resume'
                              : 'Pause',
                        ),
                        // Resuming while waiting for Wi-Fi re-checks the rule; the manager keeps it waiting.
                        onPressed: () => record.status == DownloadStatus.paused
                            ? dl.resume(record)
                            : dl.pause(record),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => _confirmCancel(context, dl),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (app.settings.dlWifiOnly)
                  const Row(
                    children: [
                      Icon(Icons.wifi, size: 18, color: Palette.teal),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Wi-Fi only is on. Pauses on mobile data.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.folder_outlined,
                      size: 18,
                      color: Palette.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        record.savePath,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Palette.muted,
                        ),
                      ),
                    ),
                  ],
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const DownloadSettingsScreen(),
                    ),
                  ),
                  child: const Text('Speed and data settings'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // Cancel asks first, and says what happens to the part already downloaded.
  Future<void> _confirmCancel(BuildContext context, DownloadManager dl) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this download?'),
        content: const Text(
          'You can keep the part that is already downloaded or delete it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep downloading'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: const Text('Cancel, keep files'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'delete'),
            child: const Text('Cancel and delete'),
          ),
        ],
      ),
    );
    if (choice != null)
      await dl.cancel(record, deleteFiles: choice == 'delete');
  }
}

// ---- State 3: Downloaded ----

class _DownloadedBody extends StatelessWidget {
  const _DownloadedBody({required this.group, required this.record});
  final TitleGroup?
  group; // null for a moment after a download ends, until the rescan finds the file
  final DownloadRecord? record;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final g = group;

    // The download finished but the library has not seen the file yet.
    if (g == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Finished. Adding it to your library...',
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
                if (record != null && record!.totalBytes > 0)
                  Text(
                    'Size: ${formatBytes(record!.totalBytes)}',
                    style: const TextStyle(fontSize: 13),
                  ),
                Text(
                  'Saved to: ${g.items.first.path}',
                  style: const TextStyle(fontSize: 13, color: Palette.muted),
                ),
                const SizedBox(height: 8),
                const Text(
                  'On your other devices this still shows Want to download.',
                  style: TextStyle(fontSize: 12, color: Palette.muted),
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
