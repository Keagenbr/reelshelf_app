// Rename a movie or series. For a series, every episode gets the new name and keeps its
// season and episode numbers.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// Shows the dialog and applies the change. Returns the title's new key when it was renamed
/// (the caller needs it to reopen the details screen), or null when the user cancelled.
Future<String?> showRenameDialog(BuildContext context, TitleGroup group) async {
  final app = context.read<AppState>();
  final isSeries = group.kind == MediaKind.episode;
  final name = TextEditingController(text: group.title);
  final year = TextEditingController(text: group.year?.toString() ?? '');
  var renameFiles = false;
  var lookUp = app.tmdbReady;
  final canLookUp = lookUp;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        // A live example of what the files will be called, built from the first episode or the movie.
        final sample = app.renamedFileNameFor(
          group.items.first,
          name.text.trim().isEmpty ? '...' : name.text.trim(),
          isSeries ? null : int.tryParse(year.text.trim()) ?? group.year,
        );
        return AlertDialog(
          title: Text(isSeries ? 'Rename series' : 'Rename movie'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (_) => setState(() {}),
                ),
                if (!isSeries)
                  TextField(
                    controller: year,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Year (optional)',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                if (isSeries)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'All episodes get this name. Season and episode numbers stay as they are.',
                      style: TextStyle(fontSize: 12, color: Palette.muted),
                    ),
                  ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: canLookUp && lookUp,
                  onChanged: canLookUp
                      ? (v) => setState(() => lookUp = v ?? false)
                      : null,
                  title: const Text('Look up details for the new name'),
                  subtitle: Text(
                    canLookUp
                        ? 'Fetches the synopsis and poster from TMDB'
                        : 'Needs TMDB lookups, an API key and internet',
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: renameFiles,
                  onChanged: (v) => setState(() => renameFiles = v ?? false),
                  title: const Text('Also rename the files on disk'),
                  subtitle: Text(
                    renameFiles
                        ? 'Example: $sample'
                        : 'Off: only the name inside Reelshelf changes',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Rename'),
            ),
          ],
        );
      },
    ),
  );

  final typedName = name.text;
  final typedYear = int.tryParse(year.text.trim());
  name.dispose();
  year.dispose();
  if (ok != true) return null;

  final result = await app.renameTitle(
    group,
    typedName,
    year: isSeries ? null : typedYear,
    renameFiles: renameFiles,
    lookUp: canLookUp && lookUp,
  );
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.message)));
  }
  return result.newKey;
}
