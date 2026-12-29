// The "What's new" popup: shown once after the app has been updated, and from Settings at any time.

import 'package:flutter/material.dart';

import '../services/changelog.dart';
import 'theme.dart';

/// Shows the popup when there are notes the person has not seen yet. Safe to call on every start.
Future<void> maybeShowWhatsNew(BuildContext context) async {
  final fresh = await Changelog.unseen();
  // Mark as seen first, so a crash or a quick close never makes the popup repeat.
  await Changelog.markSeen();
  if (fresh.isEmpty || !context.mounted) return;
  await showWhatsNew(context, fresh);
}

/// The popup itself, for any list of entries.
Future<void> showWhatsNew(BuildContext context, List<ChangelogEntry> entries) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(entries.length == 1 ? "What's new in ${entries.first.version}" : "What's new"),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in entries) ...[
                if (entries.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Text(
                      'Version ${e.version}${e.date.isEmpty ? '' : '  ·  ${e.date}'}',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: Palette.amber),
                    ),
                  ),
                for (final item in e.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 6, right: 8),
                          child: Icon(Icons.circle, size: 6, color: Palette.amber),
                        ),
                        Expanded(child: Text(item)),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it'))],
    ),
  );
}

/// Opens the full history (Settings > What's new).
Future<void> showFullChangelog(BuildContext context) async {
  final all = await Changelog.loadAll();
  if (!context.mounted) return;
  await showWhatsNew(context, all.take(8).toList());
}
