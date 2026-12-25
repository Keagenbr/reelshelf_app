// Walks the chosen folders and returns every video file it finds.

import 'dart:io';

import 'package:path/path.dart' as p;

class Scanner {
  static const videoExtensions = {
    '.mkv',
    '.mp4',
    '.avi',
    '.mov',
    '.m4v',
    '.wmv',
    '.webm',
    '.ts',
    '.mpg',
    '.mpeg',
  };

  /// Returns the full paths of all videos under [folders].
  /// A folder that cannot be read (missing, no permission) is skipped, not fatal.
  Future<List<String>> findVideos(List<String> folders) async {
    final found = <String>{};
    for (final folder in folders) {
      final dir = Directory(folder);
      if (!await dir.exists()) continue;
      try {
        // handleError keeps one unreadable sub-folder from stopping the whole walk.
        await for (final entity
            in dir
                .list(recursive: true, followLinks: false)
                .handleError((_) {})) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!videoExtensions.contains(p.extension(name).toLowerCase()))
            continue;
          // Skip tiny "sample" clips that come inside some downloads.
          if (name.toLowerCase().contains('sample')) {
            try {
              if ((await entity.length()) < 50 * 1024 * 1024) continue;
            } catch (_) {
              continue;
            }
          }
          found.add(entity.path);
        }
      } catch (_) {
        // Ignore this folder and carry on with the next one.
      }
    }
    return found.toList()..sort();
  }
}
