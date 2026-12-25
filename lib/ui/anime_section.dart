// The "On AniList" part of the Anime tab: the public AniList list in three groups, cover tiles,
// a "downloaded" badge when the anime is in this library, and an info popup.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/anilist_service.dart';
import '../services/browser_launcher.dart';
import '../state/app_state.dart';
import 'linked_sites.dart';
import 'theme.dart';

class AniListSection extends StatefulWidget {
  const AniListSection({super.key});

  @override
  State<AniListSection> createState() => _AniListSectionState();
}

class _AniListSectionState extends State<AniListSection> {
  String _group = 'watching';

  static const _groups = [
    ['watching', 'Watching', Icons.play_circle_outline_rounded],
    ['planning', 'Plan to watch', Icons.add_circle_outline_rounded],
    ['watched', 'Watched', Icons.check_rounded],
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (app.aniEntries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Text(
          app.profile.anilistUser.isEmpty
              ? 'Connect your public AniList profile in Profile to see your anime lists here.'
              : 'Tap "Refresh anime" to load the AniList list of ${app.profile.anilistUser}.',
          style: const TextStyle(color: Palette.muted),
        ),
      );
    }
    final shown = app.aniEntries.where((e) => e.group == _group).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Text('On AniList  ${app.aniUser}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(spacing: 8, children: [
            for (final g in _groups)
              ChoiceChip(
                avatar: Icon(g[2] as IconData, size: 16),
                label: Text('${g[1]} ${app.aniEntries.where((e) => e.group == g[0]).length}'),
                selected: _group == g[0],
                onSelected: (_) => setState(() => _group = g[0] as String),
              ),
          ]),
        ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 150,
            mainAxisSpacing: 16,
            crossAxisSpacing: 12,
            childAspectRatio: 0.52,
          ),
          itemCount: shown.length,
          itemBuilder: (_, n) => _AniTile(entry: shown[n], downloaded: app.aniDownloaded(shown[n])),
        ),
      ],
    );
  }
}

class _AniTile extends StatelessWidget {
  const _AniTile({required this.entry, required this.downloaded});
  final AniEntry entry;
  final bool downloaded;

  @override
  Widget build(BuildContext context) {
    final sub = entry.status == 'PLANNING'
        ? 'Plan to watch'
        : '${entry.progress}${entry.episodes != null ? ' / ${entry.episodes}' : ''} ep';
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => showAniInfo(context, entry, downloaded),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(fit: StackFit.expand, children: [
              if (entry.cover != null)
                Image.network(entry.cover!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: tintFor(entry.title)))
              else
                Container(color: tintFor(entry.title)),
              if (downloaded)
                const Positioned(
                  top: 8,
                  right: 8,
                  child: Tooltip(
                    message: 'Downloaded',
                    child: CircleAvatar(radius: 12, backgroundColor: Palette.teal, child: Icon(Icons.download_done_rounded, size: 15, color: Colors.black)),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        Text(sub, style: const TextStyle(color: Palette.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Info popup: cover, status, genres, description, and buttons for Watch now, Trailer and AniList.
void showAniInfo(BuildContext context, AniEntry e, bool downloaded) {
  final app = context.read<AppState>();
  const labels = {'CURRENT': 'Watching', 'REPEATING': 'Rewatching', 'PLANNING': 'Plan to watch', 'COMPLETED': 'Watched'};
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(e.title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (e.cover != null)
                ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(e.cover!, width: 100, errorBuilder: (_, __, ___) => const SizedBox(width: 100))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(labels[e.status] ?? e.status, style: const TextStyle(color: Palette.amber, fontWeight: FontWeight.w600)),
                  Text('${e.progress}${e.episodes != null ? ' / ${e.episodes}' : ''} episodes${e.year != null ? ' · ${e.year}' : ''}'),
                  if (e.score > 0) Text('Your score: ${e.score}'),
                  if (downloaded) const Text('Downloaded', style: TextStyle(color: Palette.teal)),
                  if (e.genres.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(e.genres.join(' · '), style: const TextStyle(color: Palette.muted, fontSize: 12))),
                ]),
              ),
            ]),
            if (e.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(e.description, maxLines: 10, overflow: TextOverflow.ellipsis)),
          ]),
        ),
      ),
      actions: [
        if (e.trailer != null)
          TextButton(
            onPressed: () => BrowserLauncher.open(Uri.parse('https://www.youtube.com/watch?v=${e.trailer}'), app.settings.browser),
            child: const Text('Trailer'),
          ),
        TextButton(
          onPressed: () => BrowserLauncher.open(Uri.parse('https://anilist.co/anime/${e.id}'), app.settings.browser),
          child: const Text('AniList'),
        ),
        FilledButton(
          onPressed: () => openLinkedSite(context, app, SiteKind.anime, e.title, e.year),
          child: const Text('Watch now'),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}
