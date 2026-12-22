// Screen 2: details for one movie or series, with the Play button.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import 'play_helper.dart';
import 'poster_sheet.dart';
import 'rename_dialog.dart';
import 'status_chip.dart';
import 'theme.dart';

class DetailsScreen extends StatelessWidget {
  const DetailsScreen({super.key, required this.groupKey});

  // We pass the key (not the group object) so the screen refreshes after a rescan.
  final String groupKey;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final group = app.groupByKey(groupKey);

    // The group can disappear if its files were deleted while this screen was open.
    if (group == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This title is no longer on the device.')));
    }

    final poster = group.posterLocal;
    final next = group.nextUnwatched ?? group.items.first;
    final isSeries = group.kind == MediaKind.episode;
    final vlc = app.settings.player == 'vlc';

    return Scaffold(
      appBar: AppBar(
        title: Text(group.title),
        actions: [
          IconButton(
            tooltip: 'Rename',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final newKey = await showRenameDialog(context, group);
              // The title's key contains its name, so reopen the screen under the new key.
              if (newKey != null && newKey != group.key && context.mounted) {
                Navigator.of(context).pushReplacement(
                    MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: newKey)));
              }
            },
          ),
          IconButton(
            tooltip: 'Change poster',
            icon: const Icon(Icons.image_outlined),
            onPressed: () => showPosterSheet(context, app.posterTargetFor(group)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Poster beside the basic facts.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 120,
                  height: 180,
                  child: poster != null
                      ? Image.file(File(poster),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(color: tintFor(group.title)))
                      : Container(color: tintFor(group.title)),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (group.year != null) '${group.year}',
                        isSeries ? '${group.items.length} episodes' : (group.items.first.quality ?? 'Movie'),
                      ].join(' · '),
                      style: const TextStyle(color: Palette.muted),
                    ),
                    const SizedBox(height: 8),
                    const TitleStatusChip(TitleBadge.downloaded), // every library title is on this device
                    if (isSeries)
                      Text('${group.watchedCount} of ${group.items.length} watched',
                          style: const TextStyle(color: Palette.muted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            group.overview ?? 'No synopsis yet. Go online and scan again to fetch details.',
            style: const TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
          ),
          const SizedBox(height: 20),
          // Main action: play the next unwatched file.
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(isSeries
                ? 'Play S${next.season} E${next.episode}${vlc ? ' in VLC' : ''}'
                : (vlc ? 'Play in VLC' : 'Play')),
            onPressed: () => playItem(context, next),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => app.setGroupWatched(group, !group.allWatched),
            child: Text(group.allWatched ? 'Mark as unwatched' : 'Mark all as watched'),
          ),
          const SizedBox(height: 20),
          if (isSeries)
            // Episode list with a watched checkbox and a play button on each row.
            ...group.items.map((e) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('S${e.season} E${e.episode}'),
                  subtitle: Text(e.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  leading: Checkbox(value: e.watched, onChanged: (v) => app.setWatched(e, v ?? false)),
                  trailing: IconButton(
                    tooltip: 'Play episode',
                    icon: const Icon(Icons.play_arrow_rounded),
                    onPressed: () => playItem(context, e),
                  ),
                ))
          else
            _MatchCard(item: group.items.first),
        ],
      ),
    );
  }
}

// Shows how the filename was understood, so the user can trust (or fix) the match.
class _MatchCard extends StatelessWidget {
  const _MatchCard({required this.item});
  final LibraryItem item;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                    child: Text('Matched from file', style: TextStyle(fontWeight: FontWeight.w600))),
                Text('${(item.confidence * 100).round()}% match',
                    style: const TextStyle(color: Palette.teal, fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 8),
            Text(item.fileName, style: const TextStyle(fontSize: 12, color: Palette.muted)),
            const SizedBox(height: 8),
            Text(item.path, style: const TextStyle(fontSize: 12, color: Palette.muted)),
          ],
        ),
      ),
    );
  }
}
