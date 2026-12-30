// Small client for The Movie Database (TMDB) search API.
// Docs: https://developer.themoviedb.org/reference/search-movie

import '../core/filename_parser.dart';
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
    this.anime = false,
  });

  final int id;
  final String title;
  final int? year;
  final String? posterPath; // for example "/abc123.jpg"
  final String? overview;
  final bool anime; // TMDB genre Animation and original language Japanese

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'year': year,
    'poster': posterPath,
    'overview': overview,
    'anime': anime,
  };

  factory TmdbMatch.fromJson(Map<String, dynamic> j) => TmdbMatch(
    id: j['id'] as int,
    title: j['title'] as String,
    year: j['year'] as int?,
    posterPath: j['poster'] as String?,
    overview: j['overview'] as String?,
    anime: j['anime'] == true,
  );
}

/// One line of the live wishlist search.
class TmdbSuggestion {
  const TmdbSuggestion({
    required this.id,
    required this.title,
    this.year,
    this.posterPath,
    required this.isTv,
    this.overview,
    this.releaseDate,
  });
  final String?
  releaseDate; // "2007-06-28", used to sort a movie series in release order
  final int id;
  final String title;
  final int? year;
  final String? posterPath;
  final bool isTv;
  final String? overview;
}

/// A movie series on TMDB (for example "Transformers Collection").
class MovieCollection {
  const MovieCollection(
    this.id,
    this.name, {
    this.collectionIds = const [],
  });

  final int id;
  final String name;

  // Multiple TMDB collection IDs can represent one franchise in the app.
  final List<int> collectionIds;
}

/// One episode of a season, as TMDB lists it.
class TmdbEpisode {
  const TmdbEpisode({
    required this.number,
    required this.name,
    this.stillPath,
    this.overview,
    this.airDate,
    this.runtime,
  });
  final int number;
  final String name;
  final String? stillPath; // thumbnail, for example "/abc.jpg"
  final String? overview;
  final String? airDate;
  final int? runtime; // minutes

  Map<String, Object?> toJson() => {
    'n': number,
    'name': name,
    'still': stillPath,
    'overview': overview,
    'air': airDate,
    'runtime': runtime,
  };

  factory TmdbEpisode.fromJson(Map<String, dynamic> j) => TmdbEpisode(
    number: (j['n'] ?? j['episode_number']) as int,
    name: ((j['name']) as String?) ?? '',
    stillPath: (j['still'] ?? j['still_path']) as String?,
    overview: j['overview'] as String?,
    airDate: (j['air'] ?? j['air_date']) as String?,
    runtime: j['runtime'] as int?,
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
    final json = await _get('/${isTv ? 'tv' : 'movie'}/$id/images', {
      'api_key': apiKey,
      'include_image_language': 'en,null',
    });
    final posters = (json['posters'] as List?) ?? const [];
    return [
      for (final p in posters)
        if ((p as Map)['file_path'] is String) p['file_path'] as String,
    ].take(18).toList();
  }

  /// Overview, rating, genres and the best YouTube trailer key for the info popup.
  /// Returns a map with: overview, rating (double?), genres (List<String>), trailerKey (String?).
  Future<Map<String, dynamic>> titleInfo(String apiKey, int id, bool isTv) async {
    final t = isTv ? 'tv' : 'movie';
    final d = await _get('/$t/$id', {'api_key': apiKey});
    final v = await _get('/$t/$id/videos', {'api_key': apiKey});
    final vids = [
      for (final x in (v['results'] as List? ?? const []))
        if ((x as Map)['site'] == 'YouTube') x.cast<String, dynamic>(),
    ];
    // Prefer an official Trailer, then any Trailer, then a Teaser.
    Map<String, dynamic>? best;
    for (final pick in [
      (Map<String, dynamic> x) => x['type'] == 'Trailer' && x['official'] == true,
      (Map<String, dynamic> x) => x['type'] == 'Trailer',
      (Map<String, dynamic> x) => x['type'] == 'Teaser',
    ]) {
      for (final x in vids) {
        if (pick(x)) {
          best = x;
          break;
        }
      }
      if (best != null) break;
    }
    final rating = (d['vote_average'] as num?)?.toDouble();
    return {
      'overview': (d['overview'] as String?) ?? '',
      'rating': (rating == null || rating == 0) ? null : (rating * 10).round() / 10,
      'genres': [
        for (final g in (d['genres'] as List? ?? const [])) (g as Map)['name'] as String,
      ].take(3).toList(),
      'trailerKey': best?['key'] as String?,
    };
  }

  /// The poster TMDB currently lists for a title, or null when it has none.
  Future<String?> posterPathFor(String apiKey, int id, bool isTv) async {
    final json = await _get('/${isTv ? 'tv' : 'movie'}/$id', {
      'api_key': apiKey,
    });
    return json['poster_path'] as String?;
  }

  /// Searches movies. Returns null when TMDB has no result.
  /// Throws on network errors so the caller can fall back to offline behaviour.
  Future<TmdbMatch?> searchMovie(String apiKey, String title, int? year) async {
    // First try with the year from the file name.
    final withYear = await _get('/search/movie', {
      'api_key': apiKey,
      'query': title,
      if (year != null) 'year': '$year',
    });
    final best = _best(
      withYear,
      title,
      year,
      titleKey: 'title',
      dateKey: 'release_date',
    );
    // File names often carry a wrong year (for example "The Boss Baby (2021)" is the 2017 film).
    // When nothing with the same title came back, search again without the year.
    if (year != null &&
        (best == null ||
            _titleSimilarity(
                  normalizeTitle(title),
                  normalizeTitle(best.title),
                ) < 0.9)) {
      final noYear = await _get('/search/movie', {
        'api_key': apiKey,
        'query': title,
      });
      final alt = _best(
        noYear,
        title,
        year,
        titleKey: 'title',
        dateKey: 'release_date',
      );
      if (alt != null &&
          (best == null ||
              _titleSimilarity(
                    normalizeTitle(title),
                    normalizeTitle(alt.title),
                  ) >
                  _titleSimilarity(
                    normalizeTitle(title),
                    normalizeTitle(best.title),
                  )))
        return alt;
    }
    return best;
  }

  /// Searches TV series (episodes share their series' details).
  Future<TmdbMatch?> searchTv(String apiKey, String title) async {
    final json = await _get('/search/tv', {'api_key': apiKey, 'query': title});
    return _best(
      json,
      title,
      null,
      titleKey: 'name',
      dateKey: 'first_air_date',
    );
  }

  /// Where a title can legally be streamed, rented or bought in [region] (JustWatch data via TMDB).
  /// Tries movies first, then series. Returns null when TMDB does not know the title.
  Future<WatchInfo?> availability(
    String apiKey,
    String title,
    int? year,
    String region,
  ) async {
    for (final isTv in [false, true]) {
      final match = isTv
          ? await searchTv(apiKey, title)
          : await searchMovie(apiKey, title, year);
      if (match == null) continue;
      final json = await _get(
        '/${isTv ? 'tv' : 'movie'}/${match.id}/watch/providers',
        {'api_key': apiKey},
      );
      final forRegion =
          ((json['results'] as Map?)?[region.toUpperCase()] as Map?) ??
          const {};
      List<String> names(String key) => ((forRegion[key] as List?) ?? const [])
          .map((p) => (p as Map)['provider_name'] as String)
          .toList();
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

  /// When this device has no TMDB key, requests go through our own server, which holds one.
  /// Set by AppState while signed in. [proxyBase] is the server address, [proxyToken] the login token.
  String? proxyBase;
  String? proxyToken;

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, String> params,
  ) async {
    final hasKey = (params['api_key'] ?? '').isNotEmpty;
    final viaServer = !hasKey && proxyBase != null;
    if (!hasKey && !viaServer)
      throw Exception('No TMDB key and no server to ask');
    final query = {...params}..remove('api_key');
    final uri = viaServer
        ? Uri.parse('$proxyBase/tmdb$path').replace(queryParameters: query)
        : Uri.parse('$_base$path').replace(queryParameters: params);
    // A timeout stops a bad connection from freezing a scan.
    final res = await http
        .get(
          uri,
          headers: viaServer && proxyToken != null
              ? {'Authorization': 'Bearer $proxyToken'}
              : null,
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 401) throw Exception('TMDB rejected the API key');
    if (res.statusCode != 200) throw Exception('TMDB error ${res.statusCode}');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  TmdbMatch? _first(
    Map<String, dynamic> json, {
    required String titleKey,
    required String dateKey,
  }) => _best(json, '', null, titleKey: titleKey, dateKey: dateKey);

  /// Compares a search query with a candidate title without rewarding unrelated hits.
  /// Exact titles rank highest; subtitle/prefix variants are accepted; otherwise require
  /// most query words to appear in the candidate title.
  double _titleSimilarity(String wanted, String candidate) {
    if (wanted.isEmpty || candidate.isEmpty) return 0;
    if (wanted == candidate) return 1;
    if (candidate.contains(wanted) || wanted.contains(candidate)) return 0.9;
    final wantedWords = wanted.split(' ').where((w) => w.isNotEmpty).toSet();
    final candidateWords = candidate.split(' ').where((w) => w.isNotEmpty).toSet();
    if (wantedWords.isEmpty) return 0;
    final shared = wantedWords.intersection(candidateWords).length;
    return shared / wantedWords.length;
  }

  /// Picks the best of the first results: the same title wins, then the closest year,
  /// then TMDB's own order (most popular first). Plain "first result" picked sequels by mistake.
  TmdbMatch? _best(
    Map<String, dynamic> json,
    String query,
    int? year, {
    required String titleKey,
    required String dateKey,
  }) {
    final results = ((json['results'] as List?) ?? const []).take(10).toList();
    if (results.isEmpty) return null;
    final wanted = normalizeTitle(query);
    Map<String, dynamic>? pick;
    var pickScore = -1.0;
    for (var n = 0; n < results.length; n++) {
      final r = results[n] as Map<String, dynamic>;
      final date = (r[dateKey] as String?) ?? '';
      final y = date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null;
      final candidateTitle = normalizeTitle((r[titleKey] as String?) ?? '');
      final similarity = _titleSimilarity(wanted, candidateTitle);
      // Never assign an unrelated TMDB result just because it ranked first.
      if (wanted.isNotEmpty && similarity < 0.6) continue;
      var score = similarity * 10;
      if (year != null && y != null) {
        final d = (year - y).abs();
        score += d == 0 ? 3 : (d == 1 ? 1.5 : 0);
      }
      score -= n * 0.1; // keep TMDB's order as the tie-breaker
      if (score > pickScore) {
        pickScore = score;
        pick = r;
      }
    }
    // A search with no title-relevant candidate is a genuine miss, not a match.
    if (pick == null) return null;
    final r = pick;
    final date = (r[dateKey] as String?) ?? '';
    return TmdbMatch(
      id: r['id'] as int,
      title: (r[titleKey] as String?) ?? '',
      year: date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
      posterPath: r['poster_path'] as String?,
      overview: r['overview'] as String?,
      anime:
          ((r['genre_ids'] as List?)?.contains(16) ?? false) &&
          r['original_language'] == 'ja',
    );
  }

  /// Live search for the wishlist: movies and series that match what has been typed so far.
  Future<List<TmdbSuggestion>> searchMulti(String apiKey, String query) async {
    final json = await _get('/search/multi', {
      'api_key': apiKey,
      'query': query,
    });
    return _suggestions(json);
  }

  /// "Recommended" for the wishlist: what is trending this week.
  Future<List<TmdbSuggestion>> trending(String apiKey) async {
    final json = await _get('/trending/all/week', {'api_key': apiKey});
    return _suggestions(json);
  }

  List<TmdbSuggestion> _suggestions(Map<String, dynamic> json) {
    final out = <TmdbSuggestion>[];
    for (final r in (json['results'] as List?) ?? const []) {
      final m = r as Map<String, dynamic>;
      final type = m['media_type'];
      if (type != 'movie' && type != 'tv') continue; // skip people
      final isTv = type == 'tv';
      final date =
          (m[isTv ? 'first_air_date' : 'release_date'] as String?) ?? '';
      out.add(
        TmdbSuggestion(
          id: m['id'] as int,
          title: ((m[isTv ? 'name' : 'title']) as String?) ?? '',
          year: date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
          posterPath: m['poster_path'] as String?,
          isTv: isTv,
          overview: m['overview'] as String?,
        ),
      );
    }
    return out.take(8).toList();
  }

  /// The movie series a film belongs to, or null when it stands alone.
  Future<MovieCollection?> collectionOfMovie(String apiKey, int movieId) async {
    final json = await _get('/movie/$movieId', {'api_key': apiKey});
    final c = json['belongs_to_collection'];
    if (c is! Map) return null;
    return MovieCollection(c['id'] as int, (c['name'] as String?) ?? '');
  }

  /// Every film of a movie series, oldest release first (films without a date go last).
  Future<List<TmdbSuggestion>> collectionParts(
    String apiKey,
    int collectionId,
  ) async {
    final json = await _get('/collection/$collectionId', {'api_key': apiKey});
    final out = <TmdbSuggestion>[];
    for (final r in (json['parts'] as List?) ?? const []) {
      final m = r as Map<String, dynamic>;
      final date = (m['release_date'] as String?) ?? '';
      final title = (m['title'] as String?) ?? '';
      if (title.isEmpty) continue;
      out.add(
        TmdbSuggestion(
          id: m['id'] as int,
          title: title,
          year: date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null,
          posterPath: m['poster_path'] as String?,
          isTv: false,
          overview: m['overview'] as String?,
          releaseDate: date.isEmpty ? null : date,
        ),
      );
    }
    out.sort(
      (a, b) => (a.releaseDate ?? '9999').compareTo(b.releaseDate ?? '9999'),
    );
    return out;
  }

  /// Episode names, thumbnails and air dates for one season of a series.
  /// The season numbers a series has on TMDB (specials and empty, unaired seasons left out).
  Future<List<int>> seasonNumbers(String apiKey, int tvId) async {
    final json = await _get('/tv/$tvId', {'api_key': apiKey});
    return [
      for (final s in (json['seasons'] as List?) ?? const [])
        if (((s['season_number'] as num?) ?? 0) > 0 && ((s['episode_count'] as num?) ?? 0) > 0)
          (s['season_number'] as num).toInt(),
    ];
  }

  Future<List<TmdbEpisode>> seasonEpisodes(
    String apiKey,
    int tvId,
    int season,
  ) async {
    final json = await _get('/tv/$tvId/season/$season', {'api_key': apiKey});
    return [
      for (final e in (json['episodes'] as List?) ?? const [])
        TmdbEpisode.fromJson(e as Map<String, dynamic>),
    ];
  }

  /// Downloads poster bytes, or null if it fails.
  Future<List<int>?> downloadPoster(String posterPath) async {
    try {
      final res = await http
          .get(Uri.parse('$imageBase$posterPath'))
          .timeout(const Duration(seconds: 15));
      return res.statusCode == 200 ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }
}
