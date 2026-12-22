// Small client for The Movie Database (TMDB) search API.
// Docs: https://developer.themoviedb.org/reference/search-movie

import 'dart:convert';

import 'package:http/http.dart' as http;

/// The best TMDB result for one search.
class TmdbMatch {
  const TmdbMatch({
    required this.id,
    required this.title,
    this.year,
    this.posterPath,
    this.overview,
  });

  final int id;
  final String title;
  final int? year;
  final String? posterPath; // for example "/abc123.jpg"
  final String? overview;

  Map<String, Object?> toJson() =>
      {'id': id, 'title': title, 'year': year, 'poster': posterPath, 'overview': overview};

  factory TmdbMatch.fromJson(Map<String, dynamic> j) => TmdbMatch(
        id: j['id'] as int,
        title: j['title'] as String,
        year: j['year'] as int?,
        posterPath: j['poster'] as String?,
        overview: j['overview'] as String?,
      );
}

/// Legal viewing options for a title in one country.
class WatchInfo {
  const WatchInfo({
    required this.matchedTitle,
    required this.stream,
    required this.rent,
    required this.buy,
    this.link,
  });

  final String matchedTitle;
  final List<String> stream; // included with a subscription
  final List<String> rent;
  final List<String> buy;
  final String? link; // JustWatch page for this title

  bool get isEmpty => stream.isEmpty && rent.isEmpty && buy.isEmpty;
}

class TmdbClient {
  static const _base = 'https://api.themoviedb.org/3';
  static const imageBase = 'https://image.tmdb.org/t/p/w342';
  static const _thumbBase = 'https://image.tmdb.org/t/p/w185';

  /// Small preview image for the "choose a poster" grid.
  static String thumbUrl(String posterPath) => '$_thumbBase$posterPath';

  /// Every poster TMDB has for a title (English and language-neutral ones), best first.
  Future<List<String>> posterOptions(String apiKey, int id, bool isTv) async {
    final json = await _get('/${isTv ? 'tv' : 'movie'}/$id/images',
        {'api_key': apiKey, 'include_image_language': 'en,null'});
    final posters = (json['posters'] as List?) ?? const [];
    return [
      for (final p in posters)
        if ((p as Map)['file_path'] is String) p['file_path'] as String,
    ].take(18).toList();
  }

  /// The poster TMDB currently lists for a title, or null when it has none.
  Future<String?> posterPathFor(String apiKey, int id, bool isTv) async {
    final json = await _get('/${isTv ? 'tv' : 'movie'}/$id', {'api_key': apiKey});
    return json['poster_path'] as String?;
  }

  /// Searches movies. Returns null when TMDB has no result.
  /// Throws on network errors so the caller can fall back to offline behaviour.
  Future<TmdbMatch?> searchMovie(String apiKey, String title, int? year) async {
    final params = {'api_key': apiKey, 'query': title, if (year != null) 'year': '$year'};
    final json = await _get('/search/movie', params);
    return _first(json, titleKey: 'title', dateKey: 'release_date');
  }

  /// Searches TV series (episodes share their series' details).
  Future<TmdbMatch?> searchTv(String apiKey, String title) async {
    final json = await _get('/search/tv', {'api_key': apiKey, 'query': title});
    return _first(json, titleKey: 'name', dateKey: 'first_air_date');
  }

  /// Where a title can legally be streamed, rented or bought in [region] (JustWatch data via TMDB).
  /// Tries movies first, then series. Returns null when TMDB does not know the title.
  Future<WatchInfo?> availability(String apiKey, String title, int? year, String region) async {
    for (final isTv in [false, true]) {
      final match = isTv ? await searchTv(apiKey, title) : await searchMovie(apiKey, title, year);
      if (match == null) continue;
      final json = await _get('/${isTv ? 'tv' : 'movie'}/${match.id}/watch/providers', {'api_key': apiKey});
      final forRegion = ((json['results'] as Map?)?[region.toUpperCase()] as Map?) ?? const {};
      List<String> names(String key) =>
          ((forRegion[key] as List?) ?? const []).map((p) => (p as Map)['provider_name'] as String).toList();
      return WatchInfo(
        matchedTitle: match.title,
        stream: names('flatrate'),
        rent: names('rent'),
        buy: names('buy'),
        link: forRegion['link'] as String?,
      );
    }
    return null;
  }

  Future<Map<String, dynamic>> _get(String path, Map<String, String> params) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: params);
    // A timeout stops a bad connection from freezing a scan.
    final res = await http.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode == 401) throw Exception('TMDB rejected the API key');
    if (res.statusCode != 200) throw Exception('TMDB error ${res.statusCode}');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  TmdbMatch? _first(Map<String, dynamic> json, {required String titleKey, required String dateKey}) {
    final results = (json['results'] as List?) ?? const [];
    if (results.isEmpty) return null;
    final r = results.first as Map<String, dynamic>;
    final date = (r[dateKey] as String?) ?? '';
    return TmdbMatch(
      id: r['id'] as int,
      title: (r[titleKey] as String?) ?? '',
      year: date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
      posterPath: r['poster_path'] as String?,
      overview: r['overview'] as String?,
    );
  }

  /// Downloads poster bytes, or null if it fails.
  Future<List<int>?> downloadPoster(String posterPath) async {
    try {
      final res = await http.get(Uri.parse('$imageBase$posterPath')).timeout(const Duration(seconds: 15));
      return res.statusCode == 200 ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }
}
