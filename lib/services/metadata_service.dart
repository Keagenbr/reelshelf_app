// Looks up posters and details for a library item.
// Order of preference: local cache, then TMDB (when online), otherwise leave the
// filename-based guess untouched. That last case is the "offline fallback".
// Poster files are handled by [PosterService].

import 'dart:convert';

import '../core/filename_parser.dart';
import '../core/models.dart';
import '../data/database.dart';
import '../data/tmdb_client.dart';
import 'poster_service.dart';

class MetadataService {
  MetadataService(this._db, this._tmdb, this._posters);

  final AppDatabase _db;
  final TmdbClient _tmdb;
  final PosterService _posters;

  /// Fills in tmdbId, overview, poster and confidence on [item].
  /// [allowNetwork] is false in offline mode.
  Future<void> enrich(
    LibraryItem item, {
    required String apiKey,
    required bool allowNetwork,
    String? overrideQuery, // set when the user types a better title by hand
  }) async {
    final query = overrideQuery ?? item.title;
    final isTv = item.kind == MediaKind.episode;
    // When the user typed the title by hand, the year from the filename is not trusted:
    // a wrong year would make TMDB return nothing for the corrected title.
    final searchYear = overrideQuery == null ? item.year : null;
    // The cache key means every episode of one series shares one lookup.
    final cacheKey =
        'v3:${isTv ? 'tv' : 'movie'}:${normalizeTitle(query)}:${isTv ? '' : (searchYear ?? '')}';

    TmdbMatch? match;
    var haveAnswer = false;

    // 1. Try the cache first (works offline).
    final cached = await _db.cacheGet(cacheKey);
    if (cached != null) {
      final decoded = jsonDecode(cached);
      match = decoded is Map<String, dynamic> && decoded.isNotEmpty
          ? TmdbMatch.fromJson(decoded)
          : null;
      haveAnswer = true;
      // Answers saved before the anime flag existed are looked up again when we are online.
      if (decoded is Map &&
          decoded.isNotEmpty &&
          !decoded.containsKey('anime') &&
          allowNetwork) {
        haveAnswer = false;
      }
    }

    // 2. Ask TMDB when we are allowed to and the cache had nothing.
    if (!haveAnswer && allowNetwork) {
      try {
        match = isTv
            ? await _tmdb.searchTv(apiKey, query)
            : await _tmdb.searchMovie(apiKey, query, searchYear);
        // Save the answer (an empty object means "TMDB found nothing").
        await _db.cachePut(cacheKey, jsonEncode(match?.toJson() ?? {}));
        haveAnswer = true;
      } catch (_) {
        // No internet or a bad key: keep the filename guess (or the old cached answer) and try again next scan.
        if (match == null) return;
        haveAnswer = true;
      }
    }

    if (!haveAnswer) return; // offline and never looked up before

    // A match the person accepted must survive later scans, even when TMDB does not know the title
    // (deleted scenes, gag reels ...). Without this, every start-up flagged those files again.
    final settled = overrideQuery == null && item.confirmed;

    if (match == null) {
      if (settled) return;
      item.needsReview = true; // TMDB had no idea what this is
      item.confidence = 0.3;
      return;
    }

    // 3. Score the match: same title and a close year means high confidence.
    final titleScore = normalizeTitle(match.title) == normalizeTitle(query)
        ? 1.0
        : 0.6;
    final yearOk =
        item.year == null ||
        match.year == null ||
        (item.year! - match.year!).abs() <= 1;
    final score = titleScore * (yearOk ? 1.0 : 0.7);

    item.anime = match.anime;
    item.tmdbId = match.id;
    item.overview = match.overview;
    if (!settled) {
      item.confidence = score;
      item.needsReview = score < 0.75;
    }
    if (overrideQuery != null) {
      // The user chose this by hand, so use TMDB's spelling and trust it.
      item.title = match.title;
      item.year = match.year ?? item.year;
      item.needsReview = false;
      item.confidence = 1.0;
    }
    if (allowNetwork && match.posterPath != null) {
      item.posterLocal = await _posters.fetchStandard(
        match.posterPath!,
        match.id,
        isTv,
      );
    } else {
      item.posterLocal ??= await _posters.existingStandard(match.id, isTv);
    }
  }
}
