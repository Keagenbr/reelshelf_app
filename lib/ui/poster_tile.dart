// One poster in the library grid.

import 'dart:io';

import 'package:flutter/material.dart';

import '../core/models.dart';
import 'theme.dart';

class PosterTile extends StatefulWidget {
  const PosterTile({super.key, required this.group, required this.onTap, required this.onToggleWatched});

  final TitleGroup group;
  final VoidCallback onTap;
  final VoidCallback onToggleWatched; // flips watched for the whole title

  @override
  State<PosterTile> createState() => _PosterTileState();
}

class _PosterTileState extends State<PosterTile> {
  bool _hover = false; // true while the mouse is over the poster

  TitleGroup get group => widget.group;

  // Small badge in the top-right corner: "S2" for series, "1080p" for movies.
  String? get _badge {
    if (group.kind == MediaKind.episode) return 'S${group.latestSeason}';
    return group.items.first.quality;
  }

  @override
  Widget build(BuildContext context) {
    final poster = group.posterLocal;
    // Tile shown when there is no poster, or the poster file is missing or unreadable.
    // Using errorBuilder avoids a blocking disk check for every tile on every rebuild.
    final fallback = Container(
      color: tintFor(group.title),
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.all(8),
      child: Text(group.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (poster != null)
                    Image.file(File(poster), fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback)
                  else
                    fallback,
                  if (_badge != null)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Palette.bg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(_badge!,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  if (group.allWatched)
                    const Positioned(
                      bottom: 6,
                      right: 6,
                      child: Icon(Icons.check_circle, size: 20, color: Palette.teal),
                    ),
                  // Hover popup: darkens the poster and offers one button. A tap on the button
                  // does not open the title, because the button handles the tap itself.
                  if (_hover)
                    Positioned.fill(
                      child: Container(
                        color: Colors.black54,
                        alignment: Alignment.center,
                        child: FilledButton.icon(
                          onPressed: widget.onToggleWatched,
                          icon: Icon(group.allWatched ? Icons.visibility_off_outlined : Icons.check, size: 18),
                          label: Text(group.allWatched ? 'Mark unwatched' : 'Mark as watched'),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            group.kind == MediaKind.episode
                ? '${group.items.length} episodes'
                : (group.year?.toString() ?? ''),
            style: const TextStyle(fontSize: 12, color: Palette.muted),
          ),
        ],
      ),
    ),
    );
  }
}
