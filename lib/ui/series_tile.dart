// A movie series (for example "Transformers") shown as ONE tile in the library, and the sheet that
// lists its films in release order.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import 'app_icons.dart';
import 'details_screen.dart';
import 'theme.dart';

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

class _SeriesSheet extends StatelessWidget {
  const _SeriesSheet({required this.entry});
  final SeriesEntry entry;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: FutureBuilder<List<TmdbSuggestion>>(
          future: app.collectionPartsOf(entry.collection.id),
          builder: (context, snap) {
            // Films we own, found by TMDB id, or by title when the id is missing or wrong.
            TitleGroup? ownedOf(TmdbSuggestion p) {
              for (final g in entry.groups) {
                if (g.items.first.tmdbId == p.id || app.sameFilm(g, p)) return g;
              }
              return null;
            }
            final parts = snap.data ?? const <TmdbSuggestion>[];
            // Offline fallback: just the owned films, oldest first.
            final fallback = entry.groups.toList()
              ..sort((a, b) => (a.year ?? 9999).compareTo(b.year ?? 9999));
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
                if (snap.connectionState != ConnectionState.done)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (parts.isEmpty)
                  for (final g in fallback)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(g.title),
                      subtitle: Text('${g.year ?? ''} · In your library'),
                      onTap: () => _open(context, g),
                    )
                else
                  for (final p in parts)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(p.title),
                      subtitle: Text(
                        '${p.year ?? ''}${ownedOf(p) != null ? ' · In your library' : ''}',
                      ),
                      trailing: ownedOf(p) != null
                          ? const Icon(AppIcons.chevronRight)
                          : TextButton.icon(
                              icon: const Icon(AppIcons.bookmark, size: 16),
                              label: const Text('Wishlist'),
                              onPressed: () async {
                                await app.addWish(p.title, p.year);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Added ${p.title} to your wishlist',
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                      onTap: ownedOf(p) != null
                          ? () => _open(context, ownedOf(p)!)
                          : null,
                    ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _open(BuildContext context, TitleGroup g) {
    Navigator.of(context).pop(); // close the sheet, then open the film
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => DetailsScreen(groupKey: g.key)));
  }
}
