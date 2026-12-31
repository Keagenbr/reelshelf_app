// Screen 4: scan progress and the list of files that need a human decision.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'theme.dart';

class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final review = app.needsReview;
    final progress = app.filesFound == 0
        ? null
        : app.filesProcessed / app.filesFound;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Scan and match',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700),
        ),
        const Text(
          'Reads filenames, then looks each one up on TMDB',
          style: TextStyle(color: Palette.muted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.scanning
                      ? 'Scanning ${app.settings.folders.length} folders'
                      : 'Ready',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(value: app.scanning ? progress : 0),
                const SizedBox(height: 8),
                Text(
                  '${app.filesProcessed} of ${app.filesFound} video files checked',
                  style: const TextStyle(fontSize: 12, color: Palette.muted),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: app.scanning ? null : app.scan,
                  child: const Text('Scan now'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // Summary counters.
        Row(
          children: [
            _Stat(label: 'Matched', value: app.matchedCount),
            _Stat(label: 'Needs review', value: review.length),
            _Stat(label: 'Total files', value: app.items.length),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Needs review',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
            // Only worth a button when there is more than one to accept.
            if (review.length > 1)
              FilledButton.icon(
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: Text('Accept all (${review.length})'),
                onPressed: app.scanning ? null : () => _confirmAcceptAll(context, app),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (review.isEmpty)
          const Text(
            'Everything looks matched.',
            style: TextStyle(color: Palette.muted),
          ),
        for (final item in review) _ReviewCard(item: item),
        const SizedBox(height: 12),
        // Every file in the library, so any one of them can be removed.
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            'All files (${app.items.length})',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          children: [
            for (final item in app.items)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  item.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item.title}${item.year != null ? ' (${item.year})' : ''}',
                  style: const TextStyle(color: Palette.muted),
                ),
                trailing: IconButton(
                  tooltip: 'Remove from library',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => confirmRemove(context, app, item),
                ),
              ),
            if (app.hiddenCount > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: app.scanning ? null : app.restoreRemoved,
                  child: Text('Restore ${app.hiddenCount} removed files'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// Ask first, because this renames many files at once.
Future<void> _confirmAcceptAll(BuildContext context, AppState app) async {
  final count = app.needsReview.length;
  final messenger = ScaffoldMessenger.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Accept all $count?'),
      content: const Text('Each best guess is accepted and the files are renamed to match.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Accept all')),
      ],
    ),
  );
  if (ok != true) return;
  final failed = await app.acceptAllReviews();
  if (failed > 0) {
    messenger.showSnackBar(SnackBar(
      content: Text('Accepted. $failed could not be renamed (file in use, or the name is taken).'),
    ));
  }
}

// Ask, then take the file out of the library. The file itself stays on the disk.
Future<void> confirmRemove(
  BuildContext context,
  AppState app,
  LibraryItem item,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Remove from library?'),
      content: Text(
        '${item.fileName}\n\nThe file stays on your disk. Scans will skip it from now on.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (ok == true) await app.removeFromLibrary(item);
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                label,
                style: const TextStyle(fontSize: 12, color: Palette.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// One uncertain file: shows the raw filename, our best guess and two buttons.
class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.fileName,
              style: const TextStyle(fontSize: 12, color: Palette.muted),
            ),
            const SizedBox(height: 8),
            Text(
              'Best guess · ${(item.confidence * 100).round()}% sure',
              style: const TextStyle(fontSize: 12, color: Palette.muted),
            ),
            Text(
              '${item.title}${item.year != null ? ' (${item.year})' : ''}'
              '${item.kind == MediaKind.episode ? ' · S${item.season} E${item.episode}' : ''}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            // Wrap, so the three buttons drop to a second line on a phone instead of overflowing.
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: () => confirmRemove(context, app, item),
                  child: const Text('Remove'),
                ),
                OutlinedButton(
                  onPressed: () => _pick(context, app),
                  child: const Text('Pick'),
                ),
                FilledButton(
                  onPressed: () => app.acceptReview(item),
                  child: const Text('Accept and rename file'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // "Pick": the user types the right title and we search again.
  Future<void> _pick(BuildContext context, AppState app) async {
    final controller = TextEditingController(text: item.title);
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('What is this file?'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Search and rename file'),
          ),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) await app.rematch(item, text);
  }
}
