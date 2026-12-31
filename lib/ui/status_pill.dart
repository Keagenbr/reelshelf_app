// A pill-shaped dropdown for the watch status: To watch, Watching, Watched or Re-watch.
// Used on library posters (shown on hover) and on the title screens.

import 'package:flutter/material.dart';
import 'app_icons.dart';

import '../core/models.dart';
import 'theme.dart';

/// Icon for each status (rounded icons to match the rest of the app).
IconData statusIcon(int status) => switch (status) {
  1 => AppIcons.watched,
  2 => AppIcons.bookmark,
  3 => AppIcons.watching,
  4 => AppIcons.rewatch,
  _ => AppIcons.notSet,
};

/// Colour for each status.
Color statusColor(int status) => switch (status) {
  1 => Palette.teal,
  2 => const Color(0xFF8AB4F8),
  3 => Palette.amber,
  4 => const Color(0xFFB79CFF), // purple, so it is not mistaken for Watching
  _ => Palette.muted,
};

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.status,
    required this.onSelected,
    this.onOpened,
    this.onClosed,
    this.compact = false,
  });

  final int status; // current status of the title (0 = not set)
  final ValueChanged<int> onSelected; // 0 clears the status
  final VoidCallback?
  onOpened; // lets a hover overlay stay visible while the menu is open
  final VoidCallback? onClosed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: 'Set status',
      onOpened: onOpened,
      onCanceled: onClosed,
      onSelected: (v) {
        onClosed?.call();
        onSelected(v);
      },
      color: const Color(0xFF1B1F27),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Palette.border),
      ),
      itemBuilder: (_) => [
        for (final e in watchStatusOptions.entries)
          PopupMenuItem<int>(
            value: e.key,
            child: Row(
              children: [
                Icon(statusIcon(e.key), size: 20, color: statusColor(e.key)),
                const SizedBox(width: 10),
                Text(e.value),
                if (e.key == status) ...[
                  const Spacer(),
                  const Icon(Icons.check_rounded, size: 18),
                ],
              ],
            ),
          ),
        if (status != 0) ...[
          const PopupMenuDivider(),
          const PopupMenuItem<int>(
            value: 0,
            child: Row(
              children: [
                Icon(Icons.close_rounded, size: 20, color: Palette.muted),
                SizedBox(width: 10),
                Text('Clear'),
              ],
            ),
          ),
        ],
      ],
      // The pill itself: a dark glass-like capsule with the current status and a small arrow.
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 14,
          vertical: compact ? 6 : 9,
        ),
        decoration: BoxDecoration(
          color: const Color(0xE61B1F27),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              statusIcon(status),
              size: compact ? 16 : 18,
              color: statusColor(status),
            ),
            const SizedBox(width: 6),
            Text(
              watchStatusLabel(status),
              style: TextStyle(
                fontSize: compact ? 12 : 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
          ],
        ),
      ),
    );
  }
}
