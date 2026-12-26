// Runs the in-app downloads: adds them to the torrent engine, applies the Wi-Fi-only rule and
// speed limits, keeps progress up to date, and tells the app when a download has finished.
//
// Everything here is per device. Records live in the local database and are never synced.

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/download_models.dart';
import '../core/torrent_link.dart';
import '../data/database.dart';
import '../services/settings_store.dart';
import '../services/libtorrent_engine.dart';
import '../services/torrent_engine.dart';

class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required AppDatabase db,
    required SettingsStore settings,
    required Future<void> Function() onFinished,
    TorrentEngine? engine,
  }) : _db = db,
       _settings = settings,
       _onFinished = onFinished,
       _engine = engine ?? createLibtorrentEngine();

  final AppDatabase _db;
  final SettingsStore _settings;
  final TorrentEngine _engine;
  // Called when a download completes, so the app can rescan and pick the new file up.
  final Future<void> Function() _onFinished;

  /// Downloads run on the desktop app (Windows and Linux).
  static bool get supported => Platform.isWindows || Platform.isLinux;

  List<DownloadRecord> records = [];

  /// Set when the engine could not start (for example a missing native library). Shown in the UI.
  String? engineError;

  bool _started = false;
  bool _metered = false; // true when the device is on mobile data only
  StreamSubscription<List<TorrentSnapshot>>? _engineSub;
  StreamSubscription<List<ConnectivityResult>>? _netSub;
  // When each record was last written to the database, so progress is saved every few seconds, not every tick.
  final Map<int, int> _lastSaved = {};

  bool get networkAllowed =>
      downloadsAllowed(wifiOnly: _settings.dlWifiOnly, metered: _metered);

  // ---- Changelog ----

  /// The download history, newest first (kept on this device, newest 300 entries).
  List<Map<String, dynamic>> get history => _settings.dlLog;

  // Adds one line to the changelog, e.g. event "Started", "Finished", "Failed".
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

  /// Empties the changelog.
  void clearHistory() {
    _settings.dlLog = [];
    notifyListeners();
  }

  // ---- Start-up ----

  /// Loads saved downloads, starts the engine and resumes whatever was unfinished.
  Future<void> init() async {
    if (!supported) return;
    records = await _db.allDownloads();

    // Watch the connection type for the Wi-Fi-only rule.
    final net = Connectivity();
    _metered = _isMetered(await net.checkConnectivity());
    _netSub = net.onConnectivityChanged.listen((result) {
      _metered = _isMetered(result);
      applyNetworkRule();
    });

    try {
      await _engine.start(await defaultFolder());
      _started = true;
      _engineSub = _engine.updates.listen(_onUpdates);
      applyLimits();
      // The engine forgets everything when the app closes, so add unfinished downloads again.
      // It checks the files already on disk and carries on where it stopped.
      for (final r in records.where(
        (r) => r.active && r.status != DownloadStatus.paused,
      )) {
        await _attach(r);
      }
    } catch (e) {
      engineError = e is Exception ? '$e' : 'Downloads are unavailable: $e';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _engineSub?.cancel();
    _netSub?.cancel();
    if (_started) _engine.dispose();
    super.dispose();
  }

  // Mobile data only counts as metered. Wi-Fi or ethernet (even with a VPN on top) does not.
  bool _isMetered(List<ConnectivityResult> r) =>
      r.contains(ConnectivityResult.mobile) &&
      !r.contains(ConnectivityResult.wifi) &&
      !r.contains(ConnectivityResult.ethernet);

  // ---- Folders ----

  /// The folder used when a download does not choose its own.
  Future<String> defaultFolder() async {
    if (_settings.dlFolder.isNotEmpty) return _settings.dlFolder;
    final downloads = await getDownloadsDirectory();
    return p.join(
      (downloads ?? await getApplicationDocumentsDirectory()).path,
      'Reelshelf',
    );
  }

  // ---- Lookups for the UI ----

  /// The newest download for a wishlist entry, or null.
  DownloadRecord? latestFor(String wishUid) {
    for (final r in records) {
      if (r.wishUid == wishUid) return r; // records are newest first
    }
    return null;
  }

  /// True while a download for this title is running, waiting, or still being shared.
  /// Renaming its files then would break the engine's link to them. [normalizedTitle] comes from normalizeTitle().
  bool busyWith(String normalizedTitle, String Function(String) normalize) =>
      records.any(
        (r) =>
            normalize(r.title) == normalizedTitle &&
            (r.active || r.engineId != null),
      );

  // ---- Actions ----

  /// Starts a download. A second add of the same torrent returns the one already there.
  Future<DownloadRecord> add({
    String? wishUid,
    required String title,
    int? year,
    required String magnet,
    String? folder,
  }) async {
    if (!supported)
      throw StateError('Downloads are not available on this platform.');
    if (engineError != null) throw StateError(engineError!);

    final hash = magnetInfoHash(magnet);
    for (final r in records) {
      if (r.active && hash != null && magnetInfoHash(r.magnet) == hash)
        return r;
    }

    final savePath = folder ?? await defaultFolder();
    await Directory(savePath).create(recursive: true);
    final now = DateTime.now().millisecondsSinceEpoch;
    final r = DownloadRecord(
      wishUid: wishUid,
      title: title,
      year: year,
      magnet: magnet.trim(),
      savePath: savePath,
      createdAt: now,
      updatedAt: now,
    );
    r.id = await _db.insertDownload(r);
    records.insert(0, r);
    _log(title, 'Started', savePath);
    await _attach(r);
    notifyListeners();
    return r;
  }

  Future<void> pause(DownloadRecord r) async {
    if (r.engineId != null) _engine.pause(r.engineId!);
    _log(r.title, 'Paused');
    r.status = DownloadStatus.paused;
    r.downRate = 0;
    r.upRate = 0;
    await _save(r);
  }

  Future<void> resume(DownloadRecord r) async {
    _log(r.title, 'Resumed');
    if (!networkAllowed) {
      r.status = DownloadStatus.waitingForWifi;
    } else if (r.engineId != null) {
      _engine.resume(r.engineId!);
      r.status = r.totalBytes > 0
          ? DownloadStatus.downloading
          : DownloadStatus.fetchingInfo;
    } else {
      await _attach(r);
      return;
    }
    await _save(r);
  }

  /// Stops a download and removes its record. Files already written stay unless [deleteFiles] is true.
  Future<void> cancel(DownloadRecord r, {bool deleteFiles = false}) async {
    _log(r.title, r.completed ? 'Removed' : 'Cancelled', deleteFiles ? 'files deleted' : null);
    if (r.engineId != null)
      _engine.remove(r.engineId!, deleteFiles: deleteFiles);
    r.engineId = null;
    if (r.id != null) await _db.deleteDownload(r.id!);
    _lastSaved.remove(r.id);
    records.remove(r);
    notifyListeners();
  }

  /// Removes every record (used when signing out). Downloaded files are kept.
  Future<void> clearAll() async {
    for (final r in List.of(records)) {
      if (r.engineId != null) _engine.remove(r.engineId!, deleteFiles: false);
    }
    records = [];
    _lastSaved.clear();
    await _db.clearDownloads();
    notifyListeners();
  }

  // ---- Settings changes ----

  /// Pushes the speed caps from settings into the engine. Call after the user changes them.
  void applyLimits() {
    if (!_started) return;
    _engine.setDownloadLimit(_settings.dlDownKb * 1024);
    _engine.setUploadLimit(_settings.dlUpKb * 1024);
  }

  /// Pauses or resumes downloads to match the Wi-Fi-only rule and the current connection.
  Future<void> applyNetworkRule() async {
    if (!_started) return;
    final allowed = networkAllowed;
    for (final r in records) {
      if (!allowed && r.running) {
        if (r.engineId != null) _engine.pause(r.engineId!);
        r.status = DownloadStatus.waitingForWifi;
        r.downRate = 0;
        r.upRate = 0;
        await _save(r, notify: false);
      } else if (allowed && r.status == DownloadStatus.waitingForWifi) {
        if (r.engineId != null) {
          _engine.resume(r.engineId!);
          r.status = r.totalBytes > 0
              ? DownloadStatus.downloading
              : DownloadStatus.fetchingInfo;
          await _save(r, notify: false);
        } else {
          await _attach(r);
        }
      }
    }
    notifyListeners();
  }

  // ---- Internals ----

  // Gives a record to the engine, unless the network rule says to wait.
  Future<void> _attach(DownloadRecord r) async {
    if (!networkAllowed) {
      r.status = DownloadStatus.waitingForWifi;
      await _save(r, notify: false);
      return;
    }
    try {
      r.engineId = await _engine.addMagnet(r.magnet, r.savePath);
      r.status = r.totalBytes > 0
          ? DownloadStatus.downloading
          : DownloadStatus.fetchingInfo;
      r.error = null;
    } catch (e) {
      r.status = DownloadStatus.error;
      r.error = 'Could not start: $e';
      _log(r.title, 'Failed', r.error);
    }
    await _save(r, notify: false);
  }

  // Called about once a second with the engine's view of every torrent.
  void _onUpdates(List<TorrentSnapshot> snapshots) {
    final byId = {for (final s in snapshots) s.id: s};
    var changed = false;
    for (final r in records) {
      final s = r.engineId == null ? null : byId[r.engineId];
      if (s == null || !r.running) continue;

      r.downRate = s.downRate;
      r.upRate = s.upRate;
      r.peers = s.peers;
      if (s.hasMetadata) {
        r.totalBytes = s.totalWanted;
        r.doneBytes = s.totalDone;
        r.progress = s.progress.clamp(0.0, 1.0).toDouble();
        r.status = DownloadStatus.downloading;
      } else {
        r.status = DownloadStatus.fetchingInfo;
      }
      changed = true;

      // Finished only when every wanted byte is done (a progress ratio of 0.999 can still be megabytes short).
      if (s.hasMetadata && s.totalWanted > 0 && s.totalDone >= s.totalWanted) {
        _complete(r); // not awaited: it saves and rescans in the background
      } else {
        _saveThrottled(r);
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> _complete(DownloadRecord r) async {
    r.status =
        DownloadStatus.completed; // set first so later updates skip this record
    r.progress = 1.0;
    r.doneBytes = r.totalBytes;
    r.downRate = 0;
    r.upRate = 0;
    _log(r.title, 'Finished', r.totalBytes > 0 ? '${(r.totalBytes / 1048576).toStringAsFixed(0)} MB' : null);
    if (_settings.dlStopSeeding && r.engineId != null) {
      _engine.remove(
        r.engineId!,
        deleteFiles: false,
      ); // stop sharing, keep the files
      r.engineId = null;
    }
    await _save(r);
    try {
      await _onFinished(); // rescan so the new file appears in the library
    } catch (_) {
      // _complete is not awaited, so a failing rescan must not become an unhandled error
    }
  }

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
    r.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await _db.saveDownload(r);
    if (notify) notifyListeners();
  }
}
