// Screen 1: the library grid with filters and a "Continue Watching" row.

import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../data/api_client.dart';
import '../state/app_state.dart';
import 'anime_section.dart';
import 'details_screen.dart';
import 'friend_library_screen.dart';
import 'play_helper.dart';
import 'remote_tiles.dart';
import 'poster_tile.dart';
import 'title_popup.dart';
import 'series_tile.dart';
import 'theme.dart';
import 'update_ui.dart';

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

  // On Android a tap on a poster shows the info popup (with a button for the full page);
  // other platforms go straight to the details page.
  void _tap(TitleGroup g) {
    if (Platform.isAndroid) {
      showTitlePopup(context, g);
    } else {
      _open(g);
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
            (_filter == 'movie' && !t.isTv && !t.anime) ||
            (_filter == 'series' && t.isTv && !t.anime) ||
            (_filter == 'anime' && t.anime))
          t,
    ];

    // Apply the chosen sort order to this device's tiles and to the other devices' tiles.
    final sort = app.settings.sort;
    int cmp(String an, int? ay, int aa, String bn, int? by, int ba) {
      switch (sort) {
        case 'az':
          return an.toLowerCase().compareTo(bn.toLowerCase());
        case 'za':
          return bn.toLowerCase().compareTo(an.toLowerCase());
        case 'release': // release date, newest first (TMDB gives the year)
          return (by ?? 0).compareTo(ay ?? 0);
        case 'releaseOld':
          return (ay ?? 9999).compareTo(by ?? 9999);
        default: // 'added' (when it was added to the library) and 'download' (file date): newest first
          return ba.compareTo(aa);
      }
    }

    String nameOf(Object e) => e is SeriesEntry ? e.collection.name : (e as TitleGroup).title;
    int? yearOf(Object e) => e is SeriesEntry
        ? e.groups.map((g) => g.year).whereType<int>().fold<int?>(null, (a, b) => a == null || b < a ? b : a)
        : (e as TitleGroup).year;
    // "Download date" uses the file's modified time; "Recently added" uses when the app first saw it.
    int addedOf(Object e) {
      final gs = e is SeriesEntry ? e.groups : [e as TitleGroup];
      return gs
          .map((g) => sort == 'download' ? app.downloadDateOf(g) : g.items.map((i) => i.addedAt).reduce(max))
          .reduce(max);
    }
    entries.sort((a, b) => cmp(nameOf(a), yearOf(a), addedOf(a), nameOf(b), yearOf(b), addedOf(b)));

    String rName(Object e) => e is RemoteSeries ? e.name : (e as RemoteTitle).title;
    int? rYear(Object e) => e is RemoteSeries
        ? e.films.map((f) => f.year).whereType<int>().fold<int?>(null, (a, b) => a == null || b < a ? b : a)
        : (e as RemoteTitle).year;
    // Other devices only tell us the order they listed titles in, so both date sorts follow that order.
    int rAdded(Object e) => e is RemoteSeries ? -e.films.map((f) => f.added).reduce(min) : -(e as RemoteTitle).added;
    // Movie series from other devices become one tile, then the same order applies.
    final remoteEntries = groupRemote(remote)
      ..sort((a, b) => cmp(rName(a), rYear(a), rAdded(a), rName(b), rYear(b), rAdded(b)));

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
                  tooltip: 'Friends',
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
        const SliverToBoxAdapter(child: UpdateBanner()),
        // Category chips and the sort button. Hides while scrolling down and comes back as soon as you scroll up.
        SliverPersistentHeader(
          floating: true,
          delegate: _FilterBarDelegate(
            filter: _filter,
            sort: sort,
            onFilter: (f) => setState(() => _filter = f),
            onSort: (v) => app.updateSettings((x) => x.sort = v),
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
        // Continue Watching: series and films you started but have not finished. Tap plays the next episode
        // and queues the rest as a playlist; the ... button opens the title page.
        if (app.continueWatching.isNotEmpty || app.remoteContinue.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Text('Continue Watching', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 230,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  for (final g in app.continueWatching)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _ContinueCard(
                        group: g,
                        onPlay: () => playContinue(context, g),
                        onOpen: () => _tap(g),
                      ),
                    ),
                  // Titles you are watching that live on another device: tap for the info popup.
                  for (final t in app.remoteContinue)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: SizedBox(
                        width: 120,
                        child: RemoteTile(title: t),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        // Empty state or the poster grid.
        if (app.ready && entries.isEmpty && remote.isEmpty && !(_filter == 'anime' && app.aniEntries.isNotEmpty))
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
                  onTap: () => _tap(g),
                  // Hover menu: mark the whole title (every episode of a series) watched or unwatched.
                  onSetStatus: (s) => app.setGroupStatus(g, s),
                );
              }, childCount: entries.length),
            ),
          ),
        // Anime tab: the lists from the public AniList profile.
        if (_filter == 'anime') const SliverToBoxAdapter(child: AniListSection()),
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
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 150,
                mainAxisSpacing: 16,
                crossAxisSpacing: 12,
                childAspectRatio: 0.52,
              ),
              delegate: SliverChildBuilderDelegate((context, n) {
                final e = remoteEntries[n];
                return e is RemoteSeries ? RemoteSeriesTile(series: e) : RemoteTile(title: e as RemoteTitle);
              }, childCount: remoteEntries.length),
            ),
          ),
        ],
      ],
    );
  }
}


/// One "Continue Watching" card: poster, progress bar, next episode and when it was last played.
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.group, required this.onPlay, required this.onOpen});
  final TitleGroup group;
  final VoidCallback onPlay;
  final VoidCallback onOpen;

  String _ago(int ms) {
    if (ms == 0) return '';
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final next = group.nextUnwatched;
    final poster = group.posterLocal;
    final fallback = Container(color: tintFor(group.title), alignment: Alignment.center, child: const Icon(Icons.movie_rounded, color: Colors.white24, size: 34));
    final played = _ago(app.lastPlayed(group));
    final isSeries = group.kind == MediaKind.episode; // films have no episodes or progress bar
    return SizedBox(
      width: 120,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onPlay,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(fit: StackFit.expand, children: [
                if (poster != null) Image.file(File(poster), fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback) else fallback,
                const Align(alignment: Alignment.center, child: CircleAvatar(backgroundColor: Colors.black54, child: Icon(Icons.play_arrow_rounded, color: Colors.white))),
                Positioned(
                  top: 2,
                  right: 2,
                  child: IconButton(tooltip: 'Open title', iconSize: 18, color: Colors.white, icon: const Icon(Icons.more_vert_rounded), onPressed: onOpen),
                ),
                // Progress: episodes finished out of all episodes.
                if (isSeries)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(value: group.items.isEmpty ? 0 : group.watchedCount / group.items.length, minHeight: 4),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 4),
          Text(group.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Text(
            '${!isSeries ? (group.year?.toString() ?? 'Film') : next == null ? '' : 'S${next.season} E${next.episode}'}${played.isEmpty ? '' : ' · $played'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Palette.muted, fontSize: 11),
          ),
        ]),
      ),
    );
  }
}


/// The category selector: a floating glass pill (like the bottom navigation in the design) with the sort menu.
/// It slides away when scrolling down and reappears when scrolling up.
class _FilterBarDelegate extends SliverPersistentHeaderDelegate {
  _FilterBarDelegate({
    required this.filter,
    required this.sort,
    required this.onFilter,
    required this.onSort,
  });
  final String filter;
  final String sort;
  final ValueChanged<String> onFilter;
  final ValueChanged<String> onSort;

  static const _filters = [
    ['all', 'All'],
    ['movie', 'Movies'],
    ['series', 'Series'],
    ['anime', 'Anime'],
    ['unwatched', 'Unwatched'],
  ];
  static const _sorts = [
    ['added', 'Recently added'],
    ['download', 'Download date'],
    ['release', 'Release date, newest'],
    ['releaseOld', 'Release date, oldest'],
    ['az', 'Title A-Z'],
    ['za', 'Title Z-A'],
  ];
  static const _amber = Color(0xFFF2A93B); // the accent colour of the design
  static const _ink = Color(0xFF0F1115);

  @override
  double get minExtent => 68;
  @override
  double get maxExtent => 68;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        // Frosted glass, so the posters stay visible underneath.
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: const Color(0x9E20242E), // rgba(32,36,46,.62)
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: const Color(0x24FFFFFF)),
              boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 24, offset: Offset(0, 8))],
            ),
            child: Row(
              children: [
                // Pills scroll sideways when the window is narrow.
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final f in _filters)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: GestureDetector(
                            onTap: () => onFilter(f[0]),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(horizontal: 18),
                              decoration: BoxDecoration(
                                color: filter == f[0] ? _amber : Colors.transparent,
                                borderRadius: BorderRadius.circular(25),
                              ),
                              child: Text(
                                f[1],
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: filter == f[0] ? FontWeight.w600 : FontWeight.w500,
                                  color: filter == f[0] ? _ink : const Color(0xFFC9CDD6),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Sort',
                  icon: const Icon(Icons.sort_rounded, color: Color(0xFFC9CDD6)),
                  initialValue: sort,
                  onSelected: onSort,
                  itemBuilder: (_) => [
                    for (final o in _sorts) CheckedPopupMenuItem(value: o[0], checked: sort == o[0], child: Text(o[1])),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _FilterBarDelegate old) => old.filter != filter || old.sort != sort;
}
