// Local SQLite database: library items, wishlist, watched flags and a cache of TMDB answers.
// Everything the app shows is read from here, which is what makes offline mode work.

import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/download_models.dart';
import '../core/models.dart';
import '../services/chapter_reader.dart';

class AppDatabase {
  late final Database _db;

  /// Opens (or creates) the database file inside the app's private folder.
  Future<void> open() async {
    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'reelshelf.db');
    _db = await openDatabase(
      path,
      version: 7,
      // A newer build (for example a test build run from the source folder) may have raised the version.
      // Opening it with this older build used to throw and leave the app on the loading spinner; the extra
      // columns are simply ignored here.
      onDowngrade: (db, oldVersion, newVersion) async {},
      onCreate: (db, version) => _createTables(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          // Version 1 was a development build. Rebuild the tables; the next scan refills the library.
          for (final t in [
            'items',
            'wishlist',
            'watched',
            'tmdb_cache',
            'downloads',
            'poster_overrides',
          ]) {
            await db.execute('DROP TABLE IF EXISTS $t');
          }
          await _createTables(db);
        } else {
          // Later upgrades keep all data and only add what is new. Each column is added only if it is
          // missing, because a database made by a test build may already have it ("duplicate column name").
          // Version 7: chapters read from the video files on this device.
          if (oldVersion < 7) await _createChapterTable(db);
          if (oldVersion < 3) await _createPosterTable(db);
          if (oldVersion < 5) await _createDownloadTable(db);
          // Version 6: remember the torrent's folder/file name so half-done files stay out of the library.
          if (oldVersion >= 5 && oldVersion < 6) {
            await _addColumnIfMissing(db, 'dl_torrents', 'content_name', "TEXT NOT NULL DEFAULT ''");
          }
          if (oldVersion < 4) {
            await _addColumnIfMissing(db, 'items', 'anime', 'INTEGER NOT NULL DEFAULT 0');
          }
        }
      },
    );
  }

  // Adds a column unless the table already has it (reads the table's column list first).
  Future<void> _addColumnIfMissing(Database db, String table, String column, String definition) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    if (cols.any((c) => c['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  Future<void> _createTables(Database db) async {
    // One row per video file.
    await db.execute('''
      CREATE TABLE items(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL UNIQUE,
        file_name TEXT NOT NULL,
        title TEXT NOT NULL,
        year INTEGER,
        kind TEXT NOT NULL,
        season INTEGER,
        episode INTEGER,
        quality TEXT,
        tmdb_id INTEGER,
        poster_local TEXT,
        overview TEXT,
        added_at INTEGER NOT NULL,
        confidence REAL NOT NULL DEFAULT 0.6,
        needs_review INTEGER NOT NULL DEFAULT 0,
        anime INTEGER NOT NULL DEFAULT 0
      )''');
    // Titles the user wants to track. uid is shared with the server; deleted rows are kept hidden.
    await db.execute('''
      CREATE TABLE wishlist(
        uid TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        year INTEGER,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0
      )''');
    // Watched flags keyed by title (not by file), so they can sync and survive a re-download.
    await db.execute('''
      CREATE TABLE watched(
        key TEXT PRIMARY KEY,
        watched INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )''');
    // Saved TMDB answers, keyed by the search we made.
    await db.execute('''
      CREATE TABLE tmdb_cache(
        cache_key TEXT PRIMARY KEY,
        json TEXT NOT NULL,
        fetched_at INTEGER NOT NULL
      )''');
    await _createPosterTable(db);
    await _createDownloadTable(db);
    await _createChapterTable(db);
  }

  // Added in version 5: one row per torrent download. Local to this device; only a status summary is shared (core/remote_downloads.dart).
  Future<void> _createDownloadTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dl_torrents(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        year INTEGER,
        magnet TEXT NOT NULL,
        save_path TEXT NOT NULL,
        status TEXT NOT NULL,
        progress REAL NOT NULL DEFAULT 0,
        total_bytes INTEGER NOT NULL DEFAULT 0,
        done_bytes INTEGER NOT NULL DEFAULT 0,
        uploaded_bytes INTEGER NOT NULL DEFAULT 0,
        error TEXT,
        position INTEGER NOT NULL DEFAULT 0,
        finished_at INTEGER NOT NULL DEFAULT 0,
        content_name TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )''');
  }

  // Added in version 7: the chapters read from each video file on this device. Local only; never synced.
  Future<void> _createChapterTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS chapters(
        path TEXT PRIMARY KEY,
        size INTEGER NOT NULL,
        modified INTEGER NOT NULL,
        data TEXT NOT NULL
      )''');
  }

  // Added in version 3. Local to this device.
  Future<void> _createPosterTable(Database db) async {
    // Posters the user chose by hand. Keyed by title group so rescans never undo the choice.
    await db.execute('''
      CREATE TABLE poster_overrides(
        key TEXT PRIMARY KEY,
        path TEXT NOT NULL
      )''');
  }

  // ---- Chapters (local to this device) ----

  // Size and modified time of each file when its chapters were read. A file that changed is read again.
  Future<Map<String, (int, int)>> chapterStamps() async {
    final rows = await _db.query('chapters', columns: ['path', 'size', 'modified']);
    return {for (final r in rows) r['path'] as String: (r['size'] as int, r['modified'] as int)};
  }

  // The chapters saved for a file, or null when none were saved yet.
  Future<List<Chapter>?> chaptersFor(String path) async {
    final rows = await _db.query('chapters', columns: ['data'], where: 'path = ?', whereArgs: [path], limit: 1);
    if (rows.isEmpty) return null;
    final list = jsonDecode(rows.first['data'] as String) as List;
    return [for (final e in list) Chapter((e[0] as num).toInt(), '${e[1]}')];
  }

  // Saves the chapters read from a file. An empty list is saved too, so a file without chapters is not read again.
  Future<void> saveChapters(String path, int size, int modified, List<Chapter> chapters) async {
    await _db.insert(
      'chapters',
      {
        'path': path,
        'size': size,
        'modified': modified,
        'data': jsonEncode([for (final c in chapters) [c.ms, c.title]]),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- Library items ----

  Future<List<LibraryItem>> allItems() async {
    final rows = await _db.query('items', orderBy: 'added_at DESC');
    return rows.map(LibraryItem.fromMap).toList();
  }

  Future<Set<String>> allPaths() async {
    final rows = await _db.query('items', columns: ['path']);
    return rows.map((r) => r['path'] as String).toSet();
  }

  Future<void> insertItem(LibraryItem item) async {
    final map = item.toMap()..remove('id'); // let SQLite assign the id
    await _db.insert('items', map, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> updateItem(LibraryItem item) async {
    await _db.update(
      'items',
      item.toMap(),
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  /// Points an item at a renamed file. The path is unique, so a clash raises an error the caller handles.
  Future<void> updateItemPath(int id, String path, String fileName) async {
    await _db.update(
      'items',
      {'path': path, 'file_name': fileName},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteItem(int id) async {
    await _db.delete('items', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Wishlist ----

  /// Every row, including hidden deleted ones (the sync needs those).
  Future<List<WishlistEntry>> allWishlist() async {
    final rows = await _db.query('wishlist', orderBy: 'created_at DESC');
    return rows.map(WishlistEntry.fromMap).toList();
  }

  /// Insert or replace one entry.
  Future<void> saveWish(WishlistEntry e) async {
    await _db.insert(
      'wishlist',
      e.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---- Watched flags ----

  Future<List<WatchedFlag>> allWatched() async {
    final rows = await _db.query('watched');
    return rows
        .map(
          (r) => WatchedFlag(
            r['key'] as String,
            false,
            r['updated_at'] as int,
            status: r['watched'] as int,
          ),
        )
        .toList();
  }

  /// Saves many flags in one transaction (a series can mark dozens of episodes at once).
  Future<void> saveWatched(List<WatchedFlag> flags) async {
    final batch = _db.batch();
    for (final f in flags) {
      batch.insert('watched', {
        'key': f.key,
        'watched': f.status,
        'updated_at': f.updatedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  // ---- Downloads (this device only) ----

  Future<List<DownloadRecord>> allDownloads() async {
    final rows = await _db.query('dl_torrents', orderBy: 'position ASC, id ASC');
    return rows.map(DownloadRecord.fromMap).toList();
  }

  /// Inserts a new record and returns its id.
  Future<int> insertDownload(DownloadRecord r) async {
    final map = r.toMap()..remove('id');
    return _db.insert('dl_torrents', map);
  }

  Future<void> saveDownload(DownloadRecord r) async {
    await _db.update('dl_torrents', r.toMap(), where: 'id = ?', whereArgs: [r.id]);
  }

  Future<void> deleteDownload(int id) async {
    await _db.delete('dl_torrents', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearDownloads() async {
    await _db.delete('dl_torrents');
  }

  // ---- Poster overrides ----

  Future<Map<String, String>> allPosterOverrides() async {
    final rows = await _db.query('poster_overrides');
    return {for (final r in rows) r['key'] as String: r['path'] as String};
  }

  Future<void> setPosterOverride(String key, String path) async {
    await _db.insert('poster_overrides', {
      'key': key,
      'path': path,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deletePosterOverride(String key) async {
    await _db.delete('poster_overrides', where: 'key = ?', whereArgs: [key]);
  }

  // ---- TMDB cache ----

  /// A saved answer, or null. An answer of "TMDB found nothing" (`{}`) is only trusted for
  /// [negativeMaxAge], so a title TMDB adds later (or one that failed because of a bad key) is looked up again.
  Future<String?> cacheGet(
    String key, {
    Duration negativeMaxAge = const Duration(days: 3),
  }) async {
    final rows = await _db.query(
      'tmdb_cache',
      where: 'cache_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final json = rows.first['json'] as String;
    final age =
        DateTime.now().millisecondsSinceEpoch -
        (rows.first['fetched_at'] as int);
    if (json == '{}' && age > negativeMaxAge.inMilliseconds) return null;
    return json;
  }

  /// Forgets every saved TMDB answer (the "Refresh cached data" button).
  Future<void> clearTmdbCache() async {
    await _db.delete('tmdb_cache');
  }

  Future<void> cachePut(String key, String json) async {
    await _db.insert('tmdb_cache', {
      'cache_key': key,
      'json': json,
      'fetched_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Signing out: remove everything that belongs to the account. Library and cache stay,
  /// because they describe the files on this device, not the person.
  Future<void> clearUserData() async {
    await _db.delete('wishlist');
    await _db.delete('watched');
  }
}
