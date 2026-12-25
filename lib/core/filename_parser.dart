// Turns a messy download filename into a clean title, year, season/episode and quality.
// This file is plain Dart (no Flutter imports) so it can be unit tested very quickly.

import 'models.dart';

/// Lower-cases a title and strips punctuation so "Spider-Man: Far From Home"
/// and "spider man far from home" compare as equal.
String normalizeTitle(String input) {
  return input
      .toLowerCase()
      .replaceAll(
        RegExp(r'[^a-z0-9]+'),
        ' ',
      ) // anything that is not a letter/digit becomes a space
      .trim();
}

class FilenameParser {
  // Words that mark the end of the title (release tags, codecs, sources).
  static final RegExp _junk = RegExp(
    r'\b(2160p|1080p|720p|576p|480p|4k|uhd|bluray|blu ray|brrip|bdrip|webrip|web-dl|webdl|web dl|hdtv|dvdrip|'
    r'x264|x265|h264|h265|hevc|xvid|aac|ac3|dts|remux|hdr|10bit|proper|repack|extended|unrated|imax)\b',
    caseSensitive: false,
  );
  // S02E05 or S02 E05.
  static final RegExp _sxe = RegExp(
    r'\bs(\d{1,2})\s?e(\d{1,3})\b',
    caseSensitive: false,
  );
  // 2x05 style.
  static final RegExp _nxn = RegExp(
    r'\b(\d{1,2})x(\d{2,3})\b',
    caseSensitive: false,
  );
  // A year between 1900 and 2099.
  static final RegExp _year = RegExp(r'\b((?:19|20)\d{2})\b');
  // Resolution tag, kept so we can show a quality badge.
  static final RegExp _quality = RegExp(
    r'\b(2160p|1080p|720p|576p|480p)\b',
    caseSensitive: false,
  );

  /// Parses a file name such as "Dune.Part.Two.2024.1080p.WEBRip.x265.mkv".
  static ParsedName parse(String fileName) {
    // 1. Drop the extension and turn separators into spaces.
    var s = fileName.replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,4}$'), '');
    s = s
        .replaceAll(RegExp(r'[._]'), ' ')
        .replaceAll(RegExp(r'[\[\](){}]'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

    // 2. Look for season/episode markers.
    int? season;
    int? episode;
    int? markerStart;
    int? markerEnd;
    final sxe = _sxe.firstMatch(s) ?? _nxn.firstMatch(s);
    if (sxe != null) {
      season = int.parse(sxe.group(1)!);
      episode = int.parse(sxe.group(2)!);
      markerStart = sxe.start;
      markerEnd = sxe.end;
    }

    // 3. Find the first release tag, the title cannot continue past it.
    final junk = _junk.firstMatch(s);
    final junkStart = junk?.start;

    // 4. Pick the year. Use the LAST year before any junk/episode marker, so
    //    "Blade Runner 2049 2017 2160p" gives 2017 and keeps "2049" in the title.
    int? year;
    int? yearStart;
    for (final m in _year.allMatches(s)) {
      final beforeJunk = junkStart == null || m.start < junkStart;
      final beforeMarker = markerStart == null || m.start < markerStart;
      if (m.start > 0 && beforeJunk && beforeMarker) {
        year = int.parse(m.group(1)!);
        yearStart = m.start;
      }
    }

    // 5. The title ends at the earliest marker we found.
    final cuts = <int>[
      if (markerStart != null) markerStart,
      if (yearStart != null) yearStart,
      if (junkStart != null) junkStart,
    ];
    var title = cuts.isEmpty
        ? s
        : s.substring(0, cuts.reduce((a, b) => a < b ? a : b));

    // 6. Names like "S02E05 the bear 720p" put the title AFTER the marker.
    if (title.trim().isEmpty && markerEnd != null) {
      var rest = s.substring(markerEnd);
      final restJunk = _junk.firstMatch(rest);
      if (restJunk != null) rest = rest.substring(0, restJunk.start);
      title = rest;
    }

    title = title.replaceAll(RegExp(r'\s*-\s*$'), '').trim();
    // All-lowercase names look odd, so capitalise each word.
    if (title == title.toLowerCase()) {
      title = title
          .split(' ')
          .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
          .join(' ');
    }

    // 7. Quality tag, for example "1080p".
    final quality = _quality.firstMatch(s)?.group(1)?.toLowerCase();

    // 8. Confidence: higher when we found a year or an episode marker.
    var confidence = (year != null || season != null) ? 0.9 : 0.6;
    if (title.length < 2) confidence = 0.2;

    return ParsedName(
      title: title.isEmpty ? fileName : title,
      year: year,
      season: season,
      episode: episode,
      quality: quality,
      confidence: confidence,
    );
  }
}
