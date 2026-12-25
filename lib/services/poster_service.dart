// Everything about poster (thumbnail) files: where they live, how they are downloaded,
// and the four ways a poster can be updated.
//
//   1. Refresh        - download TMDB's current poster again.
//   2. Choose another - pick one of the other posters TMDB has for the title.
//   3. Pick a file    - use any image from the device.
//   4. Reset          - drop a hand-picked poster and go back to the default.
//
// Hand-picked posters are saved as "overrides" keyed by title group, so a rescan or a
// new episode never replaces them.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/tmdb_client.dart';

/// Describes the title whose poster is being changed. Works for library titles and wishlist titles.
class PosterTarget {
  const PosterTarget({
    required this.key,
    required this.title,
    this.year,
    required this.isTv,
    this.tmdbId,
  });

  final String
  key; // same key the library groups use, so overrides line up with the grid
  final String title;
  final int? year;
  final bool isTv;
  final int?
  tmdbId; // known for matched library titles, null for wishlist titles
}

class PosterService {
  PosterService(this._db, this._tmdb);

  final AppDatabase _db;
  final TmdbClient _tmdb;

  Future<Directory> _folder() async {
    final dir = await getApplicationSupportDirectory();
    final posters = Directory(p.join(dir.path, 'posters'));
    if (!await posters.exists()) await posters.create(recursive: true);
    return posters;
  }

  // ---- The default ("standard") poster for a TMDB id ----

  /// The file where the default poster for a TMDB id is kept.
  Future<File> standardFile(int id, bool isTv) async =>
      File(p.join((await _folder()).path, '${isTv ? 'tv' : 'movie'}_$id.jpg'));

  /// Path of the default poster if it is already on disk.
  Future<String?> existingStandard(int id, bool isTv) async {
    final file = await standardFile(id, isTv);
    return await file.exists() ? file.path : null;
  }

  /// Downloads the default poster once and keeps it. Returns null when the download fails.
  Future<String?> fetchStandard(String posterPath, int id, bool isTv) async {
    final file = await standardFile(id, isTv);
    if (await file.exists()) return file.path;
    final bytes = await _tmdb.downloadPoster(posterPath);
    if (bytes == null) return null;
    await file.writeAsBytes(bytes);
    return file.path;
  }

  /// Asks TMDB for the current poster of a title and replaces the saved copy.
  /// Returns the file path, or null when TMDB has no poster or the download failed.
  Future<String?> redownloadStandard(String apiKey, int id, bool isTv) async {
    final path = await _tmdb.posterPathFor(apiKey, id, isTv);
    if (path == null) return null;
    final bytes = await _tmdb.downloadPoster(path);
    if (bytes == null) return null;
    final file = await standardFile(id, isTv);
    await file.writeAsBytes(bytes); // overwrite in place
    return file.path;
  }

  // ---- Finding the TMDB id for a title that is not in the library ----

  /// The TMDB id and kind for [t]. Library titles already know theirs; wishlist titles are searched
  /// (movies first, then series) and the answer is cached so the search runs once.
  Future<({int id, bool isTv})?> resolve(String apiKey, PosterTarget t) async {
    if (t.tmdbId != null) return (id: t.tmdbId!, isTv: t.isTv);
    final cacheKey = 'posterid:${t.key}';
    final cached = await _db.cacheGet(cacheKey);
    if (cached != null) {
      final j = jsonDecode(cached) as Map<String, dynamic>;
      return j.isEmpty ? null : (id: j['id'] as int, isTv: j['tv'] as bool);
    }
    var match = t.isTv
        ? await _tmdb.searchTv(apiKey, t.title)
        : await _tmdb.searchMovie(apiKey, t.title, t.year);
    var isTv = t.isTv;
    if (match == null && !t.isTv) {
      // A wishlist title does not say whether it is a movie or a series, so try series too.
      match = await _tmdb.searchTv(apiKey, t.title);
      isTv = true;
    }
    await _db.cachePut(
      cacheKey,
      jsonEncode(match == null ? {} : {'id': match.id, 'tv': isTv}),
    );
    return match == null ? null : (id: match.id, isTv: isTv);
  }

  /// The poster to show for a title that is not in the library (wishlist info screen).
  /// Order: hand-picked poster, saved default, then a download when [allowNetwork] is true.
  Future<String?> posterForTitle(
    String apiKey,
    PosterTarget t, {
    required bool allowNetwork,
  }) async {
    final overrides = await _db.allPosterOverrides();
    if (overrides[t.key] != null) return overrides[t.key];
    // Offline: use the answer we already have, if any.
    final cached = await _db.cacheGet('posterid:${t.key}');
    if (cached != null) {
      final j = jsonDecode(cached) as Map<String, dynamic>;
      if (j.isNotEmpty) {
        final saved = await existingStandard(j['id'] as int, j['tv'] as bool);
        if (saved != null) return saved;
      }
    }
    if (!allowNetwork)
      return null; // allowNetwork already means a key or the server proxy is available
    final r = await resolve(apiKey, t);
    if (r == null) return null;
    final posterPath = await _tmdb.posterPathFor(apiKey, r.id, r.isTv);
    return posterPath == null ? null : fetchStandard(posterPath, r.id, r.isTv);
  }

  // ---- The four update actions ----

  /// 1. Refresh: forget any hand-picked poster and download TMDB's current one again.
  Future<String?> refresh(String apiKey, PosterTarget t) async {
    await reset(t.key);
    final r = await resolve(apiKey, t);
    return r == null ? null : redownloadStandard(apiKey, r.id, r.isTv);
  }

  /// 2a. The posters TMDB offers for this title (paths like "/abc.jpg").
  Future<List<String>> choices(String apiKey, PosterTarget t) async {
    final r = await resolve(apiKey, t);
    return r == null ? [] : _tmdb.posterOptions(apiKey, r.id, r.isTv);
  }

  /// 2b. Use one of TMDB's posters. Returns the saved file, or null when the download failed.
  Future<String?> useTmdbPoster(String key, String posterPath) async {
    final bytes = await _tmdb.downloadPoster(posterPath);
    if (bytes == null) return null;
    return _saveOverride(key, bytes, '.jpg');
  }

  /// 3. Use an image from the device. The file is copied so it still works if the original moves.
  Future<String> useLocalImage(String key, String sourcePath) async {
    final ext = p.extension(sourcePath).toLowerCase();
    final bytes = await File(sourcePath).readAsBytes();
    return _saveOverride(key, bytes, ext.isEmpty ? '.jpg' : ext);
  }

  /// 4. Reset: delete the hand-picked poster (file and database row).
  Future<void> reset(String key) async {
    final old = (await _db.allPosterOverrides())[key];
    await _db.deletePosterOverride(key);
    if (old != null) await _deleteQuietly(old);
  }

  // Saves a hand-picked poster under a unique name (so Flutter never shows a stale cached image)
  // and removes the previous one.
  Future<String> _saveOverride(
    String key,
    List<int> bytes,
    String extension,
  ) async {
    final old = (await _db.allPosterOverrides())[key];
    final name = 'custom_${DateTime.now().millisecondsSinceEpoch}$extension';
    final file = File(p.join((await _folder()).path, name));
    await file.writeAsBytes(bytes);
    await _db.setPosterOverride(key, file.path);
    if (old != null) await _deleteQuietly(old);
    return file.path;
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final f = File(path);
      // Only delete files this service made, never a user's own picture.
      if (p.basename(path).startsWith('custom_') && await f.exists())
        await f.delete();
    } catch (_) {
      // A file that cannot be deleted is harmless.
    }
  }
}
