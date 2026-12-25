// Two-way sync between the Reelshelf watch list and the user's AniList anime list.
// Runs on THIS device (AniList blocks the shared Cloudflare server addresses, and the token stays here).
// It is a port of server/public/js/anilist.js, so both apps pair titles the same way.
//
// How titles are matched: AniList lists every season as its own entry ("Show", "Show Season 2").
// Reelshelf has one title with seasons. Both sides are reduced to a base title (season words
// removed), then seasons are paired by the season number in the AniList title or by start date.

import 'dart:convert';

import 'package:http/http.dart' as http;

const _gqlUrl = 'https://graphql.anilist.co';
const _tvFormats = ['TV', 'TV_SHORT', 'ONA'];
const _maxPushes = 25; // AniList allows about 90 requests a minute
const _maxSearches = 10;

const viewerQuery = 'query { Viewer { id name } }';
const _userQuery = r'query($n:String){ User(name:$n){ id name } }';

/// Looks up a public AniList profile by name. Returns {id, name}; throws a readable error when it does not exist.
Future<Map<String, dynamic>> aniListUser(
  String name, [
  http.Client? client,
]) async {
  if (!RegExp(r'^[A-Za-z0-9_]{2,20}$').hasMatch(name))
    throw Exception(
      'An AniList user name has 2 to 20 letters, digits or underscores.',
    );
  try {
    final d = await aniListQuery('', _userQuery, {'n': name}, client);
    return (d['User'] as Map).cast<String, dynamic>();
  } catch (e) {
    if ('$e'.toLowerCase().contains('not found'))
      throw Exception('No AniList user with that name.');
    rethrow;
  }
}

const _listQuery =
    r'''query($userId:Int){ MediaListCollection(userId:$userId,type:ANIME){ lists{ entries{
  mediaId status progress updatedAt
  media{ id format episodes seasonYear startDate{year month} title{romaji english native} synonyms } } } } }''';
const _searchQuery =
    r'''query($q:String){ Page(perPage:8){ media(search:$q,type:ANIME){
  id format episodes seasonYear startDate{year month} title{romaji english native} synonyms } } }''';
const _saveMutation =
    r'''mutation($mediaId:Int,$status:MediaListStatus,$progress:Int){
  SaveMediaListEntry(mediaId:$mediaId,status:$status,progress:$progress){ id status progress } }''';

/// Runs one GraphQL request. Throws an Exception with a readable message on failure.
Future<Map<String, dynamic>> aniListQuery(
  String token,
  String query, [
  Map<String, dynamic>? variables,
  http.Client? client,
]) async {
  final c = client ?? http.Client();
  try {
    final res = await c.post(
      Uri.parse(_gqlUrl),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token.isNotEmpty)
          'Authorization': 'Bearer $token', // a public profile needs no token
      },
      body: jsonEncode({'query': query, 'variables': variables ?? {}}),
    );
    Map<String, dynamic>? data;
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      /* not JSON */
    }
    final errors = (data?['errors'] as List?) ?? const [];
    final firstMessage = errors.isNotEmpty
        ? (errors.first as Map)['message'] as String?
        : null;
    if (res.statusCode == 401 ||
        (res.statusCode == 400 &&
            errors.any(
              (e) => RegExp(
                'invalid token',
                caseSensitive: false,
              ).hasMatch('${(e as Map)['message']}'),
            ))) {
      throw Exception('AniList rejected the login. Connect AniList again.');
    }
    if (res.statusCode == 429)
      throw Exception('AniList is busy. Try again in a minute.');
    if (res.statusCode < 200 || res.statusCode >= 300 || errors.isNotEmpty) {
      throw Exception(firstMessage ?? 'AniList error ${res.statusCode}');
    }
    return (data?['data'] as Map<String, dynamic>?) ?? {};
  } finally {
    if (client == null) c.close();
  }
}

// ---------- Title helpers ----------
// Common accented letters and what they become ("Pokémon" -> "pokemon"), so titles match AniList's spelling.
const _accents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'ā': 'a',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ē': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ī': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ō': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ū': 'u',
  'ý': 'y',
  'ÿ': 'y',
};

String aniNorm(String s) {
  var lower = s.toLowerCase().replaceAll('&', ' and ');
  _accents.forEach((from, to) => lower = lower.replaceAll(from, to));
  final plain = lower.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  return plain.startsWith('the ') ? plain.substring(4) : plain;
}

/// Title without season words, so every season of a show shares one base.
String aniBaseOf(String title) {
  return aniNorm(title)
      .replaceAll(RegExp(r'\b(season|part|cour)\s*\d+\b'), ' ')
      .replaceAll(RegExp(r'\b\d+(st|nd|rd|th)\s+season\b'), ' ')
      .replaceAll(RegExp(r'\b(the )?final season\b'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

int? _declaredSeason(Iterable<String> titles) {
  for (final t in titles) {
    final n = aniNorm(t);
    final m =
        RegExp(r'\bseason (\d+)\b').firstMatch(n) ??
        RegExp(r'\b(\d+)(?:st|nd|rd|th) season\b').firstMatch(n);
    if (m != null) return int.parse(m.group(1)!);
  }
  return null;
}

List<String> _variantsOf(Map<String, dynamic> media) {
  final t = (media['title'] as Map?) ?? const {};
  return [
    t['romaji'],
    t['english'],
    t['native'],
    ...((media['synonyms'] as List?) ?? const []),
  ].whereType<String>().where((s) => s.isNotEmpty).toList();
}

int _startKey(Map<String, dynamic> m) {
  final sd = (m['startDate'] as Map?) ?? const {};
  return ((sd['year'] ?? m['seasonYear'] ?? 9999) as int) * 100 +
      ((sd['month'] ?? 0) as int);
}

/// One AniList entry's worth of local files: a movie, or one season of a series.
class AniUnit {
  AniUnit(this.key, this.title, this.year, this.season, this.eps);
  final String key;
  final String title;
  final int? year;
  final int? season; // null for a movie
  final List<AniEp> eps; // oldest episode first
}

class AniEp {
  AniEp(this.key, this.ep);
  final String key; // the watch key used by the rest of the app
  final int ep;
}

/// What the library holds for one file; the sync only needs these fields.
class AniLocalFile {
  AniLocalFile({
    required this.title,
    required this.year,
    required this.season,
    required this.episode,
    required this.watchKey,
  });
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final String watchKey;
}

List<AniUnit> buildAniUnits(Iterable<AniLocalFile> files) {
  final units = <String, _Draft>{};
  for (final f in files) {
    final isTv = f.season != null;
    final key = isTv
        ? 'tv:${aniNorm(f.title)}:${f.season}'
        : 'movie:${aniNorm(f.title)}:${f.year ?? ''}';
    final d = units.putIfAbsent(
      key,
      () => _Draft(key, f.title, f.year, isTv ? f.season : null),
    );
    d.eps[f.watchKey] = f.episode ?? 1; // the same file counted once
  }
  return [
    for (final d in units.values)
      AniUnit(
        d.key,
        d.title,
        d.year,
        d.season,
        [for (final e in d.eps.entries) AniEp(e.key, e.value)]
          ..sort((a, b) => a.ep.compareTo(b.ep)),
      ),
  ];
}

class _Draft {
  _Draft(this.key, this.title, this.year, this.season);
  final String key;
  final String title;
  final int? year;
  final int? season;
  final Map<String, int> eps = {};
}

/// A local watch status (0 none, 1 watched, 2 to watch, 3 watching) and when it was set (ms).
class AniStatus {
  const AniStatus(this.status, this.updatedAt);
  final int status;
  final int updatedAt;
}

class AniWrite {
  AniWrite(this.key, this.status, this.updatedAt);
  final String key;
  final int status;
  final int updatedAt;
}

class AniSyncResult {
  AniSyncResult(this.pulled, this.pushed, this.unmatched, this.truncated);
  final int pulled;
  final int pushed;
  final List<String> unmatched;
  final bool truncated;
}

Map<String, dynamic>? _pickMedia(
  AniUnit unit,
  List<Map<String, dynamic>> medias,
) {
  final base = aniBaseOf(unit.title);
  final same = medias
      .where((m) => _variantsOf(m).any((v) => aniBaseOf(v) == base))
      .toList();
  if (unit.season == null) {
    final movies = same.where((m) => m['format'] == 'MOVIE').toList();
    for (final m in movies) {
      final y =
          (m['seasonYear'] ?? (m['startDate'] as Map?)?['year'] ?? 0) as int;
      if (unit.year != null && (y - unit.year!).abs() <= 1) return m;
    }
    return movies.isEmpty ? null : movies.first;
  }
  final tv = same.where((m) => _tvFormats.contains(m['format'])).toList()
    ..sort((a, b) {
      final c = _startKey(a).compareTo(_startKey(b));
      return c != 0 ? c : (a['id'] as int).compareTo(b['id'] as int);
    });
  for (final m in tv) {
    if (_declaredSeason(_variantsOf(m)) == unit.season) return m;
  }
  final numbered = tv
      .where((m) => _declaredSeason(_variantsOf(m)) != null)
      .length;
  if (unit.season == 1) {
    for (final m in tv) {
      if (_declaredSeason(_variantsOf(m)) == null) return m;
    }
    return tv.isEmpty ? null : tv.first;
  }
  return numbered == 0 && unit.season! - 1 < tv.length
      ? tv[unit.season! - 1]
      : null;
}

/// Syncs both ways. [watched] maps watch key -> local status. [writeWatched] stores the statuses pulled from AniList.
Future<AniSyncResult> runAniListSync({
  required String token,
  required int aniUserId,
  required List<AniUnit> units,
  required Map<String, AniStatus> watched,
  required Future<void> Function(List<AniWrite>) writeWatched,
  http.Client? client,
  bool push =
      true, // false for a public profile: only pull from AniList, never write to it
}) async {
  final data = await aniListQuery(token, _listQuery, {
    'userId': aniUserId,
  }, client);
  final lists =
      ((data['MediaListCollection'] as Map?)?['lists'] as List?) ?? const [];
  final entries = [
    for (final l in lists)
      ...((l as Map)['entries'] as List).cast<Map<String, dynamic>>(),
  ];
  final byMedia = {
    for (final e in entries) (e['media'] as Map)['id'] as int: e,
  };
  final listed = [
    for (final e in entries) (e['media'] as Map).cast<String, dynamic>(),
  ];

  final writes = <AniWrite>[];
  var pulled = 0, pushed = 0, searches = 0;
  var truncated = false;
  final unmatched = <String>[];

  for (final u in units) {
    var media = _pickMedia(u, listed);
    final entry = media == null ? null : byMedia[media['id']];
    final rows = [
      for (final e in u.eps)
        (key: e.key, ep: e.ep, cur: watched[e.key] ?? const AniStatus(0, 0)),
    ];
    final localAt = rows.fold<int>(
      0,
      (m, r) => r.cur.updatedAt > m ? r.cur.updatedAt : m,
    );
    final wCount = rows.where((r) => r.cur.status == 1).length;
    final planned = rows.where((r) => r.cur.status == 2).length;
    final anyLocal = rows.any((r) => r.cur.status != 0);

    // An anime that is not on the AniList list yet: look it up, but only when there is something to send.
    if (entry == null && anyLocal && (wCount > 0 || planned > 0)) {
      if (searches >= _maxSearches) {
        truncated = true;
        continue;
      }
      searches++;
      try {
        final found = await aniListQuery(token, _searchQuery, {
          'q': u.title,
        }, client);
        media = _pickMedia(
          u,
          (((found['Page'] as Map?)?['media'] as List?) ?? const [])
              .cast<Map<String, dynamic>>(),
        );
      } catch (_) {
        media = null;
      }
    }
    if (media == null) {
      unmatched.add('${u.title}${u.season != null ? ' S${u.season}' : ''}');
      continue;
    }

    final aStatus = entry?['status'] as String?;
    final aProgress = (entry?['progress'] as int?) ?? 0;
    final aAt = ((entry?['updatedAt'] as int?) ?? 0) * 1000;

    if (entry != null && (aAt > localAt || !anyLocal)) {
      // AniList is newer (or nothing is set locally yet): apply it to the local statuses.
      final stamp = aAt > 1 ? aAt : 1;
      final want = <String, int>{};
      if (aStatus == 'COMPLETED') {
        for (final r in rows) {
          want[r.key] = 1;
        }
      } else if (aStatus == 'CURRENT' || aStatus == 'REPEATING') {
        for (final r in rows) {
          want[r.key] = r.ep <= aProgress ? 1 : (r.ep == aProgress + 1 ? 3 : 0);
        }
      } else if (aStatus == 'PLANNING') {
        for (final r in rows) {
          want[r.key] = r.cur.status == 1 ? 1 : 2;
        }
      }
      for (final r in rows) {
        if (want.containsKey(r.key) && want[r.key] != r.cur.status) {
          writes.add(AniWrite(r.key, want[r.key]!, stamp));
          pulled++;
        }
      }
    } else if (push && anyLocal && localAt > aAt) {
      // Local is newer: send it to AniList.
      String status;
      int progress;
      if (wCount > 0 && wCount >= rows.length) {
        status = 'COMPLETED';
        progress = (media['episodes'] as int?) ?? rows.length;
      } else if (wCount > 0) {
        status = 'CURRENT';
        progress = wCount;
      } else if (planned > 0) {
        status = 'PLANNING';
        progress = 0;
      } else {
        continue; // only "watching" markers: nothing to report
      }
      if (status == aStatus && progress == aProgress) continue;
      if (pushed >= _maxPushes) {
        truncated = true;
        continue;
      }
      await aniListQuery(token, _saveMutation, {
        'mediaId': media['id'],
        'status': status,
        'progress': progress,
      }, client);
      pushed++;
    }
  }
  if (writes.isNotEmpty) await writeWatched(writes);
  return AniSyncResult(pulled, pushed, unmatched.take(15).toList(), truncated);
}
