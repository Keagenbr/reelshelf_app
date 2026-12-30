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

/// What a lookup found, with a plain-words reason when it could not be read (shown by "Test connection").
class SegmentResult {
  const SegmentResult(this.segments, this.message, {this.status});
  final Segments? segments; // null = the answer could not be read (offline, server trouble)
  final String message;
  final int? status; // HTTP status of the last request, when there was one
}

class SegmentService {
  static const _host = 'api.theintrodb.org';

  /// Asks TheIntroDB. Returns [Segments] (empty when the database has nothing) or null when the
  /// answer could not be read, so the caller does not remember a miss.
  static Future<Segments?> fetch({
    required int tmdbId,
    required bool tv,
    int? season,
    int? episode,
    int? durationMs,
    String apiKey = '',
    http.Client? client,
  }) async =>
      (await lookup(
        tmdbId: tmdbId,
        tv: tv,
        season: season,
        episode: episode,
        durationMs: durationMs,
        apiKey: apiKey,
        client: client,
      ))
          .segments;

  /// The same lookup, with the reason for a failure.
  ///  - A key is sent when set. A refused key (401/403) is retried without it, because reading is public.
  ///  - 404 means "nothing known for this title".
  ///  - A busy server (429) or an error (5xx) and a dropped connection are retried once after a short wait.
  static Future<SegmentResult> lookup({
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
      final uri = Uri.https(_host, '/v4/media', {
        'tmdb_id': '$tmdbId',
        if (tv && season != null && episode != null) ...{'season': '$season', 'episode': '$episode'},
        if (durationMs != null && durationMs > 0) 'duration_ms': '$durationMs', // helps it pick the right cut
      });
      const base = {'Accept': 'application/json', 'User-Agent': 'Reelshelf'};
      // The key header is not spelled out anywhere public, so both common forms are sent.
      final keyed = {...base, if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey', if (apiKey.isNotEmpty) 'X-API-Key': apiKey};

      Future<http.Response> get(Map<String, String> h) => c.get(uri, headers: h).timeout(const Duration(seconds: 10));

      http.Response? res;
      Object? error;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          res = await get(keyed);
          if (apiKey.isNotEmpty && (res.statusCode == 401 || res.statusCode == 403)) {
            res = await get(base); // key refused: read without it
          }
          error = null;
          if (res.statusCode != 429 && res.statusCode < 500) break; // a usable answer
        } catch (e) {
          error = e;
        }
        if (attempt == 0) await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (res == null) return SegmentResult(null, 'Could not reach TheIntroDB (${error ?? 'no answer'}).');
      if (res.statusCode == 404) return const SegmentResult(Segments(), 'TheIntroDB is working, but has nothing for this title yet.', status: 404);
      if (res.statusCode == 429) return SegmentResult(null, 'TheIntroDB asked us to slow down (rate limit). Try again in a minute.', status: 429);
      if (res.statusCode != 200) {
        return SegmentResult(null, 'TheIntroDB answered with HTTP ${res.statusCode}.', status: res.statusCode);
      }
      final j = jsonDecode(res.body);
      if (j is! Map<String, dynamic>) return SegmentResult(null, 'TheIntroDB sent an answer the app does not understand.', status: 200);
      List<Seg> list(String k) => [
            for (final e in (j[k] as List? ?? const []))
              if (e is Map) Seg((e['start_ms'] as num?)?.toInt(), (e['end_ms'] as num?)?.toInt()),
          ];
      final seg = Segments(intro: list('intro'), recap: list('recap'), credits: list('credits'), preview: list('preview'));
      final n = seg.intro.length + seg.recap.length + seg.credits.length + seg.preview.length;
      return SegmentResult(seg, 'TheIntroDB is working: found $n marker${n == 1 ? '' : 's'}.', status: 200);
    } catch (e) {
      return SegmentResult(null, 'Could not read the answer from TheIntroDB ($e).');
    } finally {
      if (client == null) c.close();
    }
  }
}
