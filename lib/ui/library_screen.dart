// Screen 1: the library grid with filters and an "Up next" row.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../data/api_client.dart';
import '../state/app_state.dart';
import 'details_screen.dart';
import 'friend_library_screen.dart';
import 'poster_tile.dart';
import 'series_tile.dart';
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
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: g.key)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final shown = app.groups.where(_matches).toList();

    // Films of the same movie series become ONE entry (a SeriesEntry); everything else stays a TitleGroup.
    final byCol = <int, List<TitleGroup>>{};
    for (final g in shown) {
      final c = app.collectionOfGroup(g);
      if (c != null) byCol.putIfAbsent(c.id, () => []).add(g);
    }
    final entries = <Object>[];
    final done = <int>{};
    for (final g in shown) {
      final c = app.collectionOfGroup(g);
      if (c == null || byCol[c.id]!.length < 2) {
        entries.add(g);
      } else if (done.add(c.id)) {
        // Oldest film first inside the series.
        final members = byCol[c.id]!
          ..sort((a, b) => (a.year ?? 9999).compareTo(b.year ?? 9999));
        entries.add(SeriesEntry(c, members));
      }
    }

    // Titles from your other devices that match the chosen filter ("Unwatched" only applies to this device).
    final remote = [
      for (final t in app.remoteTitles)
        if (_filter == 'all' ||
            (_filter == 'movie' && !t.isTv) ||
            (_filter == 'series' && t.isTv) ||
            (_filter == 'anime' && t.anime))
          t,
    ];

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
                      const Text(
                        'Library',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${app.groups.length} titles · ${app.lastScanLabel}${app.settings.offlineMode ? ' · Offline mode' : ''}',
                        style: const TextStyle(
                          color: Palette.muted,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'View friend library',
                  icon: const Icon(Icons.people_alt_rounded),
                  onPressed: () => openFriendLibrary(context),
                ),
                if (app.scanning)
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    tooltip: 'Scan folders now',
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: () {
                      app.scan();
                      app.loadRemoteLibrary(); // also refresh what your other devices uploaded
                    },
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
        // Anime tab: refresh the AniList list on demand.
        if (_filter == 'anime')
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Refresh anime'),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    try {
                      final msg = await app.refreshAnime();
                      messenger.showSnackBar(SnackBar(content: Text(msg)));
                    } catch (e) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            'Refresh failed: ${'$e'.replaceFirst('Exception: ', '')}',
                          ),
                        ),
                      );
                    }
                  },
                ),
              ),
            ),
          ),
        // "Up next": series you started but have not finished.
        if (app.upNext.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Text(
                'Up next',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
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
                        label: Text(
                          '${g.title} · S${g.nextUnwatched?.season} E${g.nextUnwatched?.episode}',
                        ),
                        onPressed: () => _open(g),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        // Empty state or the poster grid.
        if (app.ready && entries.isEmpty && remote.isEmpty)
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
              delegate: SliverChildBuilderDelegate((context, i) {
                final e = entries[i];
                if (e is SeriesEntry) return SeriesTile(entry: e);
                final g = e as TitleGroup;
                return PosterTile(
                  group: g,
                  onTap: () => _open(g),
                  // Hover menu: mark the whole title (every episode of a series) watched or unwatched.
                  onSetStatus: (s) => app.setGroupStatus(g, s),
                );
              }, childCount: entries.length),
            ),
          ),
        // Titles that live on your other devices (for example the computer): shown here, view only.
        if (remote.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(
                'On your other devices (view only)',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate((context, n) {
              final t = remote[n];
              return ListTile(
                leading: Icon(t.isTv ? Icons.tv_rounded : Icons.movie_rounded),
                title: Text(t.title),
                subtitle: Text(
                  '${t.isTv ? '${t.count} episode${t.count == 1 ? '' : 's'}' : (t.year ?? '')} · ${t.device}',
                ),
              );
            }, childCount: remote.length),
          ),
        ],
      ],
    );
  }
}
