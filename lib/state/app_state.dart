// The single source of truth for the UI. Screens read from here with
// context.watch<AppState>() and call its methods when the user does something.
// It also keeps the wishlist, watched flags and profile in step with the private server.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/download_models.dart';
import '../core/filename_parser.dart';
import '../core/models.dart';
import '../core/remote_downloads.dart';
import '../core/rename.dart';
import '../core/user_profile.dart';
import '../data/api_client.dart';
import '../data/database.dart';
import '../data/tmdb_client.dart';
import '../services/anilist_service.dart';
import '../services/chapter_reader.dart';
import '../services/crash_log.dart';
import '../services/android_access.dart';
import '../services/metadata_service.dart';
import '../services/poster_service.dart';
import '../services/scanner.dart';
import '../services/segment_service.dart';
import '../services/update_service.dart';
import '../services/settings_store.dart';
import 'download_manager.dart';

/// The key a watched flag is saved under. It uses the title, not the file path, so the flag
/// survives a re-download and follows the user to their other devices.
String watchKey(LibraryItem i) => i.kind == MediaKind.episode
    ? 'tv:${normalizeTitle(i.title)}:${i.season}:${i.episode}'
    : 'movie:${normalizeTitle(i.title)}:${i.year ?? ''}';

/// The key of the title group a file belongs to: one per movie, one per series.
/// Also used as the key for hand-picked posters.
String groupKeyOf(LibraryItem i) {
  // Files TMDB says are the same film/series share one key (one tile), even when their names
  // or years differ (for example "The Boss Baby (2021)" and "The Boss Baby (2017)").
  final canon = i.tmdbId == null
      ? null
      : _canonKeys['${i.kind.name}:${i.tmdbId}'];
  if (canon != null) return canon;
  return _rawKeyOf(i);
}

String _rawKeyOf(LibraryItem i) => i.kind == MediaKind.episode
    ? 'tv:${normalizeTitle(i.title)}'
    : 'movie:${normalizeTitle(i.title)}:${i.year ?? ''}';

/// "movie:<tmdbId>" / "episode:<tmdbId>" -> the one group key used for all files with that id.
/// Rebuilt every time the library is grouped.
final Map<String, String> _canonKeys = {};

/// What renaming a title did: the message to show, and the title's new key
/// (the details screen needs it because the key contains the name).
class RenameResult {
  const RenameResult(this.newKey, this.message);
  final String newKey;
  final String message;
}

class AppState extends ChangeNotifier {
  final AppDatabase db = AppDatabase();
  final SettingsStore settings = SettingsStore();
  final TmdbClient tmdb = TmdbClient();
  final Scanner _scanner = Scanner();
  late final PosterService _posters = PosterService(db, tmdb);
  late final MetadataService _metadata = MetadataService(db, tmdb, _posters);

  /// Torrent downloads for this device (Android only; other systems never start it).
  late final DownloadManager downloads = DownloadManager(
    db: db,
    settings: settings,
    onFinished: scan,
    onCompleted: _onDownloadDone,
  );

  List<LibraryItem> items = [];
  List<TitleGroup> groups = [];
  UserProfile profile = const UserProfile();

  // Every wishlist row, including hidden deleted ones that still need to sync.
  List<WishlistEntry> _allWishes = [];
  Map<String, WatchedFlag> _watched = {};
  // Hand-picked posters by title-group key (see PosterService).
  Map<String, String> _posterOverrides = {};

  // Progress of "refresh all posters" for the settings screen.
  bool postersRefreshing = false;
  int postersDone = 0;
  int postersTotal = 0;

  // Progress of "Refresh cached data" for the settings screen.
  bool cacheRefreshing = false;
  int cacheDone = 0;
  int cacheTotal = 0;
  String?
  cacheRefreshMessage; // result of the last refresh, shown under the button

  bool ready = false;
  bool scanning = false;
  bool _rescanQueued = false; // a rescan was requested while a scan was running
  int filesFound = 0;
  int filesProcessed = 0;

  // Sync state shown in the profile screen.
  ApiClient? _api;
  Timer? _syncTimer;
  Timer? _reportTimer; // phones only: sends the download status
  String? _reportSig; // the last report sent, so an unchanged list is not sent again
  DateTime _reportedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _reporting = false;
  String _reportStatusSig = ''; // which downloads exist and their states, as last reported

  // Other devices' library lists, kept between refreshes so that only the changed ones are fetched again.
  final Map<String, Map<String, dynamic>> _remoteLibCache = {};
  int _libPullSince = 0; // the server's time at the last look (not saved: a restart looks at everything once)
  ApiClient? _libCacheApi; // the client the cache belongs to: a different sign-in clears it
  bool syncing = false;
  bool _syncQueued = false; // a change arrived while a sync was running
  String? syncError;

  /// Wishlist entries the user can see, newest first.
  List<WishlistEntry> get wishlist =>
      _allWishes.where((w) => !w.deleted).toList();

  /// Why start-up failed (null when it did not). Shown on screen instead of an endless spinner.
  String? initError;

  /// Called once at start-up from main.dart. Never throws: if the database or settings cannot be opened,
  /// the problem is written to the crash log and shown on screen, with a Retry button.
  Future<void> init() async {
    initError = null;
    try {
      // The timeout turns a silent hang (seen on a Windows install) into a readable error.
      await _openStorage().timeout(const Duration(seconds: 30));
    } catch (e, st) {
      initError = '$e';
      CrashLog.instance.record('startup', '$e', '$st');
      notifyListeners();
      return;
    }
    await _finishInit();
  }

  // Opens the database and settings and loads the library into memory.
  Future<void> _openStorage() async {
    await db.open();
    await settings.load();
    await _seedDefaultFolders();
    profile = settings.profile;
    await _load();
  }

  Future<void> _finishInit() async {
    downloads.addListener(_onDownloadsChanged); // progress redraws screens; partial files leave the library
    ready = true;
    notifyListeners();
    unawaited(downloads.init()); // starting the torrent engine can take a moment
    if (_api != null) syncNow(); // login finished before the database was ready
    if (settings.autoScan) scan(); // fire and forget
    // Phones report their downloads so the computer can show them.
    if (DownloadManager.supported) {
      _reportTimer = Timer.periodic(const Duration(seconds: 10), (_) => _reportDownloads());
    }
    _loadAniCache();
    // Anime list: refresh AniList and the other devices' libraries every time the app opens (quiet, errors ignored).
    if (!settings.offlineMode) unawaited(refreshAnime().then((_) {}, onError: (_) {}));
    if (!settings.offlineMode) unawaited(checkUpdate()); // quiet: only shows a banner when there is something new
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _reportTimer?.cancel();
    downloads.removeListener(_onDownloadsChanged);
    downloads.dispose();
    super.dispose();
  }

  // On first run, point the scanner at sensible folders for each platform.
  Future<void> _seedDefaultFolders() async {
    if (settings.folders.isNotEmpty) return;
    // Windows and Linux: start with the user's Downloads folder; more can be added in Settings.
    final defaults = <String>[];
    if (Platform.isAndroid) {
      // The phone starts with no folders: the person adds the ones they want in Settings.
    } else {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) defaults.add(downloads.path);
    }
    settings.folders = defaults;
  }

  // Read everything from the database into memory, without telling the UI.
  // The unfinished-download paths the library was last built with. A change rebuilds the library.
  String _partialSig = '';

  bool _isPartial(String path, Set<String> partial) =>
      partial.any((x) => path == x || p.isWithin(x, path)) || downloads.looksLikeActive(path);

  // Download progress redraws the screens; when a file starts or stops being "partial" the library
  // is rebuilt too, so the title moves between Downloads and the library at the right moment.
  void _onDownloadsChanged() {
    final sig = downloads.partialPaths.join('|');
    if (sig != _partialSig) {
      _partialSig = sig;
      unawaited(_reload());
    } else {
      notifyListeners();
    }
  }

  Future<void> _load() async {
    _allWishes = await db.allWishlist();
    _watched = {for (final f in await db.allWatched()) f.key: f};
    _posterOverrides = await db.allPosterOverrides();
    // Files that are still downloading are not part of the library yet.
    final partial = downloads.partialPaths;
    _partialSig = partial.join('|');
    items = (await db.allItems()).where((i) => !_isPartial(i.path, partial)).toList();
    for (final i in items) {
      i.status = _watched[watchKey(i)]?.status ?? 0;
      // A hand-picked poster always wins over the downloaded one.
      final custom = _posterOverrides[groupKeyOf(i)];
      if (custom != null) i.posterLocal = custom;
    }
    groups = _buildGroups(items);
    unawaited(_loadFileDates());
    unawaited(
      _loadCollections(),
    ); // movie-series grouping fills in as lookups finish
  }

  // ---- AniList (runs on this device) ----

  /// Pulls anime watch status from a public AniList profile (read only; nothing is written to AniList).
  Future<AniSyncResult> syncAniList(String token, int aniUserId) async {
    final files = [
      for (final g in groups)
        if (g.isAnime)
          for (final i in g.items)
            AniLocalFile(
              title: i.title,
              year: i.year,
              season: i.kind == MediaKind.episode ? (i.season ?? 1) : null,
              episode: i.episode,
              watchKey: watchKey(i),
            ),
    ];
    final units = buildAniUnits(files);
    return runAniListSync(
      token: token,
      aniUserId: aniUserId,
      units: units,
      push: false,
      watched: {
        for (final f in _watched.values)
          f.key: AniStatus(f.status, f.updatedAt),
      },
      writeWatched: (list) async {
        final flags = [
          for (final w in list)
            WatchedFlag(w.key, false, w.updatedAt, status: w.status),
        ];
        for (final f in flags) {
          _watched[f.key] = f;
        }
        await db.saveWatched(flags);
        _scheduleSync(); // share the pulled statuses with the server and other devices
        await _reload();
      },
    );
  }

  // ---- File dates (for "Download date" sorting) ----
  final Map<String, int> _fileDates = {}; // file path -> last modified (ms since epoch)

  /// When the files of [g] were downloaded (the newest file's modified time), or 0 when unknown.
  int downloadDateOf(TitleGroup g) {
    var best = 0;
    for (final i in g.items) {
      final d = _fileDates[i.path] ?? 0;
      if (d > best) best = d;
    }
    return best;
  }

  // Reads the modified time of every file once (in the background), then refreshes the screen.
  Future<void> _loadFileDates() async {
    var changed = false;
    for (final i in List<LibraryItem>.of(items)) {
      if (_fileDates.containsKey(i.path)) continue;
      try {
        _fileDates[i.path] = (await File(i.path).lastModified()).millisecondsSinceEpoch;
        changed = true;
      } catch (_) {
        _fileDates[i.path] = 0; // file not reachable: sorts last
      }
    }
    if (changed) notifyListeners();
  }

  // ---- Movie series (TMDB collections) ----
  // Films that belong to the same series are shown as ONE tile in the library.
  final Map<int, MovieCollection> _colByMovie =
      {}; // film's TMDB id -> its series (only films that have one)
  final Set<int> _colChecked = {}; // films already looked up this session
  bool _colBusy = false;

  /// The series this movie group belongs to, or null (also null until the lookup has finished).
  MovieCollection? collectionOfGroup(TitleGroup g) {
    // 1. Folders first: films stored together ("Sonic Collection/...") form a series.
    final byFolder = _folderCollectionOf(g);
    if (byFolder != null) return byFolder;
    // 2. Otherwise the series TMDB knows about.
    final raw = _rawCollectionOfGroup(g);
    if (raw == null) return null;

    // TMDB currently splits Hunger Games films across the original collection
    // and a separate prequel collection. Present both as one app-level franchise.
    if (_isHungerGamesCollection(raw)) {
      final ids = <int>{
        raw.id,
        for (final c in _colByMovie.values)
          if (_isHungerGamesCollection(c)) c.id,
        for (final c in _colByGroup.values)
          if (_isHungerGamesCollection(c)) c.id,
      }.toList()
        ..sort();
      return MovieCollection(
        131635, // Stable app grouping key; this is the original TMDB collection ID.
        'The Hunger Games',
        collectionIds: ids,
      );
    }
    return raw;
  }

  // ---- Series from folders and file names ----
  // Words in a folder name that say "these films belong together".
  static const _seriesWords = [
    'collection', 'saga', 'trilogy', 'quadrilogy', 'franchise', 'anthology', 'film series', 'movie series',
  ];
  List<TitleGroup>? _folderColRef; // the group list the cache below was built from
  final Map<String, MovieCollection> _folderColByGroup = {};

  /// The folder-based series of [g], or null. Built once per library load.
  MovieCollection? _folderCollectionOf(TitleGroup g) {
    if (g.kind != MediaKind.movie) return null;
    if (!identical(_folderColRef, groups)) {
      _folderColRef = groups;
      _rebuildFolderCollections();
    }
    return _folderColByGroup[g.key];
  }

  // First words of a title, without a leading "the/a/an", for comparing names.
  static List<String> _nameWords(String title) {
    final w = normalizeTitle(title).split(' ').where((x) => x.isNotEmpty).toList();
    if (w.length > 1 && const {'the', 'a', 'an'}.contains(w.first)) w.removeAt(0);
    return w;
  }

  // Longest run of leading words shared by every title ("sonic the hedgehog" for the three Sonic films).
  static List<String> _commonWords(List<String> titles) {
    final lists = titles.map(_nameWords).toList();
    var common = lists.first;
    for (final l in lists.skip(1)) {
      var n = 0;
      while (n < common.length && n < l.length && common[n] == l[n]) {
        n++;
      }
      common = common.sublist(0, n);
    }
    return common;
  }

  String _titleCase(String s) => s
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  void _rebuildFolderCollections() {
    _folderColByGroup.clear();
    final roots = {for (final f in settings.folders) p.normalize(f)};
    // Folder -> the films stored somewhere inside it. Library roots themselves never count: they
    // hold everything, and so does the download folder.
    final byFolder = <String, Map<String, TitleGroup>>{};
    for (final g in groups) {
      if (g.kind != MediaKind.movie) continue;
      for (final i in g.items) {
        var dir = p.dirname(i.path);
        while (!roots.contains(p.normalize(dir)) && p.dirname(dir) != dir) {
          byFolder.putIfAbsent(dir, () => {})[g.key] = g;
          dir = p.dirname(dir);
        }
      }
    }
    // Deepest folders first, so a film joins the closest folder that holds a series.
    final folders = byFolder.keys.toList()
      ..sort((a, b) => p.split(b).length.compareTo(p.split(a).length));
    for (final dir in folders) {
      final members = byFolder[dir]!.values.where((g) => !_folderColByGroup.containsKey(g.key)).toList();
      if (members.length < 2) continue;
      final folderName = p.basename(dir);
      final lower = folderName.toLowerCase();
      final named = _seriesWords.any(lower.contains);
      final common = _commonWords([for (final g in members) g.title]);
      final shared = common.join(' ');
      // Accept a folder called "... Collection", or one whose films all start with the same name.
      if (!named && shared.length < 4) continue;
      // Reuse the TMDB series id when the films have one, so the full film list still loads.
      MovieCollection? tmdbCol;
      for (final g in members) {
        tmdbCol ??= _rawCollectionOfGroup(g);
      }
      final name = named
          ? folderName
              .replaceAll(RegExp(r'\b(collection|saga|trilogy|franchise|anthology)\b', caseSensitive: false), '')
              .replaceAll(RegExp(r'[\s._-]+$|^[\s._-]+'), '')
          : _titleCase(shared);
      final id = tmdbCol?.id ?? -(dir.hashCode.abs() + 1); // negative: not a TMDB id
      final col = MovieCollection(
        id,
        name.isEmpty ? (tmdbCol?.name ?? folderName) : '$name Collection',
        collectionIds: tmdbCol?.collectionIds ?? const [],
      );
      for (final g in members) {
        _folderColByGroup[g.key] = col;
      }
    }
  }

  // Keep the actual TMDB collection for validation and collection-cache lookups.
  MovieCollection? _rawCollectionOfGroup(TitleGroup g) {
    if (g.kind != MediaKind.movie) return null;
    final id = g.items.first.tmdbId;
    return (id == null ? null : _colByMovie[id]) ?? _colByGroup[g.key];
  }

  bool _isHungerGamesCollection(MovieCollection collection) =>
      collection.name.toLowerCase().contains('hunger games');

  // Films whose TMDB id is missing or wrong are placed in their series by title instead (group key -> series).
  final Map<String, MovieCollection> _colByGroup = {};

  /// True when [g] is the film [p] (same title, year within one).
  bool sameFilm(TitleGroup g, TmdbSuggestion p) {
    if (normalizeTitle(g.title) != normalizeTitle(p.title)) return false;
    final gy = g.year, py = p.year;
    return gy == null || py == null || (gy - py).abs() <= 1;
  }

  /// Checks every film against the real film list of its series. A film that TMDB filed under the wrong series is
  /// moved out, and a film with no (or a wrong) id is put into the series that lists a film with its title.
  Future<bool> _verifyCollections() async {
    var changed = false;
    // Distinct series known so far, with their film lists.
    final cols = <int, MovieCollection>{
      for (final c in _colByMovie.values) c.id: c,
    };
    final parts = <int, List<TmdbSuggestion>>{
      for (final c in cols.values) c.id: await collectionPartsOf(c.id),
    };
    for (final g in List<TitleGroup>.of(groups)) {
      if (g.kind != MediaKind.movie) continue;
      final id = g.items.first.tmdbId;
      final cur = _rawCollectionOfGroup(g);
      // 1. Wrong series: the series does not list this film (by id or by title).
      if (cur != null) {
        final list = parts[cur.id] ?? const <TmdbSuggestion>[];
        final listed = list.isEmpty || list.any((x) => x.id == id || sameFilm(g, x));
        if (listed) continue;
        if (id != null) _colByMovie.remove(id);
        _colByGroup.remove(g.key);
        changed = true;
      }
      // 2. No series: look for a series that lists a film with this title.
      for (final c in cols.values) {
        if ((parts[c.id] ?? const <TmdbSuggestion>[]).any((x) => sameFilm(g, x))) {
          _colByGroup[g.key] = c;
          changed = true;
          break;
        }
      }
    }
    return changed;
  }

  Future<void> _loadCollections() async {
    if (_colBusy) return;
    _colBusy = true;
    var changed = false;
    try {
      for (final g in List<TitleGroup>.of(groups)) {
        if (g.kind != MediaKind.movie) continue;
        final id = g.items.first.tmdbId;
        if (id == null || _colChecked.contains(id)) continue;
        final cached = await db.cacheGet('col:$id');
        MovieCollection? c;
        if (cached != null) {
          final d = jsonDecode(cached) as Map<String, dynamic>;
          if (d['id'] != null)
            c = MovieCollection(d['id'] as int, (d['name'] as String?) ?? '');
        } else if (_canUseTmdb) {
          try {
            c = await tmdb.collectionOfMovie(settings.tmdbKey, id);
            // "none" is stored too, so a standalone film is not asked about again.
            await db.cachePut(
              'col:$id',
              jsonEncode(
                c == null ? {'none': 1} : {'id': c.id, 'name': c.name},
              ),
            );
          } catch (_) {
            continue; // offline: try again next time
          }
        } else {
          continue;
        }
        _colChecked.add(id);
        if (c != null) {
          _colByMovie[id] = c;
          changed = true;
        }
      }
      if (await _verifyCollections()) changed = true;
    } finally {
      _colBusy = false;
    }
    if (changed) {
      notifyListeners();
      _scheduleSync(); // publish the series info so other devices can group the films too
    }
  }

  /// Combines multiple TMDB collection lists into one franchise list.
  /// Duplicate films are removed by TMDB movie ID and sorted by release date.
  Future<List<TmdbSuggestion>> collectionPartsFor(
    MovieCollection collection,
  ) async {
    // A negative id is a series made from folders: TMDB has no film list for it.
    if (collection.id < 0 && collection.collectionIds.isEmpty) return const [];
    final ids = collection.collectionIds.isEmpty
        ? <int>[collection.id]
        : collection.collectionIds;
    final lists = await Future.wait(ids.map(collectionPartsOf));
    final byId = <int, TmdbSuggestion>{
      for (final part in lists.expand((parts) => parts)) part.id: part,
    };
    final combined = byId.values.toList()
      ..sort(
        (a, b) => (a.releaseDate ?? '9999').compareTo(
          b.releaseDate ?? '9999',
        ),
      );
    return combined;
  }

  /// Why the last full-series list could not be loaded (null when it loaded fine). Shown in the series sheet.
  String? collectionError;

  /// The films of a series in release order (cached).
  Future<List<TmdbSuggestion>> collectionPartsOf(int collectionId) async {
    final key = 'colp:$collectionId';
    final cached = await db.cacheGet(key);
    if (cached != null)
      return [
        for (final e in jsonDecode(cached) as List)
          _sugFromJson(e as Map<String, dynamic>),
      ];
    if (!_canUseTmdb) {
      collectionError = settings.offlineMode
          ? 'Offline mode is on, so the full list cannot be loaded. Showing only the films in your library.'
          : 'TMDB lookups are off or there is no key/sign-in yet. Showing only the films in your library.';
      return const [];
    }
    try {
      final parts = await tmdb.collectionParts(settings.tmdbKey, collectionId);
      if (parts.isNotEmpty) {
        collectionError = null;
        await db.cachePut(
          key,
          jsonEncode([for (final p in parts) _sugToJson(p)]),
        );
      }
      return parts;
    } catch (e) {
      collectionError = 'Could not reach TMDB ($e). Check your connection and tap Retry.';
      return const [];
    }
  }

  Map<String, Object?> _sugToJson(TmdbSuggestion s) => {
    'id': s.id,
    'title': s.title,
    'year': s.year,
    'poster': s.posterPath,
    'date': s.releaseDate,
  };
  TmdbSuggestion _sugFromJson(Map<String, dynamic> j) => TmdbSuggestion(
    id: j['id'] as int,
    title: j['title'] as String,
    year: j['year'] as int?,
    posterPath: j['poster'] as String?,
    isTv: false,
    releaseDate: j['date'] as String?,
  );

  /// For live search: if one of the top movie hits belongs to a series, that series in release order.
  Future<({String name, List<TmdbSuggestion> parts})?> franchiseFor(
    List<TmdbSuggestion> hits,
  ) async {
    if (!_canUseTmdb) return null;
    for (final h in hits.where((x) => !x.isTv).take(3)) {
      try {
        final cached = await db.cacheGet('col:${h.id}');
        MovieCollection? c;
        if (cached != null) {
          final d = jsonDecode(cached) as Map<String, dynamic>;
          if (d['id'] != null)
            c = MovieCollection(d['id'] as int, (d['name'] as String?) ?? '');
        } else {
          c = await tmdb.collectionOfMovie(settings.tmdbKey, h.id);
          await db.cachePut(
            'col:${h.id}',
            jsonEncode(c == null ? {'none': 1} : {'id': c.id, 'name': c.name}),
          );
        }
        if (c == null) continue;
        final parts = await collectionPartsOf(c.id);
        if (parts.length > 1) return (name: c.name, parts: parts);
      } catch (_) {
        // try the next hit
      }
    }
    return null;
  }

  Future<void> _reload() async {
    await _load();
    notifyListeners();
  }

  // One group per movie, and one per series (all its episodes together).
  // Folder names that hold bonus material for the title next to them.
  static const _extrasFolders = {
    'featurettes', 'featurette', 'extras', 'extra', 'bonus', 'bonus features', 'bonus content',
    'behind the scenes', 'deleted scenes', 'special features', 'trailers', 'interviews',
    'making of', 'shorts', 'scenes',
  };

  // The folder that holds the title when [i] sits inside an extras folder (null otherwise).
  String? _extrasHostDir(LibraryItem i, Set<String> roots) {
    var dir = p.dirname(i.path);
    while (!roots.contains(p.normalize(dir)) && p.dirname(dir) != dir) {
      if (_extrasFolders.contains(p.basename(dir).toLowerCase())) return p.dirname(dir);
      dir = p.dirname(dir);
    }
    return null;
  }

  List<TitleGroup> _buildGroups(List<LibraryItem> allItems) {
    // Videos inside "Featurettes", "Extras" ... folders belong to the title in the folder above.
    // They are taken out of the normal grouping and attached to that title afterwards.
    final roots = {for (final f in settings.folders) p.normalize(f)};
    final extraHost = <LibraryItem, String>{};
    for (final i in allItems) {
      if (i.kind != MediaKind.movie) continue;
      final host = _extrasHostDir(i, roots);
      if (host != null) extraHost[i] = host;
    }
    final all = [for (final i in allItems) if (!extraHost.containsKey(i)) i];

    // Pick one stable key per TMDB id (the alphabetically first name), so duplicates merge.
    _canonKeys.clear();
    for (final i in all) {
      if (i.tmdbId == null) continue;
      final k = '${i.kind.name}:${i.tmdbId}';
      final raw = _rawKeyOf(i);
      final cur = _canonKeys[k];
      if (cur == null || raw.compareTo(cur) < 0) _canonKeys[k] = raw;
    }
    final map = <String, List<LibraryItem>>{};
    for (final i in all) {
      map.putIfAbsent(groupKeyOf(i), () => []).add(i);
    }
    final result = <TitleGroup>[];
    map.forEach((key, list) {
      if (list.first.kind == MediaKind.episode) {
        list.sort((a, b) {
          final s = (a.season ?? 0).compareTo(b.season ?? 0);
          return s != 0 ? s : (a.episode ?? 0).compareTo(b.episode ?? 0);
        });
      }
      final g = TitleGroup(key, list.first.title, list.first.kind, list);
      g.isAnime = settings.animeOverrides[key] ?? list.any((i) => i.anime);
      result.add(g);
    });
    // Attach each extra to the title that has files in its host folder (the one with most files wins).
    // With no such title the video stays a normal library entry.
    final stray = <LibraryItem>[];
    for (final e in extraHost.entries) {
      TitleGroup? best;
      var bestCount = 0;
      for (final g in result) {
        final n = g.items.where((i) => p.isWithin(e.value, i.path)).length;
        if (n > bestCount) {
          best = g;
          bestCount = n;
        }
      }
      if (best != null) {
        best.extras.add(e.key);
      } else {
        stray.add(e.key);
      }
    }
    for (final g in result) {
      g.extras.sort((a, b) => a.fileName.compareTo(b.fileName));
    }
    for (final i in stray) {
      final g = TitleGroup(groupKeyOf(i), i.title, i.kind, [i]);
      g.isAnime = settings.animeOverrides[g.key] ?? i.anime;
      result.add(g);
    }
    // Newest additions first.
    int newest(TitleGroup g) => g.items.map((i) => i.addedAt).reduce(max);
    result.sort((a, b) => newest(b).compareTo(newest(a)));
    return result;
  }

  TitleGroup? groupByKey(String key) {
    for (final g in groups) {
      if (g.key == key) return g;
    }
    return null;
  }

  // Series the user has started but not finished, for the "Up next" row.
  List<TitleGroup> get upNext => groups
      .where(
        (g) =>
            g.kind == MediaKind.episode && g.watchedCount > 0 && !g.allWatched,
      )
      .toList();

  // Files the app is unsure about.
  List<LibraryItem> get needsReview =>
      items.where((i) => i.needsReview).toList();

  int get matchedCount =>
      items.where((i) => i.tmdbId != null && !i.needsReview).length;

  // "scanned 5 min ago" for the library header.
  String get lastScanLabel {
    final t = settings.lastScan;
    if (t == 0) return 'not scanned yet';
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(t));
    if (d.inMinutes < 1) return 'scanned just now';
    if (d.inHours < 1) return 'scanned ${d.inMinutes} min ago';
    if (d.inDays < 1) return 'scanned ${d.inHours} h ago';
    return 'scanned ${d.inDays} d ago';
  }

  // ---- Scanning ----

  Future<void> scan() async {
    if (scanning) {
      _rescanQueued =
          true; // run once more when this scan ends, so a fresh download is seen
      return;
    }
    // Android asks for file access first; when refused the scan simply finds nothing.
    if (!await AndroidAccess.ensureVideoAccess()) return;
    scanning = true;
    filesFound = 0;
    filesProcessed = 0;
    notifyListeners();
    try {
      final hidden = settings.hiddenPaths.toSet();
      final partial = downloads.partialPaths;
      final files = (await _scanner.findVideos(
        settings.folders,
      )).where((f) => !hidden.contains(f) && !_isPartial(f, partial)).toList();
      filesFound = files.length;
      notifyListeners();

      final known = await db.allPaths();
      final allowNetwork = settings.useTmdb && !settings.offlineMode;
      // Chapters already saved for each file, so only new or changed files are read again.
      final chapterStamps = await db.chapterStamps();

      for (final path in files) {
        if (!known.contains(path)) await _addFile(path, allowNetwork);
        await _storeChapters(path, chapterStamps);
        filesProcessed++;
        // Redraw every few files so the progress bar moves without slowing the scan.
        if (filesProcessed % 5 == 0) notifyListeners();
      }

      // Rows saved by an earlier scan from a file that is still downloading are dropped again.
      for (final item in await db.allItems()) {
        if (_isPartial(item.path, partial) && item.id != null) await db.deleteItem(item.id!);
      }
      for (final item in items) {
        // Forget files that were deleted from disk. If their whole scan folder is missing
        // (an unplugged drive, a network share that is down) keep them: the renames and
        // matches the user made would be lost for nothing.
        if (!await File(item.path).exists()) {
          if (await _rootFolderMissing(item.path)) continue;
          if (item.id != null) await db.deleteItem(item.id!);
        } else if (allowNetwork && item.tmdbId == null && _hasTmdbAccess) {
          // Files first seen offline (or before a key was entered) get their details now.
          await _metadata.enrich(
            item,
            apiKey: settings.tmdbKey,
            allowNetwork: true,
          );
          await db.updateItem(item);
        }
      }
      await _reload();
      await _reconcileWishlist();
      _scheduleSync(); // also uploads the new library list
      settings.lastScan = DateTime.now().millisecondsSinceEpoch;
    } catch (e) {
      debugPrint(
        'Scan failed: $e',
      ); // callers do not await scan(), so never let it escape
    } finally {
      scanning = false;
      notifyListeners();
      if (_rescanQueued) {
        _rescanQueued = false;
        unawaited(scan());
      }
    }
  }

  // Reads the chapters of a video file and saves them on this device. A file whose size and modified
  // time match the saved ones is skipped. A file without chapters is still saved (as none), so it is
  // not read again. Never throws: a file that cannot be read simply has no chapters.
  Future<void> _storeChapters(String path, Map<String, (int, int)> stamps) async {
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) return;
      final size = stat.size;
      final modified = stat.modified.millisecondsSinceEpoch;
      final saved = stamps[path];
      if (saved != null && saved.$1 == size && saved.$2 == modified) return;
      final chapters = await ChapterReader.read(path);
      await db.saveChapters(path, size, modified, chapters);
      stamps[path] = (size, modified);
    } catch (_) {
      // a file we could not open: nothing to save
    }
  }

  // True when the scan folder that holds [path] is not reachable right now.
  Future<bool> _rootFolderMissing(String path) async {
    for (final f in settings.folders) {
      if (p.isWithin(f, path)) return !await Directory(f).exists();
    }
    return false; // not under any scanned folder: judge it by the file alone
  }

  // Parse the filename, save the item, then try to enrich it from TMDB.
  Future<void> _addFile(String path, bool allowNetwork) async {
    final fileName = path.split(Platform.pathSeparator).last;
    final parsed = FilenameParser.parse(fileName);
    final item = LibraryItem(
      path: path,
      fileName: fileName,
      title: parsed.title,
      year: parsed.year,
      kind: parsed.kind,
      season: parsed.season,
      episode: parsed.episode,
      quality: parsed.quality,
      addedAt: DateTime.now().millisecondsSinceEpoch,
      confidence: parsed.confidence,
      needsReview: parsed.confidence < 0.75,
    );
    await _metadata.enrich(
      item,
      apiKey: settings.tmdbKey,
      allowNetwork: allowNetwork,
    );
    await db.insertItem(item);
  }

  // Turn wishlist entries into "downloaded" when a matching file shows up.
  Future<void> _reconcileWishlist() async {
    var changed = false;
    for (final w in wishlist.toList()) {
      // A title that arrived through the app's own download leaves the wishlist for good.
      // (Titles that were already on the device stay, in the "On this device" section.)
      if (groupForWish(w) != null && downloads.finishedFor(w.title, w.year) != null) {
        await deleteWish(w);
        changed = true;
        continue;
      }
      if (w.status == WishStatus.downloaded) continue;
      if (groupForWish(w) != null) {
        w.status = WishStatus.downloaded;
        w.updatedAt = DateTime.now().millisecondsSinceEpoch;
        await db.saveWish(w);
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
      _scheduleSync();
    }
  }

  // ---- Watched flags ----

  Future<void> setWatched(LibraryItem item, bool watched) =>
      _setStatusMany([item], watched ? 1 : 0);

  /// Set To watch (2), Watching (3), Watched (1), Re-watch (4) or clear it (0) for a whole title.
  /// Re-watch marks every file, so a series starts again at episode 1 and each finished
  /// episode goes back to Watched.
  Future<void> setGroupStatus(TitleGroup g, int status) =>
      _setStatusMany(g.items, status);

  Future<void> _setStatusMany(List<LibraryItem> list, int status) async {
    final t = DateTime.now().millisecondsSinceEpoch;
    final flags = [
      for (final i in list) WatchedFlag(watchKey(i), false, t, status: status),
    ];
    for (final f in flags) {
      _watched[f.key] = f;
    }
    for (final i in list) {
      i.status = status;
    }
    notifyListeners();
    await db.saveWatched(flags);
    _scheduleSync();
  }

  // ---- Match review ----

  /// The user agrees with the guess. The file on disk is renamed to the tidy name too.
  Future<void> acceptReview(LibraryItem item) async {
    item.needsReview = false;
    item.confidence = 1.0;
    await db.updateItem(item);
    await _renameFileOnDisk(item);
    await _reload();
  }

  /// Accepts every guess that is waiting for review and renames those files. The library is
  /// reloaded once at the end. Returns how many files could not be renamed (they stay accepted).
  Future<int> acceptAllReviews() async {
    var failed = 0;
    for (final item in needsReview) {
      item.needsReview = false;
      item.confidence = 1.0;
      await db.updateItem(item);
      if (!await _renameFileOnDisk(item)) failed++;
    }
    await _reload();
    _scheduleSync(); // the file names changed, so the uploaded library list did too
    return failed;
  }

  /// The user typed a better title, so search TMDB again with it, then rename the file on disk.
  Future<void> rematch(LibraryItem item, String query) async {
    final oldKey = watchKey(item);
    final oldStatus = item.status;
    final allowNetwork = settings.useTmdb && !settings.offlineMode;
    if (allowNetwork) {
      await _metadata.enrich(
        item,
        apiKey: settings.tmdbKey,
        allowNetwork: true,
        overrideQuery: query,
      );
    }
    if (!allowNetwork || item.needsReview) {
      // Offline, or TMDB knows nothing by that name: trust what the user typed.
      item.title = query;
      item.needsReview = false;
      item.confidence = 1.0;
    }
    await db.updateItem(item);
    // The watched flag belongs to the title, so move it across when the title changed.
    final newKey = watchKey(item);
    if (oldStatus != 0 && newKey != oldKey) {
      final flag = WatchedFlag(
        newKey,
        false,
        DateTime.now().millisecondsSinceEpoch,
        status: oldStatus,
      );
      _watched[newKey] = flag;
      await db.saveWatched([flag]);
      _scheduleSync();
    }
    await _renameFileOnDisk(item);
    await _reload();
  }

  /// MANUAL OVERRIDE: the person says "this library title is really [film]". Every file of [group] is
  /// pointed at that TMDB film (id, title, year, poster), trusted fully, and renamed to the tidy name.
  /// Used by the series popup when a film on disk was not recognised as the film in the list.
  Future<void> assignGroupToFilm(TitleGroup group, TmdbSuggestion film) async {
    final oldKey = group.key;
    final oldStatus = group.items.first.status;
    for (final item in group.items) {
      item.tmdbId = film.id; // the TMDB id is what groups and series lookups key on
      item.title = film.title;
      item.year = film.year ?? item.year;
      item.overview = film.overview ?? item.overview;
      item.needsReview = false; // the person chose it by hand
      item.confidence = 1.0;
      // Fetch the poster when online; keep the old one if the download fails.
      if (settings.useTmdb && !settings.offlineMode && film.posterPath != null) {
        item.posterLocal =
            await _posters.fetchStandard(film.posterPath!, film.id, false) ?? item.posterLocal;
      }
      await db.updateItem(item);
      await _renameFileOnDisk(item);
    }
    // The watched flag belongs to the title, so carry it over to the new key.
    final newKey = watchKey(group.items.first);
    if (oldStatus != 0 && newKey != oldKey) {
      final flag = WatchedFlag(newKey, false, DateTime.now().millisecondsSinceEpoch, status: oldStatus);
      _watched[newKey] = flag;
      await db.saveWatched([flag]);
      _scheduleSync();
    }
    // Forget the cached "no series" answer so the series lookup runs again for the corrected film.
    _colChecked.remove(film.id);
    await _reload();
  }

  /// Renames the file to its tidy name: "Title (Year).ext" for movies, "Title - S01E02.ext" for episodes.
  /// Never overwrites another file, and leaves the file alone if the rename fails (read-only folder, file in use).
  /// Returns false when the file needed a new name but could not get it.
  Future<bool> _renameFileOnDisk(LibraryItem item) async {
    if (item.id == null) return true;
    final newName = renamedFileName(
      title: item.title,
      year: item.year,
      kind: item.kind,
      season: item.season,
      episode: item.episode,
      extension: p.extension(item.path),
    );
    if (newName == item.fileName) return true;
    final target = p.join(p.dirname(item.path), newName);
    try {
      if (await File(target).exists()) return false; // never overwrite
      await File(item.path).rename(target);
      await db.updateItemPath(item.id!, target, newName);
      return true;
    } catch (e) {
      debugPrint('Could not rename ${item.path}: $e');
      return false;
    }
  }

  // ---- Wishlist ----

  // Random id, made on the device, that identifies an entry on every device and on the server.
  String _newUid() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<WishlistEntry> addWish(String title, int? year) async {
    final t = DateTime.now().millisecondsSinceEpoch;
    final w = WishlistEntry(
      uid: _newUid(),
      title: title,
      year: year,
      createdAt: t,
      updatedAt: t,
    );
    _allWishes.insert(0, w);
    notifyListeners();
    await db.saveWish(w);
    await _reconcileWishlist(); // it may already be on the device
    _scheduleSync();
    return w;
  }

  Future<void> deleteWish(WishlistEntry w) async {
    // Hide it at once. A swiped-away row must leave the list before the next frame.
    w.deleted = true;
    w.updatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    await db.saveWish(w);
    _scheduleSync();
  }

  // ---- Profile ----

  Future<void> updateProfile(UserProfile p) async {
    profile = p.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch);
    settings.profile = profile;
    notifyListeners();
    _scheduleSync();
  }

  // ---- Hide from friends ----
  // The keys of a title: one per file name variant, the same keys the server checks.
  Set<String> _shareKeys(TitleGroup g) => {
    for (final i in g.items) _rawKeyOf(i),
  };

  bool isHiddenFromFriends(TitleGroup g) =>
      _shareKeys(g).any(profile.hidden.contains);

  Future<void> setHiddenFromFriends(TitleGroup g, bool hide) async {
    final set = profile.hidden.toSet();
    if (hide) {
      set.addAll(_shareKeys(g));
    } else {
      set.removeAll(_shareKeys(g));
    }
    await updateProfile(profile.copyWith(hidden: set.take(1000).toList()));
  }

  // ---- Sync with the private server ----

  /// Called by the provider whenever the signed-in client changes.
  void setApi(ApiClient? client) {
    if (identical(client, _api)) return;
    final wasSignedIn = _api != null;
    _api = client;
    _reportSig = null; // a new sign-in gets a fresh report
    _reportStatusSig = '';
    // Without a key of its own, this device asks the server (which holds one) for TMDB data.
    tmdb.proxyBase = client?.baseUrl;
    tmdb.proxyToken = client?.token;
    // This runs while widgets are building, so start the work after the frame.
    if (client != null) {
      Future.microtask(syncNow);
      // Crash reports go to the server on their own only when the person turned that on.
      if (CrashLog.instance.autoSend) Future.microtask(() => CrashLog.instance.sendPending(client));
    } else if (wasSignedIn) {
      Future.microtask(clearUserData);
    }
  }

  void _scheduleSync() {
    if (_api == null) return;
    _syncTimer?.cancel();
    _syncTimer = Timer(
      const Duration(seconds: 3),
      syncNow,
    ); // wait, so quick taps become one sync
  }

  List<T> _slice<T>(List<T> list, int start, int size) => start >= list.length
      ? <T>[]
      : list.sublist(start, min(start + size, list.length));

  /// Send local changes since the last sync, then merge what the server holds.
  Future<void> syncNow() async {
    final api = _api;
    if (api == null || !ready) return;
    if (syncing) {
      _syncQueued =
          true; // run once more afterwards, so the change is not left until the next restart
      return;
    }
    syncing = true;
    syncError = null;
    notifyListeners();
    final started = DateTime.now().millisecondsSinceEpoch;
    try {
      // What this phone changed since its last sync goes up (its own clock decides).
      final since = settings.lastSync;
      final wl = _allWishes.where((w) => w.updatedAt > since).toList();
      final wa = _watched.values.where((f) => f.updatedAt > since).toList();
      final prof = profile.updatedAt > since ? profile : null;
      // What the server changed since the last sync comes down (the server's clock decides).
      final pullSince = settings.lastServerSync;

      // The server accepts limited batches, so big first syncs go up in several calls.
      // Only the last call asks for the changes back: every call would return the same list.
      late SyncResult last;
      var w = 0, a = 0;
      do {
        final finalCall = w + 100 >= wl.length && a + 400 >= wa.length;
        last = await api.sync(
          profile: w == 0 ? prof : null,
          wishlist: _slice(wl, w, 100),
          watched: _slice(wa, a, 400),
          since: pullSince,
          pull: finalCall,
        );
        w += 100;
        a += 400;
      } while (w < wl.length || a < wa.length);

      await _merge(last);
      settings.lastSync = started;
      // A minute of overlap: a change another device made while this sync was running is picked up next time.
      settings.lastServerSync = (last.serverTime ?? started) - 60000;
      await _publishLibrary(api);
      await loadRemoteLibrary();
      if (aniEntries.isEmpty) unawaited(loadAniEntries().catchError((_) {})); // list from the shared AniList name
    } on ApiException catch (e) {
      syncError =
          e.message; // offline is fine: the next change or restart tries again
    } catch (_) {
      syncError = 'Sync failed';
    } finally {
      syncing = false;
      notifyListeners();
      if (_syncQueued) {
        _syncQueued = false;
        _scheduleSync();
      }
    }
  }

  // ---- Download status shared with your other devices ----

  // Sends the list when it changed, and every 30 seconds while something is downloading so the
  // reader can tell a stalled download from a phone that has gone quiet.
  Future<void> _reportDownloads() async {
    final api = _api;
    if (api == null || _reporting || settings.offlineMode) return;
    final rows = [for (final r in downloads.records) downloadReport(r)];
    final sig = jsonEncode(rows);
    // Which downloads exist and their states. A change here (a start, a pause, a finish) is sent at once.
    final statusSig = [for (final r in downloads.records) '${r.id}:${r.status.name}'].join('|');
    final statusChanged = statusSig != _reportStatusSig;
    final active = downloads.records.any((r) => r.downloading);
    final age = DateTime.now().difference(_reportedAt).inSeconds;
    // Progress alone goes out every 10 s, or every minute with the saver setting. A heartbeat keeps the
    // other devices sure the phone is still there (they call it stale after 75 s of silence).
    final saver = settings.dlStatusSaver;
    final progressEvery = saver ? 60 : 10;
    final heartbeat = saver ? 60 : 30;
    final progressChanged = sig != _reportSig;
    final due = active && (age >= heartbeat || (progressChanged && age >= progressEvery));
    if (!statusChanged && !due) return;
    _reporting = true;
    try {
      final host = Platform.localHostname;
      await api.putDownloads(
        deviceId: settings.deviceId,
        deviceName: host.isEmpty || host == 'localhost' ? 'Phone' : host,
        items: rows,
      );
      _reportSig = sig;
      _reportStatusSig = statusSig;
      _reportedAt = DateTime.now();
    } catch (e) {
      debugPrint('Download status not sent: $e'); // tried again on the next tick
    } finally {
      _reporting = false;
    }
  }

  /// What your phone last reported. Null when signed out; throws when the server cannot be reached.
  Future<List<RemoteDownloads>?> loadRemoteDownloads() async {
    final api = _api;
    if (api == null || settings.offlineMode) return null;
    return RemoteDownloads.parse(await api.deviceDownloads(), settings.deviceId);
  }

  // ---- Libraries of your other devices (view only) ----
  List<RemoteTitle> remoteTitles = [];

  /// Reads what your other devices uploaded and keeps the titles this device does not have itself.
  Future<void> loadRemoteLibrary() async {
    final api = _api;
    if (api == null) return;
    try {
      // Only the lists that changed since the last look come back; the others are kept from before.
      if (!identical(_libCacheApi, api)) {
        _remoteLibCache.clear();
        _libPullSince = 0;
        _libCacheApi = api;
      }
      final pulled = await api.deviceLibraries(since: _libPullSince);
      for (final d in (pulled['devices'] as List)) {
        final m = Map<String, dynamic>.from(d as Map);
        _remoteLibCache[m['deviceId'] as String] = m;
      }
      _libPullSince = ((pulled['serverTime'] as int?) ?? 0) - 60000; // a minute of overlap, as for sync
      final devices = _remoteLibCache.values.toList();
      final mine = {for (final i in items) _rawKeyOf(i)};
      final seen = <String, RemoteTitle>{};
      // Extras (featurettes ...) by the key of the title they belong to. They never become tiles.
      final extrasOf = <String, List<String>>{};
      for (final d in devices) {
        if (d['deviceId'] == settings.deviceId)
          continue; // this device's own upload
        for (final e in (d['items'] as List)) {
          final m = e as Map;
          // An extra: the other device says which title it belongs to. Keep its name for that title's
          // Extras dropdown and skip it here, so it does not appear as a tile of its own.
          final host = m['extraOf'];
          if (host is String && host.isNotEmpty) {
            final name = _remoteExtraName(m);
            final list = extrasOf.putIfAbsent(host, () => []);
            if (name.isNotEmpty && !list.contains(name)) list.add(name); // no duplicates
            continue;
          }
          final isTv = m['season'] != null;
          final title = (m['title'] as String?) ?? '';
          final year = m['year'] as int?;
          final key = isTv
              ? 'tv:${normalizeTitle(title)}'
              : 'movie:${normalizeTitle(title)}:${year ?? ''}';
          if (mine.contains(key)) continue;
          final wk = m['watchKey'] is String ? m['watchKey'] as String : null;
          final episode = isTv && wk != null && m['episode'] is int
              ? RemoteEpisode(season: m['season'] as int, episode: m['episode'] as int, key: wk)
              : null;
          final cur = seen[key];
          if (cur == null) {
            seen[key] = RemoteTitle(
              title: title,
              year: isTv ? null : year,
              isTv: isTv,
              // A manual "mark as anime" on this device (synced from the other apps) wins over the flag the other device sent.
              anime: settings.animeOverrides[key] ?? (m['anime'] == true),
              count: 1,
              device: '${d['deviceName']}',
              poster: m['poster'] as String?,
              collId: m['collId'] as int?,
              collName: m['collName'] as String?,
              added: seen.length,
              keys: [if (wk != null) wk],
              tmdbId: m['tmdbId'] as int?,
              episodes: [if (episode != null) episode],
            );
          } else if (isTv) {
            if (wk != null && cur.keys.contains(wk)) continue; // the same episode listed twice counts once
            seen[key] = RemoteTitle(
              title: cur.title,
              isTv: true,
              anime: cur.anime || m['anime'] == true,
              count: cur.count + 1,
              device: cur.device,
              poster: cur.poster ?? m['poster'] as String?,
              added: cur.added,
              keys: [...cur.keys, if (wk != null) wk],
              tmdbId: cur.tmdbId ?? m['tmdbId'] as int?,
              episodes: [...cur.episodes, if (episode != null) episode],
            );
          }
        }
      }
      // Attach the extras now that every title is known (extras may be listed before their title).
      for (final entry in extrasOf.entries) {
        final t = seen[entry.key];
        if (t != null) seen[entry.key] = t.withExtras(entry.value..sort());
      }
      remoteTitles = seen.values.toList()
        ..sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      notifyListeners();
    } catch (e) {
      debugPrint('Other devices library skipped: $e');
    }
  }

  // The file name of a remote extra without its extension, for the Extras dropdown.
  String _remoteExtraName(Map m) {
    final file = (m['file'] as String?) ?? (m['title'] as String?) ?? '';
    return file.replaceFirst(RegExp(r'\.[^.]+$'), '').trim();
  }

  /// Whether a remote episode is marked watched (synced status).
  bool remoteWatched(String key) => (_watched[key]?.status ?? 0) == 1;

  // ---- Status of titles that live on other devices ----

  /// One status for a remote title from the synced flags of its files (same rule as TitleGroup.status):
  /// Watched when every file is, Re-watch, Watching when some are or one is marked so, To watch, or 0.
  int remoteStatus(RemoteTitle t) {
    final st = [for (final k in t.keys) _watched[k]?.status ?? 0];
    if (st.isNotEmpty && st.every((x) => x == 1)) return 1;
    if (st.any((x) => x == 4)) return 4;
    if (st.any((x) => x == 1 || x == 3)) return 3;
    if (st.any((x) => x == 2)) return 2;
    return 0;
  }

  /// Sets the status of every file of a remote title. It is saved and synced like any other status.
  Future<void> setRemoteStatus(RemoteTitle t, int status) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final flags = [for (final k in t.keys) WatchedFlag(k, false, now, status: status)];
    for (final f in flags) {
      _watched[f.key] = f;
    }
    notifyListeners();
    await db.saveWatched(flags);
    _scheduleSync();
  }

  /// When a status of this remote title last changed (ms), 0 if never.
  int remoteLastChanged(RemoteTitle t) {
    var best = 0;
    for (final k in t.keys) {
      final u = _watched[k]?.updatedAt ?? 0;
      if (u > best) best = u;
    }
    return best;
  }

  /// Remote titles that were started but not finished (marked Watching on another device or here), newest first.
  List<RemoteTitle> get remoteContinue {
    final list = remoteTitles.where((t) {
      final st = [for (final k in t.keys) _watched[k]?.status ?? 0];
      return st.isNotEmpty && !st.every((x) => x == 1) && st.any((x) => x == 3 || x == 4 || (t.isTv && x == 1));
    }).toList();
    list.sort((a, b) => remoteLastChanged(b).compareTo(remoteLastChanged(a)));
    return list;
  }

  // ---- Continue Watching ----

  /// Titles that were started but not finished, newest first: a series with an episode watched or
  /// marked Watching or Re-watch, or a film marked so (also when that was set on another device).
  List<TitleGroup> get continueWatching {
    final list = groups
        .where((g) =>
            !g.allWatched &&
            (g.kind == MediaKind.episode
                ? g.watchedCount > 0 || g.items.any((i) => i.status == 3 || i.status == 4)
                : g.items.any((i) => i.status == 3 || i.status == 4)))
        .toList();
    list.sort((a, b) => lastPlayed(b).compareTo(lastPlayed(a)));
    return list;
  }

  /// When an episode of [g] was last played or marked (milliseconds), 0 if never.
  int lastPlayed(TitleGroup g) {
    var t = 0;
    for (final i in g.items) {
      final u = _watched[watchKey(i)]?.updatedAt ?? 0;
      if (u > t) t = u;
    }
    return t;
  }

  /// The playlist: the next unwatched episode and every episode after it.
  List<LibraryItem> playlistFrom(TitleGroup g) {
    final n = g.items.indexWhere((x) => !x.watched);
    return n < 0 ? [] : g.items.sublist(n);
  }

  /// The playlist for playing [item]: every episode of its series (or every owned film of its collection)
  /// in order, and where [item] sits in it. A film without a collection plays alone.
  ({List<LibraryItem> items, int start}) queueFor(LibraryItem item) {
    TitleGroup? g;
    for (final x in groups) {
      if (x.items.any((i) => i.path == item.path)) {
        g = x;
        break;
      }
    }
    if (g == null) return (items: [item], start: 0);
    if (g.kind == MediaKind.episode) {
      final n = g.items.indexWhere((i) => i.path == item.path);
      return (items: List.of(g.items), start: n < 0 ? 0 : n);
    }
    // A film: its collection (series of films), the films this device has, oldest first.
    final col = collectionOfGroup(g);
    if (col == null) return (items: [item], start: 0);
    final mates = [
      for (final h in groups)
        if (h.kind == MediaKind.movie && collectionOfGroup(h)?.id == col.id) h,
    ]..sort((a, b) {
        final y = (a.year ?? 9999).compareTo(b.year ?? 9999);
        return y != 0 ? y : a.title.compareTo(b.title);
      });
    final list = [for (final h in mates) h.items.first];
    final n = list.indexWhere((i) => i.path == item.path);
    if (list.length < 2 || n < 0) return (items: [item], start: 0);
    return (items: list, start: n);
  }

  /// The whole series as a playlist, starting at the next unwatched episode (or the first one).
  ({List<LibraryItem> items, int start}) queueFromNext(TitleGroup g) {
    final n = g.items.indexWhere((x) => !x.watched);
    return (items: List.of(g.items), start: n < 0 ? 0 : n);
  }

  /// An episode that was played but not (known to be) finished is kept as "Watching".
  /// A file marked Re-watch keeps that status until it is finished.
  Future<void> markStarted(LibraryItem item) =>
      item.watched || item.status == 4 ? Future.value() : _setStatusMany([item], 3);

  // ---- AniList list (the Anime tab) ----
  List<AniEntry> aniEntries = [];
  String aniUser = '';
  int aniAt = 0; // when the list was read (milliseconds)

  void _loadAniCache() {
    try {
      if (settings.aniCache.isEmpty) return;
      final j = jsonDecode(settings.aniCache) as Map<String, dynamic>;
      aniUser = (j['user'] as String?) ?? '';
      aniAt = (j['at'] as int?) ?? 0;
      aniEntries = [for (final e in (j['entries'] as List)) AniEntry.fromJson((e as Map).cast<String, dynamic>())];
    } catch (_) {
      aniEntries = []; // a damaged cache is simply read again
    }
  }

  /// Reads the public AniList list for the name in the profile (or the one saved on this device).
  Future<void> loadAniEntries() async {
    var name = profile.anilistUser;
    if (name.isEmpty) name = await const FlutterSecureStorage().read(key: 'anilist_name') ?? '';
    if (name.isEmpty) return;
    aniEntries = await fetchAniList(name);
    aniUser = name;
    aniAt = DateTime.now().millisecondsSinceEpoch;
    settings.aniCache = jsonEncode({'user': name, 'at': aniAt, 'entries': [for (final e in aniEntries) e.toJson()]});
    notifyListeners();
  }

  /// True when a local anime title matches this AniList entry (shows the "downloaded" badge).
  bool aniDownloaded(AniEntry e) {
    final wanted = {for (final n in e.names) aniNorm(n)}..remove('');
    for (final g in groups) {
      if (!g.isAnime) continue;
      final t = aniNorm(g.title);
      if (t.isEmpty) continue;
      if (wanted.contains(t)) return true;
      for (final w in wanted) {
        if (w.length >= 6 && (t.startsWith(w) || w.startsWith(t))) return true;
      }
    }
    return false;
  }

  // ---- App updates ----
  UpdateInfo? update;
  bool checkingUpdate = false;
  bool updateDismissed = false;
  String? updateError;
  // True after the start-up check finds a new version, until the screen has shown the popup once.
  bool updatePromptPending = false;
  String? _promptedVersion;

  /// Looks for a newer release on GitHub. [manual] shows errors; the start-up check stays quiet.
  Future<void> checkUpdate({bool manual = false}) async {
    if (checkingUpdate) return;
    checkingUpdate = true;
    updateError = null;
    if (manual) updateDismissed = false;
    notifyListeners();
    try {
      update = await UpdateService.check();
      // Ask for the "Update available" popup once per version and start (the banner stays after "Later").
      final u = update;
      if (!manual && u != null && u.available && _promptedVersion != u.latestVersion) {
        _promptedVersion = u.latestVersion;
        updatePromptPending = true;
      }
    } catch (e) {
      if (manual) updateError = '$e'.replaceFirst('Exception: ', '');
    } finally {
      checkingUpdate = false;
      notifyListeners();
    }
  }

  void dismissUpdate() {
    updateDismissed = true;
    notifyListeners();
  }

  /// "Refresh" on the anime list: re-reads the public AniList profile and the other devices' libraries.
  Future<String> refreshAnime() async {
    const storage = FlutterSecureStorage();
    var id = int.tryParse(await storage.read(key: 'anilist_id') ?? '');
    if (id == null && profile.anilistUser.isNotEmpty) {
      final user = await aniListUser(
        profile.anilistUser,
      ); // connected on another device
      id = user['id'] as int?;
      await storage.write(key: 'anilist_id', value: '$id');
      await storage.write(key: 'anilist_name', value: '${user['name']}');
    }
    await loadRemoteLibrary();
    if (id == null && profile.anilistUser.isEmpty) {
      return 'Connect AniList in Profile to update your anime list.';
    }
    await loadAniEntries(); // the covers and lists shown in the Anime tab
    final r = id == null ? null : await syncAniList('', id);
    return 'AniList list updated (${aniEntries.length} anime)${r == null ? '' : ', ${r.pulled} watch status${r.pulled == 1 ? '' : 'es'} changed'}.';
  }

  /// Upload the list of files on this computer so the web app on a phone can show it.
  /// Skipped when nothing changed since the last upload. Failures are ignored: the next sync retries.
  Future<void> _publishLibrary(ApiClient api) async {
    try {
      final animeByPath = {
        for (final g in groups)
          for (final i in g.items) i.path: g.isAnime,
      };
      // Poster paths and movie series (from the TMDB cache) so other devices can show thumbnails and groups.
      final colOf = <int, MovieCollection>{};
      final posterOf = <int, String>{};
      var lookups = 0; // at most this many TMDB calls per upload; the rest follow on the next sync
      for (final i in items.take(5000)) {
        final id = i.tmdbId;
        if (id == null || posterOf.containsKey(id)) continue;
        final isTv = i.kind == MediaKind.episode;
        final ck = 'pp:${isTv ? 'tv' : 'movie'}:$id';
        var path = await db.cacheGet(ck);
        if (path == null && _canUseTmdb && lookups < 40) {
          lookups++;
          try {
            path = await tmdb.posterPathFor(settings.tmdbKey, id, isTv) ?? '';
            await db.cachePut(ck, path);
          } catch (_) {/* offline: try again next time */}
        }
        if (path != null && path.isNotEmpty) posterOf[id] = path;
        if (!isTv) {
          final c = _colByMovie[id];
          if (c != null) colOf[id] = c;
        }
      }
      // Extras: file path -> key of the title they belong to, so other devices can list them under that title
      // instead of showing each one as its own tile. (The key has the same form the receivers build.)
      final extraHost = <String, String>{};
      for (final g in groups) {
        if (g.extras.isEmpty) continue;
        final first = watchKey(g.items.first);
        final hostKey = g.kind == MediaKind.episode ? first.split(':').take(2).join(':') : first;
        for (final e in g.extras) {
          extraHost[e.path] = hostKey;
        }
      }
      final rows = <Map<String, Object?>>[
        for (final i in items.take(5000))
          {
            'extraOf': extraHost[i.path], // null for normal files
            'tmdbId': i.tmdbId,
            'poster': i.tmdbId == null ? null : posterOf[i.tmdbId],
            'collId': i.tmdbId == null ? null : colOf[i.tmdbId]?.id,
            'collName': i.tmdbId == null ? null : colOf[i.tmdbId]?.name,
            'title': i.title,
            'year': i.year,
            'season': i.season,
            'episode': i.episode,
            'quality': i.quality,
            'watchKey': watchKey(i),
            'file': i.fileName,
            'anime': animeByPath[i.path] ?? false,
          },
      ];
      final sig =
          '${rows.length}:${Object.hashAll(rows.map((r) => r.values.join('|')))}';
      if (sig == settings.librarySig) return;
      final name = Platform.localHostname.isEmpty
          ? '${Platform.operatingSystem} computer'
          : Platform.localHostname;
      await api.putLibrary(
        deviceId: settings.deviceId,
        deviceName: name,
        items: rows,
      );
      settings.librarySig = sig;
    } catch (e) {
      debugPrint('Library upload skipped: $e');
    }
  }

  // Newest change wins, entry by entry.
  Future<void> _merge(SyncResult r) async {
    final local = {for (final w in _allWishes) w.uid: w};
    for (final s in r.wishlist) {
      final mine = local[s.uid];
      if (mine == null || s.updatedAt > mine.updatedAt) {
        await db.saveWish(
          WishlistEntry(
            uid: s.uid,
            title: s.title,
            year: s.year,
            status: s.status,
            createdAt: mine?.createdAt ?? s.createdAt,
            updatedAt: s.updatedAt,
            deleted: s.deleted,
          ),
        );
      }
    }
    final newerFlags = r.watched
        .where((f) => f.updatedAt > (_watched[f.key]?.updatedAt ?? -1))
        .toList();
    if (newerFlags.isNotEmpty) await db.saveWatched(newerFlags);
    final pr = r.profile; // null when the server sent nothing back for the profile
    if (pr != null && pr.updatedAt > profile.updatedAt) {
      profile = pr;
      settings.profile = profile;
    }
    await _reload();
    await _reconcileWishlist();
  }

  /// Signing out: remove the account's wishlist, watched flags and profile from this device.
  Future<void> clearUserData() async {
    _syncTimer?.cancel();
    await db.clearUserData();
    await downloads.clearAll(); // downloads belong to the signed-in person; the files stay on disk
    await settings.clearAccountData();
    profile = const UserProfile();
    await _reload();
  }

  // ---- Wishlist states ----

  /// The library title that matches a wishlist entry, or null when the file is not on this device.
  TitleGroup? groupForWish(WishlistEntry w) {
    final wanted = normalizeTitle(w.title);
    for (final g in groups) {
      if (normalizeTitle(g.title) == wanted &&
          (w.year == null || g.year == null || g.year == w.year))
        return g;
    }
    return null;
  }

  /// The running download for a wishlist title, or null.
  DownloadRecord? downloadForWish(WishlistEntry w) => downloads.activeFor(w.title, w.year);

  /// Which state a wishlist title is in on this device: downloading right now, its file is in the
  /// library, or just wanted. It comes from local state only, never from the synced status.
  TitleBadge badgeFor(WishlistEntry w) {
    if (downloadForWish(w) != null) return TitleBadge.downloading;
    return groupForWish(w) != null ? TitleBadge.downloaded : TitleBadge.want;
  }

  // A finished download takes its title off the wishlist: it now lives in the library.
  Future<void> _onDownloadDone(DownloadRecord r) async {
    final parsed = FilenameParser.parse(r.title);
    final title = normalizeTitle(parsed.title);
    final year = r.year ?? parsed.year;
    for (final w in wishlist.toList()) {
      if (normalizeTitle(w.title) != title) continue;
      if (w.year != null && year != null && w.year != year) continue;
      await deleteWish(w);
    }
  }

  /// Starts a torrent download. The save folder is added to the scanned folders if needed, so the
  /// finished file turns up in the library by itself.
  Future<DownloadRecord> startDownload(String title, String magnet, {String? folder, int? year}) async {
    final dir = folder ?? await downloads.defaultFolder();
    final covered = settings.folders.any((f) => p.equals(f, dir) || p.isWithin(f, dir));
    if (!covered) addFolder(dir);
    return downloads.add(title: title, year: year, magnet: magnet, folder: dir);
  }

  /// Saves a download setting, then applies the new limits and network rules at once.
  void updateDownloadSettings(void Function(SettingsStore s) change) {
    change(settings);
    downloads.applyLimits();
    downloads.reconcile();
    notifyListeners();
  }

  /// Move a title into or out of Anime by hand. [value] null removes the override (back to what TMDB said).
  Future<void> setGroupAnime(TitleGroup g, bool? value) async {
    final map = Map<String, bool>.from(settings.animeOverrides);
    if (value == null) {
      map.remove(g.key);
    } else {
      map[g.key] = value;
    }
    settings.animeOverrides = map;
    groups = _buildGroups(items);
    notifyListeners();
    _scheduleSync(); // the web app's Anime tab follows
    _publishedLibrarySigReset();
  }

  void _publishedLibrarySigReset() => settings.librarySig = '';

  // ---- Episode names and thumbnails ----

  /// Intro / recap / credits timestamps for one file from TheIntroDB, or null when unknown.
  /// Answers are cached (30 days when found, the usual short "nothing" window when not), so a title is
  /// asked about once, and the lookup is skipped in offline mode or when switched off in Settings.
  final Map<String, Segments?> _segMemo = {};
  Future<Segments?> segmentsFor(LibraryItem item, {int? durationMs}) async {
    if (!settings.introDbEnabled) return null;
    final id = item.tmdbId;
    if (id == null) return null;
    final tv = item.kind == MediaKind.episode;
    if (tv && (item.season == null || item.episode == null)) return null;
    final key = 'idb:${tv ? 'tv' : 'film'}:$id:${item.season ?? 0}:${item.episode ?? 0}';
    if (_segMemo.containsKey(key)) return _segMemo[key];
    try {
      final cached = await db.cacheGet(key);
      if (cached != null) {
        final d = jsonDecode(cached) as Map<String, dynamic>;
        // Positive answers older than 30 days are asked again; "nothing" is handled by cacheGet itself.
        final seg = Segments.fromJson(d);
        return _segMemo[key] = seg;
      }
    } catch (_) {}
    if (settings.offlineMode) return null;
    final seg = await SegmentService.fetch(
      tmdbId: id,
      tv: tv,
      season: item.season,
      episode: item.episode,
      durationMs: durationMs,
      apiKey: settings.introDbKey,
    );
    if (seg == null) return null; // could not ask: try again next time
    // Store "nothing known" as {} so cacheGet's short negative window applies.
    await db.cachePut(key, seg.isEmpty ? '{}' : jsonEncode(seg.toJson()));
    return _segMemo[key] = seg;
  }

  /// "Test connection" in Settings: asks TheIntroDB about a well-known episode and reports what happened.
  /// A 404 still proves the service and the key path work (that title just has no markers).
  Future<SegmentResult> testIntroDb() => SegmentService.lookup(
        tmdbId: 1396, // Breaking Bad
        tv: true,
        season: 1,
        episode: 1,
        apiKey: settings.introDbKey,
      );

  /// Every season number TMDB lists for a series (cached; empty when it cannot be asked).
  Future<List<int>> seasonsOf(int tmdbId) async {
    final key = 'tvseasons:$tmdbId';
    try {
      final cached = await db.cacheGet(key);
      if (cached != null) {
        final d = jsonDecode(cached);
        if (d is List) return [for (final n in d) (n as num).toInt()];
      }
    } catch (_) {}
    if (!_canUseTmdb) return const [];
    try {
      final list = await tmdb.seasonNumbers(settings.tmdbKey, tmdbId);
      if (list.isNotEmpty) await db.cachePut(key, jsonEncode(list));
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Episodes of one season with TMDB names and thumbnails. Cached, so it also works offline once seen.
  Future<List<TmdbEpisode>> episodesOf(int tmdbId, int season) async {
    final key = 'eps:$tmdbId:$season';
    final cached = await db.cacheGet(key);
    if (cached != null) {
      final d = jsonDecode(cached);
      if (d is List)
        return [
          for (final e in d) TmdbEpisode.fromJson(e as Map<String, dynamic>),
        ];
    }
    if (!_canUseTmdb) return const [];
    try {
      final eps = await tmdb.seasonEpisodes(settings.tmdbKey, tmdbId, season);
      if (eps.isNotEmpty)
        await db.cachePut(key, jsonEncode([for (final e in eps) e.toJson()]));
      return eps;
    } catch (_) {
      return const [];
    }
  }

  /// Works out which files would be renamed (and why others are skipped) WITHOUT touching anything,
  /// so the screen can show a preview first.
  Future<EpisodeRenamePlan> planEpisodeRenames(TitleGroup g) async {
    final renames = <EpisodeRename>[];
    var noMatch = 0; // no TMDB match or no episode name found
    var upToDate = 0; // already named correctly
    var clash = 0; // a file with the new name already exists
    final taken =
        <
          String
        >{}; // new paths chosen in this plan, so two files never get the same name
    for (final item in g.items) {
      if (item.id == null ||
          item.tmdbId == null ||
          item.season == null ||
          item.episode == null) {
        noMatch++;
        continue;
      }
      final eps = await episodesOf(item.tmdbId!, item.season!);
      final match = eps.where((e) => e.number == item.episode).toList();
      if (match.isEmpty || match.first.name.isEmpty) {
        noMatch++;
        continue;
      }
      final newName = renamedFileName(
        title: item.title,
        kind: item.kind,
        season: item.season,
        episode: item.episode,
        extension: p.extension(item.path),
        episodeTitle: match.first.name,
      );
      if (newName == item.fileName) {
        upToDate++;
        continue;
      }
      final target = p.join(p.dirname(item.path), newName);
      if (await File(target).exists() || !taken.add(target)) {
        clash++;
        continue;
      }
      renames.add(EpisodeRename(item, newName, target));
    }
    return EpisodeRenamePlan(
      renames,
      noMatch: noMatch,
      upToDate: upToDate,
      clash: clash,
    );
  }

  /// Renames the files in a plan. A file that cannot be renamed (in use, read-only folder) is skipped.
  Future<int> applyEpisodeRenames(List<EpisodeRename> renames) async {
    var renamed = 0;
    for (final r in renames) {
      try {
        await File(r.item.path).rename(r.targetPath);
        await db.updateItemPath(r.item.id!, r.targetPath, r.newName);
        renamed++;
      } catch (e) {
        debugPrint('Could not rename ${r.item.path}: $e');
      }
    }
    await _reload();
    return renamed;
  }

  /// Take one file out of the library. The file stays on disk, and scans skip it from now on.
  Future<void> removeFromLibrary(LibraryItem item) async {
    settings.hiddenPaths = {...settings.hiddenPaths, item.path}.toList();
    if (item.id != null) await db.deleteItem(item.id!);
    await _reload();
    _scheduleSync(); // updates the list shown in the web app
  }

  /// Take every file of a title out of the library. The files stay on disk and scans skip them from now on.
  Future<void> removeTitleFromLibrary(TitleGroup g) async {
    final paths = <String>{...settings.hiddenPaths};
    for (final i in [...g.items, ...g.extras]) {
      paths.add(i.path);
      if (i.id != null) await db.deleteItem(i.id!);
    }
    settings.hiddenPaths = paths.toList();
    await _reload();
    _scheduleSync();
  }

  /// Number of files removed from the library by the user.
  int get hiddenCount => settings.hiddenPaths.length;

  /// Let scans pick up every removed file again.
  Future<void> restoreRemoved() async {
    settings.hiddenPaths = [];
    notifyListeners();
    await scan();
  }

  /// Deletes a title's files from the device, so the info screen goes back to "Wanted".
  Future<void> deleteTitleFiles(TitleGroup g) async {
    for (final i in g.items) {
      try {
        final f = File(i.path);
        if (await f.exists()) await f.delete();
      } catch (_) {
        // A file that cannot be deleted (permissions) is simply skipped.
      }
      if (i.id != null) await db.deleteItem(i.id!);
    }
    await _reload();
  }

  // ---- Renaming titles ----

  /// The file name a title gets when its files are renamed (see core/rename.dart).
  String renamedFileNameFor(LibraryItem i, String title, int? year) =>
      renamedFileName(
        title: title,
        year: year,
        kind: i.kind,
        season: i.season,
        episode: i.episode,
        extension: p.extension(i.path),
      );

  /// Changes the name of a movie or series.
  ///
  /// For a series every episode gets the new name but KEEPS its season and episode numbers.
  /// [renameFiles] also renames the files on disk to match. [lookUp] fetches details and a poster
  /// for the new name from TMDB (the name you typed is kept exactly, even if TMDB spells it differently).
  /// Watched flags and a hand-picked poster move to the new name.
  Future<RenameResult> renameTitle(
    TitleGroup g,
    String newTitle, {
    int? year,
    bool renameFiles = false,
    bool lookUp = true,
  }) async {
    final title = newTitle.trim();
    if (title.isEmpty) return RenameResult(g.key, 'Type a name first.');
    final isSeries = g.kind == MediaKind.episode;

    final list = g.items;
    final oldKey = g.key;
    // Remember each file's watched state under its OLD key, because the key contains the title.
    final oldStatus = {for (final i in list) i: i.status};
    final oldWatchKeys = {for (final i in list) i: watchKey(i)};
    // Wishlist entries that matched this title by name; they follow the rename so they stay Downloaded.
    final matchedWishes = wishlist
        .where((w) => groupForWish(w)?.key == oldKey)
        .toList();

    // 1. Optional TMDB lookup for details and poster. Done on the first file, then shared.
    if (lookUp && settings.useTmdb && !settings.offlineMode && _hasTmdbAccess) {
      final first = list.first;
      await _metadata.enrich(
        first,
        apiKey: settings.tmdbKey,
        allowNetwork: true,
        overrideQuery: title,
      );
      for (final i in list.skip(1)) {
        i.tmdbId = first.tmdbId;
        i.overview = first.overview;
        i.posterLocal = first.posterLocal;
      }
      year ??= isSeries
          ? null
          : first.year; // keep TMDB's year only when none was typed
    }

    // 2. New name on every file. Season and episode numbers are left alone.
    for (final i in list) {
      i.title = title;
      if (!isSeries && year != null) i.year = year;
      i.needsReview = false;
      i.confidence = 1.0;
      await db.updateItem(i);
    }

    // 3. Optional: rename the files themselves.
    var renamed = 0, skipped = 0;
    if (renameFiles) {
      for (final i in list) {
        final target = p.join(
          p.dirname(i.path),
          renamedFileNameFor(i, title, isSeries ? null : (year ?? i.year)),
        );
        if (p.equals(target, i.path)) continue;
        try {
          if (await File(target).exists()) {
            skipped++; // never overwrite another file
            continue;
          }
          await File(i.path).rename(target);
          if (i.id != null)
            await db.updateItemPath(i.id!, target, p.basename(target));
          renamed++;
        } catch (_) {
          skipped++; // no permission, or the file moved
        }
      }
    }

    // 4. Carry the watched flags and a hand-picked poster over to the new title key.
    final t = DateTime.now().millisecondsSinceEpoch;
    final flags = <WatchedFlag>[];
    for (final i in list) {
      final newKey = watchKey(i);
      if (newKey == oldWatchKeys[i] || (oldStatus[i] ?? 0) == 0) continue;
      flags.add(WatchedFlag(newKey, false, t, status: oldStatus[i]));
      flags.add(
        WatchedFlag(oldWatchKeys[i]!, false, t),
      ); // clears the old key on synced devices
    }
    if (flags.isNotEmpty) {
      for (final f in flags) {
        _watched[f.key] = f;
      }
      await db.saveWatched(flags);
    }
    for (final w in matchedWishes) {
      w.title = title;
      if (!isSeries && year != null) w.year = year;
      w.updatedAt = t;
      await db.saveWish(w);
    }
    final newGroupKey = groupKeyOf(list.first);
    final customPoster = _posterOverrides[oldKey];
    if (customPoster != null && newGroupKey != oldKey) {
      await db.setPosterOverride(newGroupKey, customPoster);
      await db.deletePosterOverride(oldKey);
    }

    await _reload();
    await _reconcileWishlist();
    _scheduleSync();

    final parts = <String>[
      isSeries
          ? 'Renamed the series to "$title". Season and episode numbers are unchanged.'
          : 'Renamed to "$title".',
      if (renameFiles)
        '$renamed file${renamed == 1 ? '' : 's'} renamed${skipped > 0 ? ', $skipped skipped (name taken or no permission)' : ''}.',
    ];
    return RenameResult(newGroupKey, parts.join(' '));
  }

  // ---- Refresh cached data ----

  /// Throws away every saved TMDB answer, looks up again every title that is unmatched or under review,
  /// then re-downloads all posters. Matches the user confirmed or typed by hand are left alone,
  /// and so are hand-picked posters. Progress is shown by [cacheRefreshing], [cacheDone], [cacheTotal].
  Future<void> refreshCachedData() async {
    if (cacheRefreshing) return;
    if (!_canUseTmdb) {
      cacheRefreshMessage =
          'Turn on TMDB lookups, add your API key and go online first.';
      notifyListeners();
      return;
    }
    cacheRefreshing = true;
    cacheRefreshMessage = null;
    cacheDone = 0;
    final todo = items.where((i) => i.tmdbId == null || i.needsReview).toList();
    cacheTotal = todo.length;
    notifyListeners();
    var matched = 0, failed = 0;
    try {
      await db.clearTmdbCache();
      for (final item in todo) {
        try {
          await _metadata.enrich(
            item,
            apiKey: settings.tmdbKey,
            allowNetwork: true,
          );
          await db.updateItem(item);
          if (item.tmdbId != null && !item.needsReview) matched++;
        } catch (_) {
          failed++; // one title failing must not stop the rest
        }
        cacheDone++;
        if (cacheDone % 5 == 0) notifyListeners();
      }
      await _reload();
      await _reconcileWishlist();
    } finally {
      cacheRefreshing = false;
    }
    await refreshAllPosters(); // also reloads when it ends
    cacheRefreshMessage =
        'Cleared the saved TMDB answers. ${todo.length} title(s) looked up again, '
        '$matched now matched${failed > 0 ? ', $failed failed (try again online)' : ''}. Posters updated.';
    notifyListeners();
  }

  // ---- Posters (thumbnails) ----

  /// True when live TMDB lookups (wishlist suggestions, episode names) can run right now.
  bool get tmdbReady => _canUseTmdb;

  /// Remembers how the episode list is drawn (list, grid or compact).
  void setEpisodeView(String v) {
    settings.episodeView = v;
    notifyListeners();
  }

  /// A TMDB key on this device, or a signed-in server that can look things up for us.
  bool get _hasTmdbAccess => settings.tmdbKey.isNotEmpty || _api != null;

  bool get _canUseTmdb =>
      settings.useTmdb && !settings.offlineMode && _hasTmdbAccess;

  /// Describes a library title for the poster tools.
  PosterTarget posterTargetFor(TitleGroup g) => PosterTarget(
    key: g.key,
    title: g.title,
    year: g.year,
    isTv: g.kind == MediaKind.episode,
    tmdbId: g.items
        .map((i) => i.tmdbId)
        .firstWhere((id) => id != null, orElse: () => null),
  );

  /// Describes a wishlist title for the poster tools. Its key matches the movie key in the library.
  PosterTarget posterTargetForWish(WishlistEntry w) => PosterTarget(
    key: 'movie:${normalizeTitle(w.title)}:${w.year ?? ''}',
    title: w.title,
    year: w.year,
    isTv: false,
  );

  /// Poster for a wishlist title that is not in the library. Null while offline with nothing saved.
  Future<String?> posterForWish(WishlistEntry w) async {
    try {
      return await _posters.posterForTitle(
        settings.tmdbKey,
        posterTargetForWish(w),
        allowNetwork: _canUseTmdb,
      );
    } catch (_) {
      return null;
    }
  }

  // Poster files are overwritten in place, so Flutter's picture cache must be emptied to show the new one.
  void _forgetCachedImages() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  /// Update method 1: download TMDB's current poster again. Returns an error message, or null on success.
  Future<String?> refreshPoster(PosterTarget t) async {
    if (!_canUseTmdb)
      return 'Turn on TMDB lookups, sign in (or add your own API key) and go online to refresh.';
    try {
      final path = await _posters.refresh(settings.tmdbKey, t);
      if (path == null) return 'TMDB has no poster for this title.';
      await _setGroupPoster(t.key, path);
      _forgetCachedImages();
      await _reload();
      return null;
    } catch (_) {
      return 'Could not reach TMDB. Try again when you are online.';
    }
  }

  /// Update method 2a: the other posters TMDB has (paths like "/abc.jpg"). Throws when offline.
  Future<List<String>> posterChoices(PosterTarget t) =>
      _posters.choices(settings.tmdbKey, t);

  /// Update method 2b: use one of those posters. Returns an error message, or null on success.
  Future<String?> choosePoster(PosterTarget t, String posterPath) async {
    try {
      final path = await _posters.useTmdbPoster(t.key, posterPath);
      if (path == null) return 'Could not download that poster.';
      _forgetCachedImages();
      await _reload();
      return null;
    } catch (_) {
      return 'Could not save that poster.';
    }
  }

  /// Update method 3: use an image from the device.
  Future<String?> pickPosterFile(PosterTarget t, String sourcePath) async {
    try {
      await _posters.useLocalImage(t.key, sourcePath);
      _forgetCachedImages();
      await _reload();
      return null;
    } catch (_) {
      return 'Could not read that image.';
    }
  }

  /// Update method 4: drop a hand-picked poster and go back to the default one.
  Future<void> resetPoster(PosterTarget t) async {
    await _posters.reset(t.key);
    for (final i in items.where((i) => groupKeyOf(i) == t.key)) {
      // Point the item back at the default poster (or none) instead of the deleted custom file.
      i.posterLocal = i.tmdbId == null
          ? null
          : await _posters.existingStandard(i.tmdbId!, t.isTv);
      await db.updateItem(i);
    }
    _forgetCachedImages();
    await _reload();
  }

  /// Refreshes every poster in the library. Hand-picked posters are left alone.
  Future<void> refreshAllPosters() async {
    if (postersRefreshing || !_canUseTmdb) return;
    postersRefreshing = true;
    postersDone = 0;
    postersTotal = groups.length;
    notifyListeners();
    try {
      for (final g in List.of(groups)) {
        if (!_posterOverrides.containsKey(g.key)) {
          try {
            final path = await _posters.refresh(
              settings.tmdbKey,
              posterTargetFor(g),
            );
            if (path != null) await _setGroupPoster(g.key, path);
          } catch (_) {
            // One title failing (no match, timeout) should not stop the rest.
          }
        }
        postersDone++;
        notifyListeners();
      }
    } finally {
      postersRefreshing = false;
      _forgetCachedImages();
      await _reload();
    }
  }

  // Points every file of a title at one poster file and saves it.
  Future<void> _setGroupPoster(String key, String path) async {
    for (final i in items.where((i) => groupKeyOf(i) == key)) {
      i.posterLocal = path;
      await db.updateItem(i);
    }
  }

  // ---- Settings helpers (save, then tell the UI to rebuild) ----

  void addFolder(String path) {
    if (!settings.folders.contains(path))
      settings.folders = [...settings.folders, path];
    notifyListeners();
  }

  void removeFolder(String path) {
    settings.folders = settings.folders.where((f) => f != path).toList();
    notifyListeners();
  }

  void updateSettings(void Function(SettingsStore s) change) {
    change(settings);
    notifyListeners();
  }
}

/// One planned file rename: the library item, its new file name and the full new path.
class EpisodeRename {
  const EpisodeRename(this.item, this.newName, this.targetPath);
  final LibraryItem item;
  final String newName;
  final String targetPath;
}

/// The result of planning: what would be renamed, plus counts of what is skipped and why.
class EpisodeRenamePlan {
  const EpisodeRenamePlan(
    this.renames, {
    this.noMatch = 0,
    this.upToDate = 0,
    this.clash = 0,
  });
  final List<EpisodeRename> renames;
  final int noMatch;
  final int upToDate;
  final int clash;
}
