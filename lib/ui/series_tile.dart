// A movie series (for example "Transformers") shown as ONE tile in the library, and the sheet that
// lists its films in release order.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/filename_parser.dart';
import '../core/models.dart';
import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import 'app_icons.dart';
import 'details_screen.dart';
import 'download_status.dart';
import 'status_pill.dart';
import 'linked_sites.dart';
import 'theme.dart';

// One line of the series sheet. [part] is null for an owned film that TMDB does not list.
class _SeriesRow {
  _SeriesRow(this.title, this.year, this.part, this.owned);
  final String title;
  final int? year;
  final TmdbSuggestion? part;
  final TitleGroup? owned;
}

/// The films of one series that are in the library.
class SeriesEntry {
  SeriesEntry(this.collection, this.groups);
  final MovieCollection collection;
  final List<TitleGroup> groups;
}

class SeriesTile extends StatelessWidget {
  const SeriesTile({super.key, required this.entry});
  final SeriesEntry entry;

  @override
  Widget build(BuildContext context) {
    // Use the first film that has a poster file.
    final poster = entry.groups
        .map((g) => g.posterLocal)
        .whereType<String>()
        .firstOrNull;
    final fallback = Container(
      color: tintFor(entry.collection.name),
      alignment: Alignment.center,
      child: const Icon(AppIcons.layers, size: 34, color: Colors.white24),
    );
    return InkWell(
      onTap: () => showSeriesSheet(context, entry),
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black54,
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (poster != null)
                      Image.file(
                        File(poster),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => fallback,
                      )
                    else
                      fallback,
                    // Badge: layers icon and how many films are owned.
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(AppIcons.layers, size: 12),
                            const SizedBox(width: 4),
                            Text(
                              '${entry.groups.length}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            entry.collection.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          Text(
            '${entry.groups.length} films',
            style: const TextStyle(fontSize: 12, color: Palette.muted),
          ),
        ],
      ),
    );
  }
}

/// Bottom sheet: every film of the series in release order, marking the ones in the library.
void showSeriesSheet(BuildContext context, SeriesEntry entry) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _SeriesSheet(entry: entry),
  );
}

class _SeriesSheet extends StatefulWidget {
  const _SeriesSheet({required this.entry});
  final SeriesEntry entry;

  @override
  State<_SeriesSheet> createState() => _SeriesSheetState();
}

class _SeriesSheetState extends State<_SeriesSheet> {
  late Future<List<TmdbSuggestion>> _parts;

  SeriesEntry get entry => widget.entry;

  @override
  void initState() {
    super.initState();
    _load();
  }

  // Asks for the full film list of the series (from the saved copy first, then TMDB).
  void _load() {
    _parts = context.read<AppState>().collectionPartsFor(entry.collection);
  }

  @override
  Widget build(BuildContext context) {
    // watch: download progress and wishlist changes redraw the rows live.
    final app = context.watch<AppState>();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: FutureBuilder<List<TmdbSuggestion>>(
          future: _parts,
          builder: (context, snap) {
            // Films we own, found by TMDB id, or by title when the id is missing or wrong.
            // Looks in this series first, then in the WHOLE library: a file that was matched to the
            // wrong id (so it sits outside the series) still counts when its title and year fit.
            TitleGroup? ownedOf(TmdbSuggestion p) {
              for (final g in entry.groups) {
                if (g.items.first.tmdbId == p.id || app.sameFilm(g, p)) return g;
              }
              for (final g in app.groups) {
                if (g.kind != MediaKind.movie) continue;
                if (g.items.first.tmdbId == p.id || app.sameFilm(g, p)) return g;
              }
              return null;
            }

            final parts = snap.data ?? const <TmdbSuggestion>[];
            final loading = snap.connectionState != ConnectionState.done;

            // The full list is always shown: every film TMDB lists, plus any owned film of this
            // series that TMDB does not list (so nothing in the library ever disappears).
            final rows = <_SeriesRow>[
              for (final p in parts) _SeriesRow(p.title, p.year, p, ownedOf(p)),
            ];
            for (final g in entry.groups) {
              if (!rows.any((r) => r.owned?.key == g.key)) {
                rows.add(_SeriesRow(g.title, g.year, null, g));
              }
            }
            rows.sort((a, b) => (a.year ?? 9999).compareTo(b.year ?? 9999));

            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              children: [
                Text(
                  entry.collection.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Text(
                  'Release order',
                  style: TextStyle(color: Palette.muted),
                ),
                const SizedBox(height: 8),
                if (loading)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else ...[
                  // The list could not be loaded: say why and let the person try again.
                  // (A series made from folders has no TMDB list, so there is nothing to retry.)
                  if (parts.isEmpty && entry.collection.id >= 0)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.cloud_off, color: Palette.amber),
                        title: const Text('Full list not available'),
                        subtitle: Text(
                          app.collectionError ??
                              'Showing only the films in your library.',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: TextButton(
                          onPressed: () => setState(_load),
                          child: const Text('Retry'),
                        ),
                      ),
                    ),
                  for (final r in rows) _filmRow(context, app, r),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  // One film of the series: owned (opens Details), downloading (live progress) or missing.
  Widget _filmRow(BuildContext context, AppState app, _SeriesRow r) {
    final owned = r.owned;
    final p = r.part;
    final dl = owned == null ? app.downloads.activeFor(r.title, r.year) : null;
    final wished = app.wishlist.any(
      (w) => normalizeTitle(w.title) == normalizeTitle(r.title) && (w.year == null || r.year == null || w.year == r.year),
    );
    final label = [
      if (r.year != null) '${r.year}',
      if (owned != null) 'In your library',
      if (dl != null) 'Downloading',
      if (owned == null && dl == null && wished) 'On your wishlist',
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(r.title),
          subtitle: Text(label),
          trailing: owned != null
              // Watch status (tap to change) and an arrow; the whole row opens the film.
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusPill(
                      status: owned.status,
                      compact: true,
                      onSelected: (st) => app.setGroupStatus(owned, st),
                    ),
                    const SizedBox(width: 4),
                    const Icon(AppIcons.chevronRight),
                  ],
                )
              : (dl != null || p == null)
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Manual override: point one of your library titles at this film.
                        IconButton(
                          tooltip: 'I have this film: link a file',
                          icon: const Icon(Icons.link, size: 20),
                          onPressed: () => _linkFile(context, app, p),
                        ),
                        // Open the Download site (chosen in Profile) with this film's name filled in.
                        IconButton(
                          tooltip: 'Download',
                          icon: const Icon(AppIcons.download, size: 20),
                          onPressed: () => openLinkedSite(
                            context,
                            app,
                            SiteKind.download,
                            p.title,
                            p.year,
                          ),
                        ),
                        if (!wished)
                          TextButton.icon(
                            icon: const Icon(AppIcons.bookmark, size: 16),
                            label: const Text('Wishlist'),
                            onPressed: () async {
                              await app.addWish(p.title, p.year);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Added ${p.title} to your wishlist'),
                                  ),
                                );
                              }
                            },
                          ),
                      ],
                    ),
          onTap: owned != null ? () => _open(context, owned) : null,
        ),
        // Live progress while this film is being downloaded.
        if (dl != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DownloadProgress(dl, compact: true),
          ),
      ],
    );
  }

  // Manual override: choose which movie in your library really is [film], then re-match it.
  Future<void> _linkFile(BuildContext context, AppState app, TmdbSuggestion film) async {
    // Movies only, best guesses first: titles that share a word with the film are listed on top.
    final words = film.title.toLowerCase().split(RegExp(r'\W+')).where((w) => w.length > 2).toSet();
    int score(TitleGroup g) => words.where((w) => g.title.toLowerCase().contains(w)).length;
    final candidates = app.groups.where((g) => g.kind == MediaKind.movie).toList()
      ..sort((a, b) => score(b).compareTo(score(a)));
    final chosen = await showModalBottomSheet<TitleGroup>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text('Which file is ${film.title}${film.year != null ? ' (${film.year})' : ''}?',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('The picked title is renamed and matched to this film.',
                    style: TextStyle(color: Palette.muted)),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final g in candidates)
                      ListTile(
                        title: Text(g.title),
                        subtitle: Text(g.items.first.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Text('${g.year ?? ''}'),
                        onTap: () => Navigator.pop(ctx, g),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null) return;
    await app.assignGroupToFilm(chosen, film);
    if (context.mounted) {
      // Show the message first, then close this sheet so the series tile reopens with fresh data.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Linked to ${film.title}')));
      Navigator.of(context).pop();
    }
  }

  void _open(BuildContext context, TitleGroup g) {
    Navigator.of(context).pop(); // close the sheet, then open the film
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: g.key)));
  }
}
