// Season dropdowns and the Extras dropdown, shared by the title popup (files on this device and titles that
// live on another device) so every place organises a series the same way.
//
// - One expandable "Season N" tile per season; episodes are listed inside it.
// - Only ONE season starts open: the one holding the earliest unwatched episode (or the earliest episode when
//   everything is watched). That episode is highlighted.
// - "Extras" is a separate dropdown, closed by default. Extras are never counted as episodes.

import 'package:flutter/material.dart';

import 'theme.dart';

/// One episode as the dropdowns need it. [onPlay] is null where the file is not on this device
/// (a view-only remote library), and then no play button is shown.
class EpisodeEntry {
  const EpisodeEntry({
    required this.season,
    required this.episode,
    required this.label,
    required this.watched,
    this.onPlay,
  });

  final int season;
  final int episode;
  final String label;
  final bool watched;
  final VoidCallback? onPlay;
}

/// An extra (featurette, deleted scene ...). [onPlay] is null when it cannot be played here.
class ExtraEntry {
  const ExtraEntry({required this.name, this.onPlay});

  final String name;
  final VoidCallback? onPlay;
}

/// Episodes in a stable order: season, then episode number, then label (so ties never reshuffle).
List<EpisodeEntry> sortedEpisodes(Iterable<EpisodeEntry> list) {
  final out = list.toList();
  out.sort((a, b) {
    final s = a.season.compareTo(b.season);
    if (s != 0) return s;
    final e = a.episode.compareTo(b.episode);
    return e != 0 ? e : a.label.compareTo(b.label);
  });
  return out;
}

/// The episode to highlight and open first: the earliest unwatched one, else the very first episode.
/// Null only when there are no episodes at all.
EpisodeEntry? focusEpisode(List<EpisodeEntry> sorted) {
  if (sorted.isEmpty) return null;
  for (final e in sorted) {
    if (!e.watched) return e;
  }
  return sorted.first;
}

/// "Season 2", or "Specials" for season 0.
String seasonName(int n) => n == 0 ? 'Specials' : 'Season $n';

/// The season dropdowns. [groupKey] makes each tile's open/closed state belong to this title, so opening a
/// season in one series never carries over to another.
class SeasonDropdowns extends StatelessWidget {
  const SeasonDropdowns({super.key, required this.groupKey, required this.episodes});

  final String groupKey;
  final List<EpisodeEntry> episodes;

  @override
  Widget build(BuildContext context) {
    final sorted = sortedEpisodes(episodes);
    if (sorted.isEmpty) return const SizedBox.shrink();
    final focus = focusEpisode(sorted)!;
    final seasons = sorted.map((e) => e.season).toSet().toList()..sort();
    return Column(
      children: [
        for (final n in seasons)
          Builder(builder: (_) {
            final list = sorted.where((e) => e.season == n).toList();
            final done = list.where((e) => e.watched).length;
            return ExpansionTile(
              key: PageStorageKey('$groupKey|season$n'), // state is per title and per season
              initiallyExpanded: n == focus.season,
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(seasonName(n), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('$done / ${list.length} watched', style: const TextStyle(color: Palette.muted, fontSize: 12)),
              children: [
                for (final e in list) _EpisodeRow(entry: e, highlight: identical(e, focus)),
              ],
            );
          }),
      ],
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.entry, required this.highlight});

  final EpisodeEntry entry;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      decoration: highlight
          ? BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.5)),
            )
          : null,
      // Its own transparent Material, so the tile's ink and hover show above the highlight box.
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: Icon(
          entry.watched ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
          size: 20,
          color: entry.watched ? accent : Palette.muted,
        ),
        title: Text(entry.label, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: highlight ? Text(entry.watched ? 'First episode' : 'Up next', style: TextStyle(color: accent, fontSize: 12)) : null,
        trailing: entry.onPlay == null ? null : const Icon(Icons.play_arrow_rounded),
        onTap: entry.onPlay,
        ),
      ),
    );
  }
}

/// The Extras dropdown (closed by default). Shows nothing when there are no extras.
class ExtrasDropdown extends StatelessWidget {
  const ExtrasDropdown({super.key, required this.groupKey, required this.extras});

  final String groupKey;
  final List<ExtraEntry> extras;

  @override
  Widget build(BuildContext context) {
    if (extras.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: PageStorageKey('$groupKey|extras'),
      initiallyExpanded: false,
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      title: const Text('Extras', style: TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text('${extras.length} video${extras.length == 1 ? '' : 's'}', style: const TextStyle(color: Palette.muted, fontSize: 12)),
      children: [
        for (final e in extras)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: const Icon(Icons.movie_filter_outlined, size: 20),
            title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: e.onPlay == null ? null : const Icon(Icons.play_arrow_rounded),
            onTap: e.onPlay,
          ),
      ],
    );
  }
}
