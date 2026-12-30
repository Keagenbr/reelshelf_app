// The "View playlist" popup of the in-app player. It lists the playlist the same way the series and
// collection sheets do: a thumbnail, the name, a line of detail and a status icon per row. Episodes are
// grouped under their season; the file playing now is marked and the list opens scrolled to it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// Shows the playlist. Returns the position of the entry the person tapped, or null when closed.
Future<int?> showPlaylistSheet(
  BuildContext context, {
  required List<LibraryItem> items,
  required int current,
  required bool Function(int) watchedAt,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _PlaylistSheet(items: items, current: current, watchedAt: watchedAt),
  );
}

class _PlaylistSheet extends StatefulWidget {
  const _PlaylistSheet({required this.items, required this.current, required this.watchedAt});

  final List<LibraryItem> items;
  final int current;
  final bool Function(int) watchedAt;

  @override
  State<_PlaylistSheet> createState() => _PlaylistSheetState();
}

class _PlaylistSheetState extends State<_PlaylistSheet> {
  final Map<String, TmdbEpisode> _eps = {}; // "season:episode" -> TMDB name and still picture
  final _currentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadEpisodes();
    // Scroll so the file playing now is in view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _currentKey.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.3);
    });
  }

  // Episode names and stills from TMDB (cached by the app, so they also work offline once seen).
  Future<void> _loadEpisodes() async {
    final app = context.read<AppState>();
    final seasons = <(int, int)>{
      for (final i in widget.items)
        if (i.kind == MediaKind.episode && i.tmdbId != null && i.season != null) (i.tmdbId!, i.season!),
    };
    for (final (id, season) in seasons) {
      final list = await app.episodesOf(id, season);
      if (!mounted) return;
      setState(() {
        for (final e in list) {
          _eps['$season:${e.number}'] = e; // TmdbEpisode only knows its number; the season is the one asked for
        }
      });
    }
  }

  Widget _thumb(AppState app, LibraryItem item) {
    final box = Container(
      width: 112,
      height: 63,
      color: tintFor(item.title),
      child: const Icon(Icons.movie_outlined, color: Colors.white24),
    );
    Widget image;
    if (item.kind == MediaKind.episode) {
      final still = _eps['${item.season}:${item.episode}']?.stillPath;
      image = still == null
          ? box
          : Image.network(
              'https://image.tmdb.org/t/p/w300$still',
              width: 112,
              height: 63,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => box,
            );
    } else {
      // A film: its poster (saved on disk), cropped to the same shape.
      final poster = app.groupByKey(groupKeyOf(item))?.posterLocal;
      image = poster == null
          ? box
          : Image.file(File(poster), width: 112, height: 63, fit: BoxFit.cover, errorBuilder: (_, __, ___) => box);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final items = widget.items;
    final isSeries = items.isNotEmpty && items.first.kind == MediaKind.episode;
    final name = items.isEmpty ? '' : items.first.title;
    final accent = Theme.of(context).colorScheme.primary;
    final seasonCount = items.map((i) => i.season ?? 0).toSet().length;

    final rows = <Widget>[];
    int? lastSeason;
    for (var n = 0; n < items.length; n++) {
      final item = items[n];
      // A small header whenever a new season starts (only when there is more than one).
      if (isSeries && seasonCount > 1 && (item.season ?? 0) != lastSeason) {
        lastSeason = item.season ?? 0;
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
          child: Text(
            lastSeason == 0 ? 'Specials' : 'Season $lastSeason',
            style: const TextStyle(color: Palette.muted, fontWeight: FontWeight.w600),
          ),
        ));
      }
      final isCurrent = n == widget.current;
      final watched = widget.watchedAt(n);
      final epName = item.kind == MediaKind.episode ? (_eps['${item.season}:${item.episode}']?.name ?? '') : '';
      final title = item.kind == MediaKind.episode
          ? (epName.isEmpty ? 'Episode ${item.episode}' : 'E${item.episode} · $epName')
          : item.title;
      final detail = item.kind == MediaKind.episode
          ? (isCurrent ? 'Now playing' : (watched ? 'Watched' : 'S${item.season} E${item.episode}'))
          : [if (item.year != null) '${item.year}', if (isCurrent) 'Now playing' else if (watched) 'Watched']
              .join(' · ');
      rows.add(
        KeyedSubtree(
          key: isCurrent ? _currentKey : null,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              color: isCurrent ? accent.withValues(alpha: 0.12) : null,
              borderRadius: BorderRadius.circular(12),
              border: isCurrent ? Border.all(color: accent.withValues(alpha: 0.5)) : null,
            ),
            // Its own transparent Material, so the tile's ink and hover show above the coloured box.
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              leading: _thumb(app, item),
              title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(detail, style: TextStyle(color: isCurrent ? accent : Palette.muted)),
              trailing: Icon(
                isCurrent
                    ? Icons.play_arrow_rounded
                    : (watched ? Icons.check_circle_rounded : Icons.radio_button_unchecked),
                color: isCurrent ? accent : (watched ? Palette.teal : Palette.muted),
              ),
              onTap: () => Navigator.of(context).pop(n),
              ),
            ),
          ),
        ),
      );
    }

    return Dialog(
      backgroundColor: const Color(0xFF1B1E26),
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Playlist', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                        Text(
                          '$name · ${items.length} ${isSeries ? 'episodes' : 'films'}',
                          style: const TextStyle(color: Palette.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: rows,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
