// Saves the user's settings on the device using shared_preferences.

import 'dart:math';
import 'dart:convert';
import 'dart:io';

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

  // Browser that opens the linked sites (Watch now): 'system' or a program path (desktop only).
  String get browser => _p.getString('browser') ?? 'system';
  set browser(String v) => _p.setString('browser', v);

  // How the library is ordered: added (newest first), az, za, new (year, newest first), old (year, oldest first).
  String get sort => _p.getString('sort') ?? 'added';
  set sort(String v) => _p.setString('sort', v);

  // The last AniList list that was read (JSON), so the Anime tab also works offline.
  String get aniCache => _p.getString('aniCache') ?? '';
  set aniCache(String v) => _p.setString('aniCache', v);

  // 'inapp', 'system' or 'ask' (or 'custom:<program>' on desktop).
  // Windows plays in the app by default (the default player is the fallback); other systems use the default player.
  // In the video player: where each file was left (milliseconds), so it can resume.
  int resumeMs(String path) => _p.getInt('resume:$path') ?? 0;
  void setResumeMs(String path, int ms) =>
      ms <= 0 ? _p.remove('resume:$path') : _p.setInt('resume:$path', ms);

  // In the video player: the volume (0 to 100) used the last time.
  double get playerVolume => _p.getDouble('playerVolume') ?? 100;
  set playerVolume(double v) => _p.setDouble('playerVolume', v);

  // In the video player: show the time left instead of the total length.
  // Skip intro / Play next at the credits: timestamps from TheIntroDB (a community database).
  bool get introDbEnabled => _p.getBool('introDbEnabled') ?? true;
  set introDbEnabled(bool v) => _p.setBool('introDbEnabled', v);

  // Optional TheIntroDB API key. Reading works without one; a key raises the request limits.
  String get introDbKey => _p.getString('introDbKey') ?? '';
  set introDbKey(String v) => _p.setString('introDbKey', v.trim());

  bool get timeRemaining => _p.getBool('timeRemaining') ?? false;
  set timeRemaining(bool v) => _p.setBool('timeRemaining', v);

  // Start an episode as soon as it opens. Off: it opens paused at its start or resume point.
  bool get autoplayOpen => _p.getBool('autoplayOpen') ?? true;
  set autoplayOpen(bool v) => _p.setBool('autoplayOpen', v);

  // When an episode ends, start the next one by itself. Off: the next one opens paused.
  bool get autoplayNext => _p.getBool('autoplayNext') ?? true;
  set autoplayNext(bool v) => _p.setBool('autoplayNext', v);

  // 'system' = the system's default video player. 'vlc' was the old name for it, so it reads as 'system'.
  String get player {
    final v = _p.getString('player');
    if (v == null) return (Platform.isWindows || Platform.isAndroid) ? 'inapp' : 'system';
    return v == 'vlc' ? 'system' : v;
  }
  set player(String v) => _p.setString('player', v);

  // When the last scan finished (milliseconds since epoch, 0 = never).
  int get lastScan => _p.getInt('lastScan') ?? 0;
  set lastScan(int v) => _p.setInt('lastScan', v);

  // When the last successful sync with the server started (0 = never synced).
  int get lastSync => _p.getInt('lastSync') ?? 0;
  set lastSync(int v) => _p.setInt('lastSync', v);

  // The server's clock at the last sync (minus a minute of overlap). Only newer changes are asked for.
  int get lastServerSync => _p.getInt('lastServerSync') ?? 0;
  set lastServerSync(int v) => _p.setInt('lastServerSync', v);

  // Download status to other devices: false = every 10 s while downloading, true = every minute (saver).
  bool get dlStatusSaver => _p.getBool('dlStatusSaver') ?? false;
  set dlStatusSaver(bool v) => _p.setBool('dlStatusSaver', v);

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

  // ---- Downloads (this device only, Android) ----

  // Download only on Wi-Fi or ethernet. On by default so nobody burns mobile data by accident.
  bool get dlWifiOnly => _p.getBool('dlWifiOnly') ?? true;
  set dlWifiOnly(bool v) => _p.setBool('dlWifiOnly', v);

  // Download only on the Wi-Fi networks in [dlNetworks] (when that list is not empty).
  bool get dlNamedOnly => _p.getBool('dlNamedOnly') ?? false;
  set dlNamedOnly(bool v) => _p.setBool('dlNamedOnly', v);
  List<String> get dlNetworks => _p.getStringList('dlNetworks') ?? [];
  set dlNetworks(List<String> v) => _p.setStringList('dlNetworks', v);

  // Speed caps in kilobytes per second, 0 = unlimited. One pair for Wi-Fi, one for mobile data.
  int get dlDownKb => _p.getInt('dlDownKb') ?? 0;
  set dlDownKb(int v) => _p.setInt('dlDownKb', v);
  int get dlUpKb => _p.getInt('dlUpKb') ?? 512;
  set dlUpKb(int v) => _p.setInt('dlUpKb', v);
  int get dlMobDownKb => _p.getInt('dlMobDownKb') ?? 0;
  set dlMobDownKb(int v) => _p.setInt('dlMobDownKb', v);
  int get dlMobUpKb => _p.getInt('dlMobUpKb') ?? 64;
  set dlMobUpKb(int v) => _p.setInt('dlMobUpKb', v);

  // Schedule: only download between these times (minutes after midnight; may cross midnight).
  bool get dlScheduleOn => _p.getBool('dlScheduleOn') ?? false;
  set dlScheduleOn(bool v) => _p.setBool('dlScheduleOn', v);
  int get dlStartMin => _p.getInt('dlStartMin') ?? 23 * 60;
  set dlStartMin(int v) => _p.setInt('dlStartMin', v);
  int get dlEndMin => _p.getInt('dlEndMin') ?? 6 * 60;
  set dlEndMin(int v) => _p.setInt('dlEndMin', v);

  // How many downloads run at the same time. The rest wait in the queue.
  int get dlMaxActive => _p.getInt('dlMaxActive') ?? 2;
  set dlMaxActive(int v) => _p.setInt('dlMaxActive', v);

  // Sharing after a download finishes: 'never', 'ratio', 'time' or 'forever'.
  String get dlSeedMode => _p.getString('dlSeedMode') ?? 'never';
  set dlSeedMode(String v) => _p.setString('dlSeedMode', v);
  double get dlSeedRatio => _p.getDouble('dlSeedRatio') ?? 1.0;
  set dlSeedRatio(double v) => _p.setDouble('dlSeedRatio', v);
  int get dlSeedHours => _p.getInt('dlSeedHours') ?? 24;
  set dlSeedHours(int v) => _p.setInt('dlSeedHours', v);

  // Default folder for downloads. Empty means "the first video folder".
  String get dlFolder => _p.getString('dlFolder') ?? '';
  set dlFolder(String v) => _p.setString('dlFolder', v);

  // The download changelog: newest first, each entry {t: ms since epoch, title, event, detail}.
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
    await _p.remove('lastServerSync'); // the next sign-in starts with a full sync
  }
}
