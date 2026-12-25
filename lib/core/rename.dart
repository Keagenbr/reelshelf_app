// Builds the file name a title gets when the user renames it. Season and episode numbers are kept:
//   series  ->  "The Bear - S02E05.mp4"
//   movie   ->  "Dune Part Two (2024).mkv"

import 'models.dart';

// Characters that Windows, Android or Linux do not allow in file names.
final _badChars = RegExp(r'[<>:"/\\|?*\x00-\x1f]');

/// [extension] includes the dot (".mkv"), or is empty.
String renamedFileName({
  required String title,
  int? year,
  required MediaKind kind,
  int? season,
  int? episode,
  required String extension,
  String?
  episodeTitle, // when given, episodes become "Title - S01E02 - Episode name.ext"
}) {
  // Strip forbidden characters and tidy the spaces. A trailing dot is not allowed on Windows.
  var base = title
      .replaceAll(_badChars, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  base = base.replaceAll(RegExp(r'\.+$'), '').trim();
  if (base.isEmpty) base = 'Untitled';
  if (kind == MediaKind.episode) {
    final s = (season ?? 0).toString().padLeft(2, '0');
    final e = (episode ?? 0).toString().padLeft(2, '0');
    var ep = (episodeTitle ?? '')
        .replaceAll(_badChars, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    ep = ep.replaceAll(RegExp(r'\.+$'), '').trim();
    return ep.isEmpty
        ? '$base - S${s}E$e$extension'
        : '$base - S${s}E$e - $ep$extension';
  }
  return year != null ? '$base ($year)$extension' : '$base$extension';
}
