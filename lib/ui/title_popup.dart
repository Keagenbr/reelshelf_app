// The info popup shown when a poster is tapped on a phone: poster, year, rating, genres,
// overview, a trailer button and a button that opens the full details page.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../data/api_client.dart';
import '../state/app_state.dart';
import 'details_screen.dart';
import 'play_helper.dart';
import 'season_dropdowns.dart';
import 'remote_tiles.dart';
import 'status_pill.dart';
import 'theme.dart';

/// Opens the popup for [g] as a bottom sheet.
Future<void> showTitlePopup(BuildContext context, TitleGroup g) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TitlePopup(group: g),
  );
}

/// Same popup for a title that lives on another device (no full page, the files are not here).
Future<void> showRemotePopup(BuildContext context, RemoteTitle t) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TitlePopup(remote: t),
  );
}

class _TitlePopup extends StatefulWidget {
  const _TitlePopup({this.group, this.remote});
  final TitleGroup? group; // a title on this device ...
  final RemoteTitle? remote; // ... or one on another device

  @override
  State<_TitlePopup> createState() => _TitlePopupState();
}

class _TitlePopupState extends State<_TitlePopup> {
  Map<String, dynamic>? _info; // filled in once TMDB answers
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  // Asks TMDB (directly or through the server) for the overview, rating and trailer.
  Future<void> _load() async {
    final app = context.read<AppState>();
    final g = widget.group;
    final r = widget.remote;
    final isTv = g != null ? g.kind == MediaKind.episode : r!.isTv;
    var id = g != null ? g.items.map((i) => i.tmdbId).whereType<int>().firstOrNull : r!.tmdbId;
    try {
      // The other device did not send an id: look the title up by name.
      if (id == null && r != null) {
        final m = isTv
            ? await app.tmdb.searchTv(app.settings.tmdbKey, r.title)
            : await app.tmdb.searchMovie(app.settings.tmdbKey, r.title, r.year);
        id = m?.id;
      }
    } catch (_) {}
    if (!mounted) return;
    if (id == null) {
      setState(() => _error = 'No TMDB match for this title yet.');
      return;
    }
    try {
      final info = await app.tmdb.titleInfo(
        app.settings.tmdbKey,
        id,
        isTv,
      );
      if (mounted) setState(() => _info = info);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load more info (offline?).');
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final r = widget.remote;
    final app = context.watch<AppState>();
    final title = g?.title ?? r!.title;
    final isTv = g != null ? g.kind == MediaKind.episode : r!.isTv;
    final year = g?.year ?? r?.year;
    final status = g?.status ?? app.remoteStatus(r!);
    final poster = g?.posterLocal;
    final overview = (_info?['overview'] as String?)?.isNotEmpty == true
        ? _info!['overview'] as String
        : g?.overview; // fall back to the overview saved on the device
    final rating = _info?['rating'] as double?;
    final genres = (_info?['genres'] as List?)?.cast<String>() ?? const <String>[];
    final trailer = _info?['trailerKey'] as String?;
    final meta = [
      if (year != null) '$year',
      if (isTv) 'Series' else 'Film',
      if (r != null) 'On ${r.device}',
      if (rating != null) '★ $rating',
      ...genres,
    ].join(' · ');

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 90,
                  height: 135,
                  child: g == null
                      ? remotePoster(r!.poster, r.title, r.isTv)
                      : poster != null
                          ? Image.file(File(poster), fit: BoxFit.cover, errorBuilder: (_, __, ___) => _fallback(title))
                          : _fallback(title),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(meta, style: const TextStyle(color: Palette.muted, fontSize: 13)),
                  const SizedBox(height: 8),
                  // Status (To watch / Watching / Watched): tap to change it, same as on the tile.
                  StatusPill(
                    status: status,
                    onSelected: (s) => g != null ? app.setGroupStatus(g, s) : app.setRemoteStatus(r!, s),
                  ),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            if (overview != null && overview.isNotEmpty)
              Text(overview, style: const TextStyle(color: Palette.muted, height: 1.4))
            else if (_info == null && _error == null)
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator())
            else if (_error != null)
              Text(_error!, style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 8),
            // Seasons and extras. Series: one dropdown per season (the one with the earliest unwatched episode
            // starts open). Extras: a separate dropdown, closed. Titles on another device are view only,
            // so their rows have no play button.
            if (isTv)
              SeasonDropdowns(
                groupKey: g?.key ?? 'remote:${r!.title}',
                episodes: [
                  if (g != null)
                    for (final i in g.items)
                      EpisodeEntry(
                        season: i.season ?? 0,
                        episode: i.episode ?? 0,
                        label: i.episode == null ? i.fileName : 'Episode ${i.episode}',
                        watched: i.watched,
                        onPlay: () => _play(i),
                      )
                  else
                    for (final e in r!.episodes)
                      EpisodeEntry(
                        season: e.season,
                        episode: e.episode,
                        label: 'Episode ${e.episode}',
                        watched: app.remoteWatched(e.key),
                      ),
                ],
              ),
            ExtrasDropdown(
              groupKey: g?.key ?? 'remote:${r!.title}',
              extras: [
                if (g != null)
                  for (final e in g.extras)
                    ExtraEntry(
                      name: e.fileName.replaceFirst(RegExp(r'\.[^.]+$'), ''),
                      onPlay: () => _play(e),
                    )
                else
                  for (final n in r!.extras) ExtraEntry(name: n),
              ],
            ),
            const SizedBox(height: 16),
            // Play now: the next unwatched file (an episode for a series), straight from the popup.
            if (g != null) ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(
                  g.kind == MediaKind.episode
                      ? 'Play now · S${(g.nextUnwatched ?? g.items.first).season} E${(g.nextUnwatched ?? g.items.first).episode}'
                      : 'Play now',
                ),
                onPressed: () {
                  // Close the popup first, then play from the app's root context.
                  final rootContext = Navigator.of(context, rootNavigator: true).context;
                  Navigator.of(context).pop();
                  playItem(rootContext, g.nextUnwatched ?? g.items.first);
                },
              ),
              const SizedBox(height: 10),
            ],
            Row(children: [
              if (trailer != null)
                Padding(
                  padding: EdgeInsets.only(right: g != null ? 10 : 0),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.smart_display_outlined),
                    label: const Text('Trailer'),
                    // Opens in the YouTube app or the browser.
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.youtube.com/watch?v=$trailer'),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ),
              if (g != null)
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('Open full page'),
                    onPressed: () {
                      final nav = Navigator.of(context);
                      nav.pop(); // close the popup, then open the details page
                      nav.push(MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: g.key)));
                    },
                  ),
                ),
            ]),
          ],
        ),
      ),
    );
  }

  // Closes the popup, then plays from the app's root context (the popup's own context is gone by then).
  void _play(LibraryItem item) {
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    Navigator.of(context).pop();
    playItem(rootContext, item);
  }

  Widget _fallback(String title) => Container(
        color: tintFor(title),
        alignment: Alignment.center,
        child: const Icon(Icons.movie_rounded, color: Colors.white24, size: 34),
      );
}
