// Saves the user's settings on the device using shared_preferences.

import 'dart:math';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/user_profile.dart';

class SettingsStore {
  late SharedPreferences _p;

  Future<void> load() async => _p = await SharedPreferences.getInstance();

  // Folders that are scanned for videos.
  List<String> get folders => _p.getStringList('folders') ?? [];
  set folders(List<String> v) => _p.setStringList('folders', v);

  // TMDB v3 API key typed in by the user.
  String get tmdbKey => _p.getString('tmdbKey') ?? '';
  set tmdbKey(String v) => _p.setString('tmdbKey', v.trim());

  // Use TMDB at all.
  bool get useTmdb => _p.getBool('useTmdb') ?? true;
  set useTmdb(bool v) => _p.setBool('useTmdb', v);

  // Offline mode: never touch the network, use the cache and filename parsing only.
  bool get offlineMode => _p.getBool('offlineMode') ?? false;
  set offlineMode(bool v) => _p.setBool('offlineMode', v);

  // Rescan automatically when the app opens.
  bool get autoScan => _p.getBool('autoScan') ?? true;
  set autoScan(bool v) => _p.setBool('autoScan', v);

  // Browser that opens the linked sites (Watch now, Download): 'system' or a program path (desktop only).
  String get browser => _p.getString('browser') ?? 'system';
  set browser(String v) => _p.setString('browser', v);

  // How the library is ordered: added (newest first), az, za, new (year, newest first), old (year, oldest first).
  String get sort => _p.getString('sort') ?? 'added';
  set sort(String v) => _p.setString('sort', v);

  // The last AniList list that was read (JSON), so the Anime tab also works offline.
  String get aniCache => _p.getString('aniCache') ?? '';
  set aniCache(String v) => _p.setString('aniCache', v);

  // 'vlc' or 'ask'.
  String get player => _p.getString('player') ?? 'vlc';
  set player(String v) => _p.setString('player', v);

  // When the last scan finished (milliseconds since epoch, 0 = never).
  int get lastScan => _p.getInt('lastScan') ?? 0;
  set lastScan(int v) => _p.setInt('lastScan', v);

  // When the last successful sync with the server started (0 = never synced).
  int get lastSync => _p.getInt('lastSync') ?? 0;
  set lastSync(int v) => _p.setInt('lastSync', v);

  // A random id that names this computer on the server (for the library list shown in the web app).
  // Created once and kept; it carries no personal information.
  String get deviceId {
    var id = _p.getString('deviceId');
    if (id == null || id.length < 8) {
      final r = Random.secure();
      id = List.generate(
        24,
        (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[r.nextInt(36)],
      ).join();
      _p.setString('deviceId', id);
    }
    return id;
  }

  // Files the user removed from the library. Scans skip them so they do not come back.
  // The files themselves are never touched.
  List<String> get hiddenPaths => _p.getStringList('hiddenPaths') ?? [];
  set hiddenPaths(List<String> v) => _p.setStringList('hiddenPaths', v);

  // Titles the user moved into or out of Anime by hand: group key -> true (anime) or false (not anime).
  Map<String, bool> get animeOverrides {
    try {
      final m =
          jsonDecode(_p.getString('animeOverrides') ?? '{}')
              as Map<String, dynamic>;
      return m.map((k, v) => MapEntry(k, v == true));
    } catch (_) {
      return {};
    }
  }

  set animeOverrides(Map<String, bool> v) =>
      _p.setString('animeOverrides', jsonEncode(v));

  // How the episode list is drawn on a series page: list, grid or compact.
  String get episodeView => _p.getString('episodeView') ?? 'list';
  set episodeView(String v) => _p.setString('episodeView', v);

  // Fingerprint of the library list last uploaded, so an unchanged library is not sent again.
  String get librarySig => _p.getString('librarySig') ?? '';
  set librarySig(String v) => _p.setString('librarySig', v);

  // ---- Downloads (this device only) ----

  // Download only on Wi-Fi or ethernet. On by default so nobody burns mobile data by accident.
  bool get dlWifiOnly => _p.getBool('dlWifiOnly') ?? true;
  set dlWifiOnly(bool v) => _p.setBool('dlWifiOnly', v);

  // Speed caps in kilobytes per second. 0 means unlimited.
  int get dlDownKb => _p.getInt('dlDownKb') ?? 0;
  set dlDownKb(int v) => _p.setInt('dlDownKb', v);
  int get dlUpKb => _p.getInt('dlUpKb') ?? 512;
  set dlUpKb(int v) => _p.setInt('dlUpKb', v);

  // Stop sharing a file as soon as it has finished downloading.
  bool get dlStopSeeding => _p.getBool('dlStopSeeding') ?? true;
  set dlStopSeeding(bool v) => _p.setBool('dlStopSeeding', v);

  // The download changelog: newest first, each entry {t: ms since epoch, title, event, detail}. Kept on this device only.
  List<Map<String, dynamic>> get dlLog {
    try {
      return [
        for (final e in jsonDecode(_p.getString('dlLog') ?? '[]') as List) Map<String, dynamic>.from(e as Map),
      ];
    } catch (_) {
      return []; // unreadable: start a fresh log
    }
  }

  set dlLog(List<Map<String, dynamic>> v) => _p.setString('dlLog', jsonEncode(v));

  // Default folder for downloads. Empty means "use the platform default".
  String get dlFolder => _p.getString('dlFolder') ?? '';
  set dlFolder(String v) => _p.setString('dlFolder', v);

  // The profile, stored as JSON together with its sharing flag and change time.
  UserProfile get profile {
    final raw = _p.getString('profile');
    if (raw == null) return const UserProfile();
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return UserProfile.fromData(
      j['data'] as Map<String, dynamic>? ?? {},
      shareSources: j['shareSources'] == true,
      updatedAt: j['updatedAt'] as int? ?? 0,
    );
  }

  set profile(UserProfile v) => _p.setString(
    'profile',
    jsonEncode({
      'data': v.dataJson(),
      'shareSources': v.shareSources,
      'updatedAt': v.updatedAt,
    }),
  );

  /// Signing out: forget everything that belongs to the account. Device settings stay.
  Future<void> clearAccountData() async {
    await _p.remove('profile');
    await _p.remove('lastSync');
  }
}
