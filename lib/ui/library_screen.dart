// Screen 1: the library grid with filters and an "Up next" row.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'details_screen.dart';
import 'poster_tile.dart';
import 'theme.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  // Which filter chip is selected: all, movie, series or unwatched.
  String _filter = 'all';

  bool _matches(TitleGroup g) {
    switch (_filter) {
      case 'movie':
        return g.kind == MediaKind.movie && !g.isAnime; // anime has its own tab
      case 'series':
        return g.kind == MediaKind.episode && !g.isAnime;
      case 'anime':
        return g.isAnime;
      case 'unwatched':
        return !g.allWatched;
      default:
        return true;
    }
  }

  void _open(TitleGroup g) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: g.key)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final shown = app.groups.where(_matches).toList();

    return CustomScrollView(
      slivers: [
        // Header: title, count, offline pill and a rescan button.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Library', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
                      Text('${app.groups.length} titles · ${app.lastScanLabel}${app.settings.offlineMode ? ' · Offline mode' : ''}',
                          style: const TextStyle(color: Palette.muted, fontSize: 13)),
                    ],
                  ),
                ),
                if (app.scanning)
                  const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  IconButton(
                    tooltip: 'Scan folders now',
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: app.scan,
                  ),
              ],
            ),
          ),
        ),
        // Filter chips.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final f in const [
                  ['all', 'All'],
                  ['movie', 'Movies'],
                  ['series', 'Series'],
                  ['anime', 'Anime'],
                  ['unwatched', 'Unwatched'],
                ])
                  ChoiceChip(
                    label: Text(f[1]),
                    selected: _filter == f[0],
                    onSelected: (_) => setState(() => _filter = f[0]),
                  ),
              ],
            ),
          ),
        ),
        // "Up next": series you started but have not finished.
        if (app.upNext.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Text('Up next', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 74,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  for (final g in app.upNext)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: ActionChip(
                        avatar: const Icon(Icons.play_arrow_rounded),
                        label: Text('${g.title} · S${g.nextUnwatched?.season} E${g.nextUnwatched?.episode}'),
                        onPressed: () => _open(g),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        // Empty state or the poster grid.
        if (app.ready && shown.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No videos yet.\nAdd a folder in Settings, then scan.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Palette.muted),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            sliver: SliverGrid(
              // As many 150px-wide posters as fit, so it works on phones and desktops.
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 150,
                mainAxisSpacing: 16,
                crossAxisSpacing: 12,
                childAspectRatio: 0.52,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) => PosterTile(
                  group: shown[i],
                  onTap: () => _open(shown[i]),
                  // Hover menu: mark the whole title (every episode of a series) watched or unwatched.
                  onSetStatus: (s) => app.setGroupStatus(shown[i], s),
                ),
                childCount: shown.length,
              ),
            ),
          ),
      ],
    );
  }
}
