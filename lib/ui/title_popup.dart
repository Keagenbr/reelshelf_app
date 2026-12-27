// The info popup shown when a poster is tapped on a phone: poster, year, rating, genres,
// overview, a trailer button and a button that opens the full details page.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'details_screen.dart';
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

class _TitlePopup extends StatefulWidget {
  const _TitlePopup({required this.group});
  final TitleGroup group;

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
    final id = widget.group.items.map((i) => i.tmdbId).whereType<int>().firstOrNull;
    if (id == null) {
      setState(() => _error = 'No TMDB match for this title yet.');
      return;
    }
    try {
      final info = await app.tmdb.titleInfo(
        app.settings.tmdbKey,
        id,
        widget.group.kind == MediaKind.episode,
      );
      if (mounted) setState(() => _info = info);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load more info (offline?).');
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final app = context.watch<AppState>();
    final poster = g.posterLocal;
    final overview = (_info?['overview'] as String?)?.isNotEmpty == true
        ? _info!['overview'] as String
        : g.overview; // fall back to the overview saved on the device
    final rating = _info?['rating'] as double?;
    final genres = (_info?['genres'] as List?)?.cast<String>() ?? const <String>[];
    final trailer = _info?['trailerKey'] as String?;
    final meta = [
      if (g.year != null) '${g.year}',
      if (g.kind == MediaKind.episode) 'Series' else 'Film',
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
                  child: poster != null
                      ? Image.file(File(poster), fit: BoxFit.cover, errorBuilder: (_, __, ___) => _fallback(g))
                      : _fallback(g),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(g.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(meta, style: const TextStyle(color: Palette.muted, fontSize: 13)),
                  const SizedBox(height: 8),
                  // Status (To watch / Watching / Watched): tap to change it, same as on the tile.
                  StatusPill(status: g.status, onSelected: (s) => app.setGroupStatus(g, s)),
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
            const SizedBox(height: 16),
            Row(children: [
              if (trailer != null)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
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
              Expanded(
                child: FilledButton.icon(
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

  Widget _fallback(TitleGroup g) => Container(
        color: tintFor(g.title),
        alignment: Alignment.center,
        child: const Icon(Icons.movie_rounded, color: Colors.white24, size: 34),
      );
}
