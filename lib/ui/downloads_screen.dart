// The Downloads tab (Android): every torrent with its progress, pause/resume, queue order, and the
// controls for all of them (Pause all, Add, Settings, Changelog).

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../state/app_state.dart';
import '../state/download_manager.dart';
import 'add_download_sheet.dart';
import 'download_info_screen.dart';
import 'download_log_screen.dart';
import 'download_settings_screen.dart';
import 'theme.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final dm = app.downloads;
    final records = dm.records;
    final anyRunning = records.any((r) => r.running);
    final anyPaused = records.any((r) => r.status == DownloadStatus.paused);
    final block = dm.blockReason;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Downloads'),
        actions: [
          if (records.any((r) => r.downloading || r.status == DownloadStatus.paused))
            IconButton(
              tooltip: anyRunning ? 'Pause all' : 'Resume all',
              icon: Icon(anyRunning || !anyPaused ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded),
              onPressed: anyRunning || !anyPaused ? dm.pauseAll : dm.resumeAll,
            ),
          IconButton(
            tooltip: 'Changelog',
            icon: const Icon(Icons.history_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadLogScreen())),
          ),
          IconButton(
            tooltip: 'Download settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadSettingsScreen())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showAddDownloadSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add'),
      ),
      body: Column(
        children: [
          // Why nothing moves, when a network rule is in the way.
          if (block != null && records.any((r) => r.downloading))
            _Banner(icon: Icons.wifi_off_rounded, text: block),
          if (dm.engineError != null) _Banner(icon: Icons.error_outline_rounded, text: dm.engineError!),
          Expanded(
            child: records.isEmpty
                ? const _Empty()
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: records.length,
                    onReorder: dm.reorder,
                    itemBuilder: (context, i) => _DownloadCard(key: ValueKey(records[i].id), record: records[i], manager: dm),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Palette.amber.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
    child: Row(children: [
      Icon(icon, size: 20, color: Palette.amber),
      const SizedBox(width: 10),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
    ]),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Text(
        'No downloads yet.\n\nTap Add and paste a magnet link, or open a magnet link on any website and choose Reelshelf.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Palette.muted, height: 1.4),
      ),
    ),
  );
}

String _size(int bytes) {
  if (bytes <= 0) return '0 MB';
  final gb = bytes / 1073741824;
  return gb >= 1 ? '${gb.toStringAsFixed(2)} GB' : '${(bytes / 1048576).toStringAsFixed(0)} MB';
}

String _speed(int bps) {
  final mb = bps / 1048576;
  return mb >= 1 ? '${mb.toStringAsFixed(1)} MB/s' : '${(bps / 1024).round()} KB/s';
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({super.key, required this.record, required this.manager});
  final DownloadRecord record;
  final DownloadManager manager;

  // The text under the title: what it is doing right now.
  String _line() {
    final r = record;
    switch (r.status) {
      case DownloadStatus.fetchingInfo:
        return 'Finding peers... (${r.peers} connected)';
      case DownloadStatus.downloading:
        return '${_size(r.doneBytes)} of ${_size(r.totalBytes)}  ·  ↓ ${_speed(r.downRate)}  ↑ ${_speed(r.upRate)}  ·  ${r.peers} peers';
      case DownloadStatus.queued:
        return 'In the queue';
      case DownloadStatus.waiting:
        return r.waitReason ?? 'Waiting';
      case DownloadStatus.paused:
        return 'Paused  ·  ${(r.progress * 100).round()}%';
      case DownloadStatus.seeding:
        final ratio = r.totalBytes > 0 ? r.uploadedBytes / r.totalBytes : 0.0;
        return r.held ? 'Finished  ·  sharing paused' : 'Finished  ·  sharing  ↑ ${_speed(r.upRate)}  ·  ratio ${ratio.toStringAsFixed(2)}';
      case DownloadStatus.completed:
        return 'Finished  ·  ${_size(r.totalBytes)}';
      case DownloadStatus.error:
        return r.error ?? 'Failed';
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = record;
    final color = switch (r.status) {
      DownloadStatus.error => const Color(0xFFE5645B),
      DownloadStatus.completed || DownloadStatus.seeding => Palette.teal,
      DownloadStatus.paused || DownloadStatus.queued || DownloadStatus.waiting => Palette.muted,
      _ => Palette.amber,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias, // keeps the tap ripple inside the rounded corners
      child: InkWell(
        // Tapping the card opens Download info (a long press still drags to reorder).
        onTap: () => openDownloadInfo(context, r),
        child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              ),
              // Pause or resume.
              if (r.status != DownloadStatus.completed && r.status != DownloadStatus.error)
                IconButton(
                  tooltip: r.status == DownloadStatus.paused ? 'Resume' : 'Pause',
                  icon: Icon(r.status == DownloadStatus.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                  onPressed: () => r.status == DownloadStatus.paused ? manager.resume(r) : manager.pause(r),
                ),
              if (r.status == DownloadStatus.error)
                IconButton(tooltip: 'Try again', icon: const Icon(Icons.refresh_rounded), onPressed: () => manager.resume(r)),
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'info') openDownloadInfo(context, r);
                  if (v == 'top') await manager.moveToTop(r);
                  if (v == 'remove') await manager.cancel(r);
                  if (v == 'delete') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete files too?'),
                        content: Text('This removes "${r.title}" and everything downloaded for it from the phone.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await manager.cancel(r, deleteFiles: true);
                      if (context.mounted) await context.read<AppState>().scan(); // the files are gone from the library
                    }
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'info', child: Text('Info')),
                  if (r.downloading || r.status == DownloadStatus.paused)
                    const PopupMenuItem(value: 'top', child: Text('Move to top of the queue')),
                  PopupMenuItem(value: 'remove', child: Text(r.finished ? 'Remove from list' : 'Cancel download')),
                  const PopupMenuItem(value: 'delete', child: Text('Remove and delete files')),
                ],
              ),
            ]),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (!r.finished && r.status != DownloadStatus.error)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: r.indeterminate ? null : r.progress, // still when paused
                        minHeight: 5,
                        color: color,
                        backgroundColor: Colors.white12,
                      ),
                    ),
                  ),
                Text(_line(), style: TextStyle(fontSize: 12, color: r.status == DownloadStatus.error ? color : Palette.muted)),
              ]),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
