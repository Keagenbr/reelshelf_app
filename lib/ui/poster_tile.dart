// One poster in the library grid.

import 'dart:io';

import 'package:flutter/material.dart';

import '../core/models.dart';
import 'theme.dart';

class PosterTile extends StatelessWidget {
  const PosterTile({super.key, required this.group, required this.onTap});

  final TitleGroup group;
  final VoidCallback onTap;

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

    return InkWell(
      onTap: onTap,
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
    );
  }
}
