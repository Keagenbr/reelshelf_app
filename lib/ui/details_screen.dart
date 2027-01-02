// Screen 2: details for one movie or series, with the Play button.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../core/models.dart';
import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import 'find_online_sheet.dart';
import 'linked_sites.dart';
import 'play_helper.dart';
import 'season_dropdowns.dart';
import 'poster_sheet.dart';
import 'rename_dialog.dart';
import 'status_chip.dart';
import 'theme.dart';
import 'status_pill.dart';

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
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
          child: Text('This title is no longer on the device.'),
        ),
      );
    }

    final poster = group.posterLocal;
    final next = group.nextUnwatched ?? group.items.first;
    final isSeries = group.kind == MediaKind.episode;

    // Opens the rename dialog; the title's key contains its name, so reopen under the new key.
    Future<void> rename() async {
      final newKey = await showRenameDialog(context, group);
      if (newKey != null && newKey != group.key && context.mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: newKey)),
        );
      }
    }

    // "Delete file": ask whether to only take it out of the library or to delete it from the device too.
    Future<void> deleteFiles() async {
      final many = group.items.length > 1;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(many ? 'Delete these files?' : 'Delete this file?'),
          content: Text(
            'Remove from library keeps ${many ? 'the files' : 'the file'} on your device but hides '
            '${many ? 'them' : 'it'} in Reelshelf.\n\n'
            'Delete from device removes ${many ? 'them' : 'it'} from your storage for good.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, 'library'), child: const Text('Remove from library')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'device'),
              child: const Text('Delete from device', style: TextStyle(color: Colors.redAccent)),
            ),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'device') {
        await app.deleteTitleFiles(group);
      } else {
        await app.removeTitleFromLibrary(group);
      }
      if (context.mounted) Navigator.of(context).pop();
    }

    // The files are not named the way the app names a matched title (see core/rename.dart),
    // so a Rename button is offered right next to Play.
    final needsRename =
        group.items.first.tmdbId != null &&
        group.items.any(
          (i) => i.fileName != app.renamedFileNameFor(i, group.title, group.year),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(group.title),
        actions: [
          // Everything that changes how this title is stored or shown.
          PopupMenuButton<String>(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onSelected: (v) {
              switch (v) {
                case 'rename':
                  rename();
                case 'thumb':
                  showPosterSheet(context, app.posterTargetFor(group));
                case 'anime':
                  app.setGroupAnime(group, !group.isAnime);
                case 'hide':
                  app.setHiddenFromFriends(group, !app.isHiddenFromFriends(group));
                case 'delete':
                  deleteFiles();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'rename',
                child: ListTile(
                  leading: Icon(Icons.edit_outlined),
                  title: Text('Rename'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'thumb',
                child: ListTile(
                  leading: Icon(Icons.image_outlined),
                  title: Text('Thumbnail'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              // The two switches always show their state: a ticked box when on, an empty box when off.
              PopupMenuItem(
                value: 'anime',
                child: ListTile(
                  leading: Icon(group.isAnime ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: group.isAnime ? Palette.amber : null),
                  title: const Text('Count as anime'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'hide',
                child: ListTile(
                  leading: Icon(app.isHiddenFromFriends(group) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: app.isHiddenFromFriends(group) ? Palette.amber : null),
                  title: const Text('Hide from friends'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                  title: Text('Delete file', style: TextStyle(color: Colors.redAccent)),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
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
                      ? Image.file(
                          File(poster),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              Container(color: tintFor(group.title)),
                        )
                      : Container(color: tintFor(group.title)),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (group.year != null) '${group.year}',
                        isSeries
                            ? '${group.items.length} episodes'
                            : (group.items.first.quality ?? 'Movie'),
                      ].join(' · '),
                      style: const TextStyle(color: Palette.muted),
                    ),
                    const SizedBox(height: 8),
                    const TitleStatusChip(
                      TitleBadge.downloaded,
                    ), // every library title is on this device
                    if (isSeries)
                      Text(
                        '${group.watchedCount} of ${group.items.length} watched',
                        style: const TextStyle(color: Palette.muted),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            group.overview ??
                'No synopsis yet. Go online and scan again to fetch details.',
            style: const TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
          ),
          const SizedBox(height: 20),
          // Main action: play the next unwatched file. Rename sits beside it when the file name
          // does not follow the TMDB name.
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    isSeries
                        ? 'Play S${next.season} E${next.episode}'
                        : 'Play',
                  ),
                  onPressed: () => playItem(context, next),
                ),
              ),
              if (needsRename) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 52),
                  ),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Rename'),
                  onPressed: rename,
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          // The file on this computer is played first (button above). This opens the linked site instead.
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Watch online'),
            onPressed: () => openLinkedSite(
              context,
              app,
              group.isAnime ? SiteKind.anime : SiteKind.watch,
              group.title,
              group.year,
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: StatusPill(
              status: group.status,
              onSelected: (s) => app.setGroupStatus(group, s),
            ),
          ),
          const SizedBox(height: 12),
          if (isSeries)
            _EpisodeSection(group: group)
          else
            _MatchCard(item: group.items.first),
          // Featurettes, deleted scenes and other bonus videos next to the title's files: a separate dropdown,
          // closed by default. They are not episodes, so they never change episode or watched counts.
          ExtrasDropdown(
            groupKey: group.key,
            extras: [
              for (final e in group.extras)
                ExtraEntry(
                  name: e.fileName.replaceFirst(RegExp(r'\.[^.]+$'), ''),
                  onPlay: () => playItem(context, e),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// The episode list: thumbnails + names from TMDB, three view modes, and a rename button.
class _EpisodeSection extends StatefulWidget {
  const _EpisodeSection({required this.group});
  final TitleGroup group;

  @override
  State<_EpisodeSection> createState() => _EpisodeSectionState();
}

class _EpisodeSectionState extends State<_EpisodeSection> {
  // Episode info from TMDB, keyed by "season:episode". Filled in the background.
  final Map<String, TmdbEpisode> _info = {};
  bool _renaming = false;
  bool _newestFirst = false; // episode order inside the list

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _EpisodeSection old) {
    super.didUpdateWidget(old);
    // Files can change (a rename or a rescan), so fetch again only for seasons we have not seen.
    _load();
  }

  List<int> _allSeasons = const []; // all seasons TMDB lists for this series

  Future<void> _load() async {
    final app = context.read<AppState>();
    final id = widget.group.items.first.tmdbId;
    if (id == null) return;
    // One request per season (answers are cached on disk by AppState).
    final seasons = widget.group.items
        .map((e) => e.season)
        .whereType<int>()
        .toSet();
    // Every season TMDB knows, so the ones missing from the library can offer "Add to wishlist".
    app.seasonsOf(id).then((all) {
      if (mounted) setState(() => _allSeasons = all);
    });
    for (final s in seasons) {
      if (_info.keys.any((k) => k.startsWith('$s:'))) continue;
      final eps = await app.episodesOf(id, s);
      if (!mounted) return;
      setState(() {
        for (final e in eps) {
          _info['$s:${e.number}'] = e;
        }
      });
    }
  }

  // The wishlist entry for one missing season ("Loki Season 2"), made when first needed.
  Future<WishlistEntry> _wishForSeason(AppState app, int n) async {
    final title = '${widget.group.title} Season $n';
    for (final w in app.wishlist) {
      if (w.title == title) return w;
    }
    return app.addWish(title, widget.group.year);
  }

  // A row for a season that is not in the library: "Add to wishlist" and "Download".
  Widget _missingSeason(AppState app, int n) {
    final title = '${widget.group.title} Season $n';
    final wished = app.wishlist.any((w) => w.title == title);
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 6),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: Palette.surface,
        border: Border.all(color: Palette.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(seasonName(n), style: const TextStyle(fontWeight: FontWeight.w600)),
                const Text('Not in your library', style: TextStyle(color: Palette.muted, fontSize: 12)),
              ],
            ),
          ),
          if (!wished)
            OutlinedButton.icon(
              icon: const Icon(Icons.bookmark_add_outlined, size: 18),
              label: const Text('Wishlist'),
              onPressed: () => _wishForSeason(app, n),
            )
          else
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('Wanted', style: TextStyle(color: Palette.amber, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          const SizedBox(width: 6),
          FilledButton.icon(
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Download'),
            onPressed: () async {
              final w = await _wishForSeason(app, n);
              if (mounted) showFindOnline(context, w);
            },
          ),
        ],
      ),
    );
  }

  // Poster-like thumbnail from TMDB, with a plain box when there is none or we are offline.
  Widget _thumb(LibraryItem e, {double? width, double? height}) {
    final still = _info['${e.season}:${e.episode}']?.stillPath;
    final box = Container(
      width: width,
      height: height,
      color: tintFor(widget.group.title),
      child: const Icon(Icons.movie_outlined, color: Colors.white24),
    );
    if (still == null) return box;
    return Image.network(
      'https://image.tmdb.org/t/p/w300$still',
      width: width,
      height: height,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => box,
    );
  }

  String _label(LibraryItem e) {
    final name = _info['${e.season}:${e.episode}']?.name ?? '';
    return name.isEmpty
        ? 'S${e.season} E${e.episode}'
        : 'S${e.season} E${e.episode} · $name';
  }

  // Shows a preview of the new file names first, and renames only after the user agrees.
  Future<void> _rename(AppState app) async {
    setState(() => _renaming = true);
    final plan = await app.planEpisodeRenames(widget.group);
    if (!mounted) return;
    setState(() => _renaming = false);
    final skipped = [
      if (plan.upToDate > 0) '${plan.upToDate} already named',
      if (plan.noMatch > 0) '${plan.noMatch} without an episode name',
      if (plan.clash > 0) '${plan.clash} would clash with an existing file',
    ].join(', ');
    final messenger = ScaffoldMessenger.of(context);
    if (plan.renames.isEmpty) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            skipped.isEmpty
                ? 'Nothing to rename.'
                : 'Nothing to rename ($skipped). Episode names need a matched title.',
          ),
        ),
      );
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Rename ${plan.renames.length} file${plan.renames.length == 1 ? '' : 's'}?',
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Show every change as "old -> new" so nothing surprising happens.
                for (final r in plan.renames) ...[
                  Text(
                    r.item.fileName,
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                  Text(r.newName, style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 8),
                ],
                if (skipped.isNotEmpty)
                  Text(
                    'Skipped: $skipped',
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rename files'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _renaming = true);
    final n = await app.applyEpisodeRenames(plan.renames);
    if (!mounted) return;
    setState(() => _renaming = false);
    messenger.showSnackBar(
      SnackBar(
        content: Text('Renamed $n file${n == 1 ? '' : 's'} with episode names'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final view = app.settings.episodeView;
    // Episodes in a fixed order. Extras are not part of group.items, so they never count as episodes.
    final sortedAll = [...widget.group.items]..sort((a, b) {
        final s = (a.season ?? 0).compareTo(b.season ?? 0);
        if (s != 0) return s;
        final e = (a.episode ?? 0).compareTo(b.episode ?? 0);
        return e != 0 ? e : a.fileName.compareTo(b.fileName);
      });
    final seasons = sortedAll.map((e) => e.season ?? 0).toSet().toList()..sort();
    // The earliest unwatched episode is highlighted and its season starts open; when everything is
    // watched, the very first episode is used instead.
    final focus = sortedAll.isEmpty ? null : sortedAll.firstWhere((e) => !e.watched, orElse: () => sortedAll.first);
    // The episodes of one season (the sort button reverses the order inside each season).
    List<LibraryItem> itemsOf(int n) {
      final l = [for (final e in sortedAll) if ((e.season ?? 0) == n) e];
      return _newestFirst ? l.reversed.toList() : l;
    }
    // Outlines the highlighted episode.
    // The tile gets its own transparent Material so its ink shows above the highlight colour.
    Widget hl(LibraryItem e, Widget child) => !identical(e, focus)
        ? child
        : Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.6), width: 1.5),
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
            ),
            child: Material(type: MaterialType.transparency, child: child),
          );
    // 10% margin on the left and right of the episode section.
    final side = MediaQuery.of(context).size.width * 0.10;

    // Builds the episode list for one season in the chosen view (list, grid or compact).
    Widget bodyFor(List<LibraryItem> items) {
    Widget body;
    if (view == 'grid') {
      body = LayoutBuilder(
        builder: (ctx, c) {
          final cols = (c.maxWidth / 220).floor().clamp(1, 6);
          return GridView.count(
            crossAxisCount: cols,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.15,
            children: [
              for (final e in items)
                hl(e, Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => playItem(context, e),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SizedBox(
                            width: double.infinity,
                            child: _thumb(e),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _label(e),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              Checkbox(
                                value: e.watched,
                                visualDensity: VisualDensity.compact,
                                onChanged: (v) => app.setWatched(e, v ?? false),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )),
            ],
          );
        },
      );
    } else if (view == 'compact') {
      body = Column(
        children: [
          for (final e in items)
            hl(e, ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              onTap: () => playItem(context, e), // the whole row plays the episode
              leading: Checkbox(
                value: e.watched,
                onChanged: (v) => app.setWatched(e, v ?? false),
              ),
              title: Text(
                _label(e),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: 'Play episode',
                icon: const Icon(Icons.play_arrow_rounded),
                onPressed: () => playItem(context, e),
              ),
            )),
        ],
      );
    } else {
      // List view: thumbnail on the left, name and file beneath.
      body = Column(
        children: [
          for (final e in items)
            hl(e, InkWell(
              onTap: () => playItem(context, e), // the whole row plays the episode
              child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _thumb(e, width: 128, height: 72),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _label(e),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          e.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Checkbox(
                    value: e.watched,
                    onChanged: (v) => app.setWatched(e, v ?? false),
                  ),
                  IconButton(
                    tooltip: 'Play episode',
                    icon: const Icon(Icons.play_arrow_rounded),
                    onPressed: () => playItem(context, e),
                  ),
                ],
              ),
            ))),
        ],
      );
    }

    return body;
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: side),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Episodes',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              // "Change view" picks list, grid or compact and remembers the choice.
              PopupMenuButton<String>(
                tooltip: 'Change view',
                onSelected: app.setEpisodeView,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'list',
                    child: Text('List with thumbnails'),
                  ),
                  PopupMenuItem(value: 'grid', child: Text('Grid')),
                  PopupMenuItem(value: 'compact', child: Text('Compact')),
                ],
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.view_agenda_outlined, size: 18),
                      SizedBox(width: 6),
                      Text('Change view'),
                    ],
                  ),
                ),
              ),
            ],
          ),
          // Sort order inside each season. Every season is its own dropdown below.
          Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _newestFirst = !_newestFirst),
                icon: Icon(
                  _newestFirst ? Icons.arrow_downward : Icons.arrow_upward,
                  size: 18,
                ),
                label: Text(_newestFirst ? 'Newest first' : 'Oldest first'),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _renaming ? null : () => _rename(app),
              icon: const Icon(Icons.drive_file_rename_outline, size: 18),
              label: Text(
                _renaming ? 'Renaming...' : 'Rename files with episode names',
              ),
            ),
          ),
          const SizedBox(height: 8),
          // One dropdown per season; only the season with the earliest unwatched episode starts open.
          // The key includes the title, so open/closed state never carries over to another series.
          for (final n in seasons)
            Builder(builder: (_) {
              final eps = itemsOf(n);
              final done = eps.where((e) => e.watched).length;
              return ExpansionTile(
                key: PageStorageKey('${widget.group.key}|season$n'),
                initiallyExpanded: focus != null && (focus.season ?? 0) == n,
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text(seasonName(n), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('$done / ${eps.length} watched', style: const TextStyle(color: Palette.muted, fontSize: 12)),
                children: [bodyFor(eps)],
              );
            }),
          // Seasons the series has but the library does not: offer them as a wishlist entry or a download.
          for (final n in _allSeasons.where((n) => !seasons.contains(n)))
            _missingSeason(app, n),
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
                  child: Text(
                    'Matched from file',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  '${(item.confidence * 100).round()}% match',
                  style: const TextStyle(
                    color: Palette.teal,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              item.fileName,
              style: const TextStyle(fontSize: 12, color: Palette.muted),
            ),
            const SizedBox(height: 8),
            Text(
              item.path,
              style: const TextStyle(fontSize: 12, color: Palette.muted),
            ),
          ],
        ),
      ),
    );
  }
}
