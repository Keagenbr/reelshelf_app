// Screen 2: details for one movie or series, with the Play button.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../core/models.dart';
import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import 'linked_sites.dart';
import 'play_helper.dart';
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
    final vlc = app.settings.player == 'vlc';

    // Opens the rename dialog; the title's key contains its name, so reopen under the new key.
    Future<void> rename() async {
      final newKey = await showRenameDialog(context, group);
      if (newKey != null && newKey != group.key && context.mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: newKey)),
        );
      }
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
              CheckedPopupMenuItem(
                value: 'anime',
                checked: group.isAnime,
                child: const Text('Count as anime'),
              ),
              CheckedPopupMenuItem(
                value: 'hide',
                checked: app.isHiddenFromFriends(group),
                child: const Text('Hide from friends'),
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
                        ? 'Play S${next.season} E${next.episode}${vlc ? ' in VLC' : ''}'
                        : (vlc ? 'Play in VLC' : 'Play'),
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
          // Featurettes, deleted scenes and other bonus videos found next to the title's files.
          if (group.extras.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text(
              'Extras',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            for (final e in group.extras)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.movie_filter_outlined),
                title: Text(e.fileName.replaceFirst(RegExp(r'\.[^.]+$'), '')),
                trailing: const Icon(Icons.play_arrow_rounded),
                onTap: () => playItem(context, e),
              ),
          ],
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
  int? _season; // null shows every season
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

  Future<void> _load() async {
    final app = context.read<AppState>();
    final id = widget.group.items.first.tmdbId;
    if (id == null) return;
    // One request per season (answers are cached on disk by AppState).
    final seasons = widget.group.items
        .map((e) => e.season)
        .whereType<int>()
        .toSet();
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
    // The season picker and the sort order only change what is listed here, not the files.
    final seasons = widget.group.items.map((e) => e.season ?? 0).toSet().toList()..sort();
    if (_season != null && !seasons.contains(_season)) _season = null; // that season is gone
    var items = [
      for (final e in widget.group.items)
        if (_season == null || (e.season ?? 0) == _season) e,
    ];
    if (_newestFirst) items = items.reversed.toList();
    // 10% margin on the left and right of the episode section.
    final side = MediaQuery.of(context).size.width * 0.10;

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
                Card(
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
                ),
            ],
          );
        },
      );
    } else if (view == 'compact') {
      body = Column(
        children: [
          for (final e in items)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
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
            ),
        ],
      );
    } else {
      // List view: thumbnail on the left, name and file beneath.
      body = Column(
        children: [
          for (final e in items)
            Padding(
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
            ),
        ],
      );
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
          // Season picker (only when there is more than one season) and sort order.
          Row(
            children: [
              if (seasons.length > 1)
                PopupMenuButton<int>(
                  tooltip: 'Choose season',
                  onSelected: (v) => setState(() => _season = v < 0 ? null : v),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: -1, child: Text('All seasons')),
                    for (final n in seasons)
                      PopupMenuItem(
                        value: n,
                        child: Text(n == 0 ? 'Specials' : 'Season $n'),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.layers_outlined, size: 18),
                        const SizedBox(width: 6),
                        Text(
                          _season == null
                              ? 'All seasons'
                              : (_season == 0 ? 'Specials' : 'Season $_season'),
                        ),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                ),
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
          body,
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
