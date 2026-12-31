// Plain data classes shared by the whole app.

enum MediaKind { movie, episode }

/// What the filename parser could work out from a file name.
class ParsedName {
  const ParsedName({
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.quality,
    required this.confidence,
  });

  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final String? quality;
  final double confidence; // 0.0 to 1.0

  // Anything with a season and episode number is a series episode.
  MediaKind get kind =>
      (season != null && episode != null) ? MediaKind.episode : MediaKind.movie;
}

/// One video file on the device (a movie, or one episode of a series).
class LibraryItem {
  LibraryItem({
    this.id,
    required this.path,
    required this.fileName,
    required this.title,
    this.year,
    required this.kind,
    this.season,
    this.episode,
    this.quality,
    this.tmdbId,
    this.posterLocal,
    this.overview,
    this.status = 0,
    required this.addedAt,
    this.confidence = 0.6,
    this.needsReview = false,
    this.anime = false,
  });

  int? id;
  final String path;
  final String fileName;
  String title;
  int? year;
  MediaKind kind;
  int? season;
  int? episode;
  String? quality;
  int? tmdbId;
  String? posterLocal; // poster image saved on disk so it works offline
  String? overview;
  // Not stored on the item: AppState fills it in from the synced `watched` table when loading.
  // Watch status: 0 = not set, 1 = watched, 2 = to watch, 3 = watching,
  // 4 = re-watch (watching it again now).
  int status;
  bool get watched => status == 1;
  set watched(bool v) => status = v ? 1 : 0;
  int addedAt; // milliseconds since epoch
  double confidence;
  bool needsReview;

  /// True when the person accepted or typed this match. The filename parser never scores above 0.9,
  /// so full confidence without a review flag means the match is settled.
  bool get confirmed => !needsReview && confidence >= 1.0;
  bool
  anime; // TMDB says Animation + Japanese (the user can override it per title)

  // Convert to a row for SQLite.
  Map<String, Object?> toMap() => {
    'id': id,
    'path': path,
    'file_name': fileName,
    'title': title,
    'year': year,
    'kind': kind.name,
    'season': season,
    'episode': episode,
    'quality': quality,
    'tmdb_id': tmdbId,
    'poster_local': posterLocal,
    'overview': overview,
    'added_at': addedAt,
    'confidence': confidence,
    'needs_review': needsReview ? 1 : 0,
    'anime': anime ? 1 : 0,
  };

  // Build an item back from a SQLite row.
  factory LibraryItem.fromMap(Map<String, Object?> m) => LibraryItem(
    id: m['id'] as int?,
    path: m['path'] as String,
    fileName: m['file_name'] as String,
    title: m['title'] as String,
    year: m['year'] as int?,
    kind: m['kind'] == 'episode' ? MediaKind.episode : MediaKind.movie,
    season: m['season'] as int?,
    episode: m['episode'] as int?,
    quality: m['quality'] as String?,
    tmdbId: m['tmdb_id'] as int?,
    posterLocal: m['poster_local'] as String?,
    overview: m['overview'] as String?,
    addedAt: m['added_at'] as int? ?? 0,
    confidence: (m['confidence'] as num?)?.toDouble() ?? 0.6,
    needsReview: (m['needs_review'] as int? ?? 0) == 1,
    anime: (m['anime'] as int? ?? 0) == 1,
  );
}

/// All files that belong to one title: a single movie, or every episode of a series.
class TitleGroup {
  TitleGroup(this.key, this.title, this.kind, this.items);

  final String key;
  final String title;
  final MediaKind kind;
  final List<LibraryItem>
  items; // series items are sorted by season then episode
  bool isAnime =
      false; // set by AppState: the user's override, else what TMDB said

  // Bonus videos (featurettes, deleted scenes ...) found in an "Extras"-style folder next to this
  // title's files. They are not counted as episodes or films and are listed on the details page.
  List<LibraryItem> extras = [];

  int? get year => items.first.year;

  String? get posterLocal {
    for (final i in items) {
      if (i.posterLocal != null) return i.posterLocal;
    }
    return null;
  }

  String? get overview {
    for (final i in items) {
      if (i.overview != null && i.overview!.isNotEmpty) return i.overview;
    }
    return null;
  }

  int get watchedCount => items.where((i) => i.watched).length;
  bool get allWatched => watchedCount == items.length;

  // One status for the whole title: Watched when every file is, Re-watch while any file is still
  // being watched again, Watching when some are watched or one is marked so, To watch when marked and nothing is started, otherwise 0.
  int get status {
    if (items.isNotEmpty && allWatched) return 1;
    if (items.any((i) => i.status == 4)) return 4; // checked before Watching: a re-watch is part done
    if (watchedCount > 0 || items.any((i) => i.status == 3)) return 3;
    if (items.any((i) => i.status == 2)) return 2;
    return 0;
  }

  // The first episode (or the movie) the user has not watched yet.
  LibraryItem? get nextUnwatched {
    for (final i in items) {
      if (!i.watched) return i;
    }
    return null;
  }

  int get latestSeason =>
      items.map((i) => i.season ?? 0).fold(0, (a, b) => a > b ? a : b);
}

/// A title the user wants, tracked until a matching file appears on the device.
enum WishStatus { wanted, downloading, downloaded }

class WishlistEntry {
  WishlistEntry({
    required this.uid,
    required this.title,
    this.year,
    this.status = WishStatus.wanted,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  // Random id made on the device. The server and other devices use it to recognise the same entry.
  final String uid;
  String title;
  int? year;
  WishStatus status;
  final int createdAt;
  // Last time this entry changed. The newest change wins when devices sync.
  int updatedAt;
  // A deleted entry is kept (hidden) so the delete can reach the other devices.
  bool deleted;

  Map<String, Object?> toMap() => {
    'uid': uid,
    'title': title,
    'year': year,
    'status': status.name,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'deleted': deleted ? 1 : 0,
  };

  factory WishlistEntry.fromMap(Map<String, Object?> m) => WishlistEntry(
    uid: m['uid'] as String,
    title: m['title'] as String,
    year: m['year'] as int?,
    status: WishStatus.values.firstWhere(
      (s) => s.name == m['status'],
      orElse: () => WishStatus.wanted,
    ),
    createdAt: m['created_at'] as int? ?? 0,
    updatedAt: m['updated_at'] as int? ?? 0,
    deleted: (m['deleted'] as int? ?? 0) == 1,
  );

  // Shape used by the server API.
  Map<String, Object?> toApi() => {
    'uid': uid,
    'title': title,
    'year': year,
    'status': status.name,
    'updatedAt': updatedAt,
    'deleted': deleted,
  };

  factory WishlistEntry.fromApi(Map<String, dynamic> j) => WishlistEntry(
    uid: j['uid'] as String,
    title: j['title'] as String,
    year: j['year'] as int?,
    status: WishStatus.values.firstWhere(
      (s) => s.name == j['status'],
      orElse: () => WishStatus.wanted,
    ),
    createdAt: j['updatedAt'] as int,
    updatedAt: j['updatedAt'] as int,
    deleted: j['deleted'] == true,
  );
}

/// One "watched" flag, keyed by title so it follows the user between devices.
class WatchedFlag {
  // [watched] is the old yes/no form; [status] is the new one (see LibraryItem.status).
  const WatchedFlag(this.key, bool watched, this.updatedAt, {int? status})
    : status = status ?? (watched ? 1 : 0);

  final String key;
  final int status;
  final int updatedAt;
  bool get watched => status == 1;
}

/// Names of the watch statuses, in the order they are offered in menus.
const watchStatusOptions = <int, String>{
  2: 'To watch',
  3: 'Watching',
  1: 'Watched',
  4: 'Re-watch',
};
String watchStatusLabel(int s) => watchStatusOptions[s] ?? 'Set status';
