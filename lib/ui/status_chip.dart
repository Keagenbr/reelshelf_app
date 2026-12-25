// The small pill that shows a title's state on this device: an icon plus a word, so colour is never the only clue.

import 'package:flutter/material.dart';
import 'app_icons.dart';

import '../core/download_models.dart';
import 'theme.dart';

/// Icon, colour and label for each of the three states. Shared by the wishlist rows and the info screen.
class BadgeStyle {
  const BadgeStyle(this.icon, this.color, this.label);
  final IconData icon;
  final Color color;
  final String label;

  static BadgeStyle of(TitleBadge b) => switch (b) {
    TitleBadge.want => const BadgeStyle(
      AppIcons.bookmark,
      Palette.amber,
      'Want to download',
    ),
    TitleBadge.downloading => const BadgeStyle(
      AppIcons.download,
      Palette.teal,
      'Downloading',
    ),
    TitleBadge.downloaded => const BadgeStyle(
      AppIcons.watched,
      Color(0xFF7BD88F),
      'Downloaded',
    ),
  };
}

class TitleStatusChip extends StatelessWidget {
  const TitleStatusChip(this.badge, {super.key});
  final TitleBadge badge;

  @override
  Widget build(BuildContext context) {
    final s = BadgeStyle.of(badge);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: s.color, width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(s.icon, size: 16, color: s.color),
          const SizedBox(width: 6),
          Text(
            s.label,
            style: TextStyle(
              color: s.color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
