// Skip-segment timestamps (intro, recap, credits, preview) from TheIntroDB, a community database.
//
//   GET https://api.theintrodb.org/v4/media?tmdb_id=<id>[&season=<n>&episode=<n>][&duration_ms=<ms>]
//
// Reading needs no account. An optional API key (Settings) raises the request limits. A 404 means the
// database has nothing for that title. Times are in milliseconds; a null start means "from the beginning"
// and a null end means "until the end of the file".

import 'dart:convert';

import 'package:http/http.dart' as http;

/// One timed stretch of a video. [startMs] null = from the beginning, [endMs] null = to the end.
class Seg {
  const Seg(this.startMs, this.endMs);
  final int? startMs;
  final int? endMs;

  Map<String, Object?> toJson() => {'s': startMs, 'e': endMs};
  factory Seg.fromJson(Map<String, dynamic> j) => Seg(j['s'] as int?, j['e'] as int?);
}

/// All the stretches known for one film or episode.
class Segments {
  const Segments({this.intro = const [], this.recap = const [], this.credits = const [], this.preview = const []});

  final List<Seg> intro;
  final List<Seg> recap;
  final List<Seg> credits;
  final List<Seg> preview;

  bool get isEmpty => intro.isEmpty && recap.isEmpty && credits.isEmpty && preview.isEmpty;

  Map<String, Object?> toJson() => {
        'intro': [for (final s in intro) s.toJson()],
        'recap': [for (final s in recap) s.toJson()],
        'credits': [for (final s in credits) s.toJson()],
        'preview': [for (final s in preview) s.toJson()],
      };

  factory Segments.fromJson(Map<String, dynamic> j) {
    List<Seg> list(String k) => [
          for (final e in (j[k] as List? ?? const [])) Seg.fromJson((e as Map).cast<String, dynamic>()),
        ];
    return Segments(intro: list('intro'), recap: list('recap'), credits: list('credits'), preview: list('preview'));
  }
}

class SegmentService {
  /// Asks TheIntroDB. Returns [Segments] (empty when the database has nothing) or null when the
  /// answer could not be read (offline, server trouble), so the caller does not remember a miss.
  static Future<Segments?> fetch({
    required int tmdbId,
    required bool tv,
    int? season,
    int? episode,
    int? durationMs,
    String apiKey = '',
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    try {
      final uri = Uri.https('api.theintrodb.org', '/v4/media', {
        'tmdb_id': '$tmdbId',
        if (tv && season != null && episode != null) ...{'season': '$season', 'episode': '$episode'},
        if (durationMs != null && durationMs > 0) 'duration_ms': '$durationMs', // helps it pick the right cut
      });
      const base = {'Accept': 'application/json', 'User-Agent': 'Reelshelf'};

      // With a key first (more requests allowed). If the key is refused, ask again without it,
      // because reading is public.
      http.Response res;
      if (apiKey.isNotEmpty) {
        res = await c.get(uri, headers: {...base, 'Authorization': 'Bearer $apiKey'}).timeout(const Duration(seconds: 10));
        if (res.statusCode == 401 || res.statusCode == 403) {
          res = await c.get(uri, headers: base).timeout(const Duration(seconds: 10));
        }
      } else {
        res = await c.get(uri, headers: base).timeout(const Duration(seconds: 10));
      }

      if (res.statusCode == 404) return const Segments(); // nothing known for this title
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body);
      if (j is! Map<String, dynamic>) return null;
      List<Seg> list(String k) => [
            for (final e in (j[k] as List? ?? const []))
              if (e is Map) Seg((e['start_ms'] as num?)?.toInt(), (e['end_ms'] as num?)?.toInt()),
          ];
      return Segments(intro: list('intro'), recap: list('recap'), credits: list('credits'), preview: list('preview'));
    } catch (_) {
      return null;
    } finally {
      if (client == null) c.close();
    }
  }
}
