// Runs the in-app torrent downloads (Android): puts them in the engine, keeps the queue, applies the
// network rules (Wi-Fi only, allowed networks, schedule), speed limits and seeding limits, keeps the
// notification up to date, and tells the app when a download has finished.
//
// Everything here is per device. Records live in the local database. Only a status summary is sent to your own server, so a
// computer can show progress (see core/remote_downloads.dart).

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/download_models.dart';
import '../core/filename_parser.dart';
import '../core/torrent_link.dart';
import '../data/database.dart';
import '../services/download_service.dart';
import '../services/engine_factory.dart';
import '../services/settings_store.dart';
import '../services/crash_log.dart';
import '../services/torrent_engine.dart';

class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required AppDatabase db,
    required SettingsStore settings,
    required Future<void> Function() onFinished,
    Future<void> Function(DownloadRecord)? onCompleted,
    TorrentEngine? engine,
  }) : _db = db,
       _settings = settings,
       _onFinished = onFinished,
       _onCompleted = onCompleted,
       _engine = engine ?? createTorrentEngine();

  final AppDatabase _db;
  final SettingsStore _settings;
  final TorrentEngine _engine;
  final DownloadService _service = DownloadService();
  // Called when a download completes, so the app can rescan and pick the new file up.
  final Future<void> Function() _onFinished;
  // Called after the rescan, with the finished record, so the app can tidy the wishlist.
  final Future<void> Function(DownloadRecord)? _onCompleted;

  /// Downloads run on Android only.
  static bool get supported => Platform.isAndroid;

  List<DownloadRecord> records = []; // in queue order

  // The name the torrent will use inside the save folder. Known from the engine once the file list
  // arrives; until then (for example while "Waiting for Wi-Fi") the magnet's "dn=" name is used.
  static String _expectedName(DownloadRecord r) {
    if (r.contentName.isNotEmpty) return r.contentName;
    try {
      final dn = Uri.parse(r.magnet).queryParameters['dn'];
      return dn == null ? '' : dn.replaceAll('+', ' ').trim();
    } catch (_) {
      return '';
    }
  }
  /// Files and folders that are still being downloaded. The library ignores everything under them,
  /// so a half-finished movie never shows up as "Continue watching".
  Set<String> get partialPaths => {
    for (final r in records)
      if (!r.finished && _expectedName(r).isNotEmpty) p.join(r.savePath, _expectedName(r)),
  };

  /// True when [path] sits directly in a save folder of an unfinished download whose title matches
  /// the file's name. Backup for downloads whose real file name is not known yet.
  bool looksLikeActive(String path) {
    final parsed = FilenameParser.parse(p.basenameWithoutExtension(path));
    final wanted = normalizeTitle(parsed.title);
    for (final r in records) {
      if (r.finished || r.status == DownloadStatus.error) continue;
      if (!p.isWithin(r.savePath, path)) continue;
      final rp = FilenameParser.parse(r.title);
      final ry = r.year ?? rp.year;
      if (normalizeTitle(rp.title) == wanted &&
          (parsed.year == null || ry == null || parsed.year == ry)) {
        return true;
      }
    }
    return false;
  }

  /// The finished download for a title, or null.
  DownloadRecord? finishedFor(String title, int? year) => _match(title, year, finished: true);

  DownloadRecord? _match(String title, int? year, {required bool finished}) {
    final wanted = normalizeTitle(title);
    for (final r in records) {
      if (finished ? !r.finished : (r.finished || r.status == DownloadStatus.error)) continue;
      final parsed = FilenameParser.parse(r.title);
      final ry = r.year ?? parsed.year;
      if (normalizeTitle(parsed.title) == wanted && (year == null || ry == null || ry == year)) {
        return r;
      }
    }
    return null;
  }

  /// The unfinished download for a title (matched the same way the library matches files), or null.
  /// Failed downloads do not count: the wish goes back to "Wanted".
  DownloadRecord? activeFor(String title, int? year) => _match(title, year, finished: false);
  /// Set when the engine could not start (for example a missing native library). Shown in the UI.
  String? engineError;

  bool _started = false;
  bool _onWifi = false; // Wi-Fi or ethernet
  bool _onMobile = false; // mobile data and no Wi-Fi
  String? _ssid; // name of the connected Wi-Fi, when it can be read
  bool _allPaused = false; // "Pause all" was used: sharing is held too
  StreamSubscription<List<TorrentSnapshot>>? _engineSub;
  StreamSubscription<List<ConnectivityResult>>? _netSub;
  Timer? _clock; // re-checks the schedule and the seeding limits
  final Map<int, int> _lastSaved = {}; // record id -> when it was last written to the database
  final Map<int, int> _lastTick = {}; // record id -> when its numbers last arrived

  // ---- Changelog ----

  /// The download history, newest first (kept on this device, newest 300 entries).
  List<Map<String, dynamic>> get history => _settings.dlLog;

  void _log(String title, String event, [String? detail]) {
    final all = _settings.dlLog;
    all.insert(0, {
      't': DateTime.now().millisecondsSinceEpoch,
      'title': title,
      'event': event,
      if (detail != null) 'detail': detail,
    });
    _settings.dlLog = all.take(300).toList(); // old entries fall off the end
  }

  void clearHistory() {
    _settings.dlLog = [];
    notifyListeners();
  }

  // ---- Network rules ----

  /// Why downloads may not use the network right now, or null when they may.
  String? get blockReason {
    final now = DateTime.now();
    return downloadBlockReason(
      wifiOnly: _settings.dlWifiOnly,
      onWifi: _onWifi,
      onMobile: _onMobile,
      onlyNamedNetworks: _settings.dlNamedOnly,
      allowedNetworks: _settings.dlNetworks,
      ssid: _ssid,
      scheduleOn: _settings.dlScheduleOn,
      startMin: _settings.dlStartMin,
      endMin: _settings.dlEndMin,
      nowMin: now.hour * 60 + now.minute,
    );
  }

  /// The name of the Wi-Fi the phone is on (for "Add this network" in settings), or null.
  Future<String?> currentWifiName() async {
    await _readSsid();
    return _ssid;
  }

  // Wi-Fi names need the location permission on Android. Quotes around the name are removed.
  Future<void> _readSsid() async {
    if (!_onWifi) {
      _ssid = null;
      return;
    }
    try {
      var name = await NetworkInfo().getWifiName();
      if (name != null) {
        name = name.replaceAll('"', '').trim();
        if (name.isEmpty || name == '<unknown ssid>') name = null;
      }
      // In the background Android may hide the name: keep the last known one while still on Wi-Fi.
      if (name != null) _ssid = name;
    } catch (_) {
      // keep the last known name
    }
  }

  void _setNetwork(List<ConnectivityResult> r) {
    _onWifi = r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);
    _onMobile = !_onWifi && r.contains(ConnectivityResult.mobile);
    if (!_onWifi) _ssid = null;
  }

  // ---- Start-up ----

  /// Loads saved downloads, starts the engine and the notification service, and resumes the queue.
  Future<void> init() async {
    if (!supported) return;
    records = await _db.allDownloads();
    // The engine forgets everything when the app closes: every unfinished download starts queued again.
    for (final r in records) {
      if (r.downloading) {
        r.status = DownloadStatus.queued;
      } else if (r.status == DownloadStatus.seeding && _settings.dlSeedMode == 'never') {
        r.status = DownloadStatus.completed;
      }
    }

    await _service.init();
    _service.onButton = (id) {
      if (id == 'toggle') _allPaused || !records.any((r) => r.running) ? resumeAll() : pauseAll();
    };

    final net = Connectivity();
    _setNetwork(await net.checkConnectivity());
    await _readSsid();
    _netSub = net.onConnectivityChanged.listen((r) async {
      _setNetwork(r);
      await _readSsid();
      await reconcile();
    });

    try {
      await _engine.start(await defaultFolder());
      _started = true;
      _engineSub = _engine.updates.listen(_onUpdates);
      // If the app crashed inside the torrent library last time, record which call it was in the log.
      final note = await _engine.crashNote();
      if (note != null) {
        _log('Torrent engine', 'Crashed last time', note);
        // Also add it to the crash log, so it can be copied or sent with the rest.
        CrashLog.instance.record('Torrent engine crash', 'The app was inside this torrent call when it died: $note');
      }
    } catch (e) {
      engineError = e is Exception ? '$e' : 'Downloads are unavailable: $e';
    }
    // Every 30 seconds: schedule start/end and the seeding time limit.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => reconcile());
    await reconcile();
  }

  @override
  void dispose() {
    _engineSub?.cancel();
    _netSub?.cancel();
    _clock?.cancel();
    _service.dispose();
    if (_started) _engine.dispose();
    super.dispose();
  }

  // ---- Folders ----

  /// The folder used when a download does not choose its own: the one set in settings,
  /// otherwise the first video folder, otherwise Movies/Reelshelf.
  Future<String> defaultFolder() async {
    if (_settings.dlFolder.isNotEmpty) return _settings.dlFolder;
    if (_settings.folders.isNotEmpty) return _settings.folders.first;
    return '/storage/emulated/0/Movies/Reelshelf';
  }

  // Android 11+ needs "all files access" to write to shared folders. Without it the app's own folder is used.
  Future<String> _writableFolder(String wanted) async {
    try {
      if (wanted.startsWith('/storage/emulated/0') && !await Permission.manageExternalStorage.isGranted) {
        if (!await Permission.manageExternalStorage.request().isGranted) {
          final own = await getExternalStorageDirectory();
          if (own != null) return '${own.path}/Reelshelf';
        }
      }
    } catch (_) {
      // ask nothing more: try the folder as it is
    }
    return wanted;
  }

  // ---- Actions ----

  /// Starts a download (it joins the queue). A second add of the same torrent returns the one already there.
  Future<DownloadRecord> add({required String title, int? year, required String magnet, String? folder}) async {
    if (!supported) throw StateError('Downloads are only available on Android.');
    if (engineError != null) throw StateError(engineError!);

    final hash = magnetInfoHash(magnet);
    for (final r in records) {
      if (!r.finished && hash != null && magnetInfoHash(r.magnet) == hash) return r;
    }

    final savePath = await _writableFolder(folder ?? await defaultFolder());
    await Directory(savePath).create(recursive: true);
    final now = DateTime.now().millisecondsSinceEpoch;
    final r = DownloadRecord(
      title: title,
      year: year,
      magnet: magnet.trim(),
      savePath: savePath,
      position: records.isEmpty ? 0 : records.map((x) => x.position).reduce((a, b) => a > b ? a : b) + 1,
      createdAt: now,
      updatedAt: now,
    );
    r.id = await _db.insertDownload(r);
    records.add(r);
    _log(title, 'Started', savePath);
    await _service.askPermission(); // the notification needs it on Android 13+
    await reconcile();
    return r;
  }

  Future<void> pause(DownloadRecord r) async {
    _log(r.title, 'Paused');
    if (r.engineId != null && !r.held) _engine.pause(r.engineId!);
    r.held = true;
    r.status = DownloadStatus.paused;
    r.downRate = 0;
    r.upRate = 0;
    await _save(r, notify: false);
    await reconcile(); // the freed slot goes to the next one in the queue
  }

  Future<void> resume(DownloadRecord r) async {
    _log(r.title, 'Resumed');
    _allPaused = false;
    r.status = DownloadStatus.queued;
    r.error = null;
    await _save(r, notify: false);
    await reconcile();
  }

  /// Pauses everything that is downloading or being shared.
  Future<void> pauseAll() async {
    _allPaused = true;
    for (final r in records.where((r) => r.downloading)) {
      if (r.engineId != null && !r.held) _engine.pause(r.engineId!);
      r.held = true;
      r.status = DownloadStatus.paused;
      r.downRate = 0;
      r.upRate = 0;
      await _save(r, notify: false);
    }
    _log('All downloads', 'Paused');
    await reconcile();
  }

  Future<void> resumeAll() async {
    _allPaused = false;
    for (final r in records.where((r) => r.status == DownloadStatus.paused)) {
      r.status = DownloadStatus.queued;
      await _save(r, notify: false);
    }
    _log('All downloads', 'Resumed');
    await reconcile();
  }

  /// Stops a download and removes its record. Files already written stay unless [deleteFiles] is true.
  Future<void> cancel(DownloadRecord r, {bool deleteFiles = false}) async {
    _log(r.title, r.finished ? 'Removed' : 'Cancelled', deleteFiles ? 'files deleted' : null);
    if (r.engineId != null) _engine.remove(r.engineId!, deleteFiles: deleteFiles);
    r.engineId = null;
    if (r.id != null) await _db.deleteDownload(r.id!);
    _lastSaved.remove(r.id);
    _lastTick.remove(r.id);
    records.remove(r);
    await reconcile();
  }

  /// Moves a download in the queue (drag and drop). Indexes follow Flutter's ReorderableListView.
  Future<void> reorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    final r = records.removeAt(oldIndex);
    records.insert(newIndex, r);
    for (var i = 0; i < records.length; i++) {
      records[i].position = i;
      await _save(records[i], notify: false);
    }
    await reconcile();
  }

  /// Puts a download first in the queue so it runs next.
  Future<void> moveToTop(DownloadRecord r) async {
    final i = records.indexOf(r);
    if (i > 0) await reorder(i, 0);
  }

  /// Removes every record (used when signing out). Downloaded files are kept.
  Future<void> clearAll() async {
    for (final r in List.of(records)) {
      if (r.engineId != null) _engine.remove(r.engineId!, deleteFiles: false);
    }
    records = [];
    _lastSaved.clear();
    _lastTick.clear();
    await _db.clearDownloads();
    await reconcile();
  }

  // ---- The queue and the rules ----

  /// Decides for every download whether it runs, waits in the queue, or waits for the network rules.
  /// Called whenever something changes (a download is added, paused, finished; the network or a setting changes)
  /// and every 30 seconds for the schedule.
  Future<void> reconcile() async {
    if (_started) {
      final block = blockReason;
      var used = 0;
      for (final r in records) {
        final before = r.status;
        if (r.status == DownloadStatus.paused ||
            r.status == DownloadStatus.error ||
            r.status == DownloadStatus.completed) {
          continue;
        }
        if (r.status == DownloadStatus.seeding) {
          // Sharing follows the network rules but takes no download slot.
          if (block != null || _allPaused) {
            _hold(r);
          } else {
            await _run(r);
          }
          continue;
        }
        if (block != null) {
          _hold(r);
          r.status = DownloadStatus.waiting;
          r.waitReason = block;
        } else if (used < _settings.dlMaxActive) {
          used++;
          r.waitReason = null;
          await _run(r);
        } else {
          _hold(r);
          r.status = DownloadStatus.queued;
          r.waitReason = null;
        }
        if (r.status != before) await _save(r, notify: false);
      }
      applyLimits();
      _checkSeeding();
    }
    await _syncService();
    notifyListeners();
  }

  // Pauses the engine copy of a download (the record keeps its place).
  void _hold(DownloadRecord r) {
    if (r.engineId != null && !r.held) _engine.pause(r.engineId!);
    r.held = true;
    r.downRate = 0;
    r.upRate = 0;
  }

  // Makes sure the engine is moving this download.
  Future<void> _run(DownloadRecord r) async {
    if (r.engineId == null) {
      await _attach(r);
      return;
    }
    if (r.held) {
      _engine.resume(r.engineId!);
      r.held = false;
    }
    if (r.status == DownloadStatus.queued || r.status == DownloadStatus.waiting) {
      r.status = r.totalBytes > 0 ? DownloadStatus.downloading : DownloadStatus.fetchingInfo;
    }
  }

  // Gives a record to the engine. It checks the files already on disk and carries on where it stopped.
  Future<void> _attach(DownloadRecord r) async {
    try {
      r.engineId = await _engine.addMagnet(r.magnet, r.savePath);
      r.held = false;
      r.error = null;
      if (r.status == DownloadStatus.queued || r.status == DownloadStatus.waiting) {
        r.status = r.totalBytes > 0 ? DownloadStatus.downloading : DownloadStatus.fetchingInfo;
      }
    } catch (e) {
      r.status = DownloadStatus.error;
      r.error = 'Could not start: $e';
      _log(r.title, 'Failed', r.error);
    }
    await _save(r, notify: false);
  }

  /// Applies the speed caps for the current connection (mobile data has its own pair).
  void applyLimits() {
    if (!_started) return;
    final mobile = _onMobile;
    _engine.setDownloadLimit((mobile ? _settings.dlMobDownKb : _settings.dlDownKb) * 1024);
    _engine.setUploadLimit((mobile ? _settings.dlMobUpKb : _settings.dlUpKb) * 1024);
  }

  // ---- Progress from the engine ----

  // Called about once a second with the engine's view of every torrent.
  void _onUpdates(List<TorrentSnapshot> snapshots) {
    final byId = {for (final s in snapshots) s.id: s};
    final now = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    for (final r in List.of(records)) {
      final s = r.engineId == null ? null : byId[r.engineId];
      if (s == null || r.held) continue;

      // Bytes shared since the last tick, for the seeding ratio.
      final id = r.id ?? 0;
      final secs = (now - (_lastTick[id] ?? now)) / 1000.0;
      _lastTick[id] = now;
      r.uploadedBytes += (s.upRate * secs).round();
      r.downRate = s.downRate;
      r.upRate = s.upRate;
      r.peers = s.peers;
      changed = true;
      if (s.name.isNotEmpty && s.name != r.contentName) {
        r.contentName = s.name; // remembered so the library can skip the half-done file
        _saveThrottled(r);
      }

      if (r.status == DownloadStatus.seeding) {
        _saveThrottled(r);
        continue; // the seeding limit is checked in _checkSeeding
      }
      if (r.status != DownloadStatus.fetchingInfo && r.status != DownloadStatus.downloading) continue;

      if (s.hasMetadata) {
        r.totalBytes = s.totalWanted;
        r.doneBytes = s.totalDone;
        r.progress = s.progress.clamp(0.0, 1.0).toDouble();
        r.status = DownloadStatus.downloading;
      } else {
        r.status = DownloadStatus.fetchingInfo;
      }

      // Finished only when every wanted byte is done (a ratio of 0.999 can still be megabytes short).
      if (s.hasMetadata && s.totalWanted > 0 && s.totalDone >= s.totalWanted) {
        _complete(r); // not awaited: it saves and rescans in the background
      } else {
        _saveThrottled(r);
      }
    }
    _checkSeeding();
    if (changed) {
      _syncService();
      notifyListeners();
    }
  }

  Future<void> _complete(DownloadRecord r) async {
    r.progress = 1.0;
    r.doneBytes = r.totalBytes;
    r.downRate = 0;
    r.finishedAt = DateTime.now().millisecondsSinceEpoch;
    _log(r.title, 'Finished', r.totalBytes > 0 ? '${(r.totalBytes / 1048576).toStringAsFixed(0)} MB' : null);
    if (_settings.dlSeedMode == 'never') {
      _stopSharing(r); // sets completed
    } else {
      r.status = DownloadStatus.seeding; // keeps sharing until the limit is reached
    }
    await _save(r);
    try {
      await _onFinished(); // rescan so the new file appears in the library
    } catch (_) {
      // _complete is not awaited, so a failing rescan must not become an unhandled error
    }
    try {
      await _onCompleted?.call(r); // for example: take the title off the wishlist
    } catch (_) {}
    await reconcile(); // a slot is free: start the next queued download
  }

  // Stops sharing a finished download but keeps its files.
  void _stopSharing(DownloadRecord r) {
    if (r.engineId != null) _engine.remove(r.engineId!, deleteFiles: false);
    r.engineId = null;
    r.held = false;
    r.upRate = 0;
    r.status = DownloadStatus.completed;
  }

  // Stops the downloads that reached their seeding ratio or time.
  void _checkSeeding() {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final r in records.where((r) => r.status == DownloadStatus.seeding)) {
      if (shouldStopSeeding(
        mode: _settings.dlSeedMode,
        ratioLimit: _settings.dlSeedRatio,
        hoursLimit: _settings.dlSeedHours,
        uploaded: r.uploadedBytes,
        total: r.totalBytes,
        finishedAt: r.finishedAt,
        nowMs: now,
      )) {
        _stopSharing(r);
        _log(r.title, 'Stopped sharing', 'shared ${(r.uploadedBytes / 1048576).toStringAsFixed(0)} MB');
        _save(r, notify: false);
      }
    }
  }

  // ---- Notification ----

  Future<void> _syncService() async {
    if (!_started) return;
    final live = records.where((r) => r.downloading || r.status == DownloadStatus.seeding).toList();
    final paused = records.any((r) => r.status == DownloadStatus.paused);
    if (live.isEmpty && !(paused && _allPaused)) {
      await _service.stop();
      return;
    }
    final running = records.where((r) => r.running).toList();
    final down = running.fold<int>(0, (a, r) => a + r.downRate);
    final up = records.fold<int>(0, (a, r) => a + (r.held ? 0 : r.upRate));
    String text;
    if (_allPaused && running.isEmpty) {
      text = 'Paused';
    } else if (running.isNotEmpty) {
      text = '${running.length} downloading  ↓ ${_speed(down)}  ↑ ${_speed(up)}';
    } else {
      final why = records.map((r) => r.waitReason).whereType<String>().firstOrNull;
      text = why ?? (live.any((r) => r.status == DownloadStatus.queued) ? 'Queued' : 'Sharing  ↑ ${_speed(up)}');
    }
    // Pull the notification down (expand it) to see every download on its own line.
    final lines = <String>[];
    final shown = live.where((r) => r.status != DownloadStatus.seeding).toList();
    for (final r in shown.take(6)) {
      final parsed = FilenameParser.parse(r.title);
      final name = parsed.title.isEmpty ? r.title : parsed.title;
      final pct = '${(r.progress * 100).round()}%';
      final detail = r.status == DownloadStatus.fetchingInfo
          ? 'finding file…'
          : r.held || r.status == DownloadStatus.queued
              ? 'queued'
              : r.status == DownloadStatus.waiting
                  ? 'waiting'
                  : '$pct · ${_speed(r.downRate)}';
      lines.add('• $name — $detail');
    }
    if (shown.length > 6) lines.add('+ ${shown.length - 6} more');
    await _service.show(text: [text, ...lines].join('\n'), paused: _allPaused);
  }

  static String _speed(int bytesPerSecond) {
    final mb = bytesPerSecond / 1048576;
    return mb >= 1 ? '${mb.toStringAsFixed(1)} MB/s' : '${(bytesPerSecond / 1024).round()} KB/s';
  }

  // ---- Saving ----

  // Saves progress to the database at most every 5 seconds per download.
  void _saveThrottled(DownloadRecord r) {
    final id = r.id;
    if (id == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (_lastSaved[id] ?? 0) < 5000) return;
    _lastSaved[id] = now;
    _db.saveDownload(r..updatedAt = now);
  }

  Future<void> _save(DownloadRecord r, {bool notify = true}) async {
    if (r.id == null) return;
    r.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _db.saveDownload(r);
    if (notify) notifyListeners();
  }
}
