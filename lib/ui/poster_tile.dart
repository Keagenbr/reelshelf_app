// One poster in the library grid.

import 'dart:io';

import 'package:flutter/material.dart';
import 'app_icons.dart';

import '../core/models.dart';
import 'status_pill.dart';
import 'theme.dart';

class PosterTile extends StatefulWidget {
  const PosterTile({
    super.key,
    required this.group,
    required this.onTap,
    required this.onSetStatus,
  });

  final TitleGroup group;
  final VoidCallback onTap;
  final ValueChanged<int>
  onSetStatus; // 1 watched, 2 to watch, 3 watching, 4 re-watch, 0 clear

  @override
  State<PosterTile> createState() => _PosterTileState();
}

class _PosterTileState extends State<PosterTile> {
  bool _hover = false; // true while the mouse is over the poster
  bool _menuOpen = false; // keeps the pill on screen while its menu is open

  TitleGroup get group => widget.group;

  // Small chip in the top-right corner: "S2" for series, "1080p" for movies.
  String? get _badge {
    if (group.kind == MediaKind.episode) return 'S${group.latestSeason}';
    return group.items.first.quality;
  }

  @override
  Widget build(BuildContext context) {
    final poster = group.posterLocal;
    // Tile shown when there is no poster, or the poster file is missing or unreadable.
    final fallback = Container(
      color: tintFor(group.title),
      alignment: Alignment.center,
      child: const Icon(AppIcons.film, size: 34, color: Colors.white24),
    );
    final status = group.status;
    final showPill = _hover || _menuOpen;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              // Rounded card with a thin border and a soft shadow.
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
                      // Dark fade at the bottom so the chips and the pill stay readable on any poster.
                      const Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 70,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black87],
                            ),
                          ),
                        ),
                      ),
                      if (_badge != null)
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
                            child: Text(
                              _badge!,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      // Status icon, bottom-right, when the pill is not showing.
                      if (status != 0 && !showPill)
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: Icon(
                            statusIcon(status),
                            size: 22,
                            color: statusColor(status),
                          ),
                        ),
                      // Hover: a pill-sized dropdown at the bottom of the card.
                      if (showPill)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 8,
                          // FittedBox shrinks the pill instead of overflowing on narrow tiles.
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: StatusPill(
                                status: status,
                                compact: true,
                                onSelected: widget.onSetStatus,
                                onOpened: () =>
                                    setState(() => _menuOpen = true),
                                onClosed: () =>
                                    setState(() => _menuOpen = false),
                              ),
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
