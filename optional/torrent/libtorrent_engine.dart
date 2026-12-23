// The real torrent engine, backed by the libtorrent_flutter package (native libtorrent, GPL v3).
//
// This file is NOT part of the normal build, so the app compiles on machines where the native
// torrent library cannot be built. To switch downloads on, run tool/enable_torrents.ps1 (Windows)
// or tool/enable_torrents.sh (Linux). See the README, section "Turn on downloads".

import 'package:libtorrent_flutter/libtorrent_flutter.dart';

import 'torrent_engine.dart';

/// [TorrentEngine] backed by the libtorrent_flutter package.
class LibtorrentEngine implements TorrentEngine {
  LibtorrentFlutter? _engine;

  LibtorrentFlutter get _e {
    final e = _engine;
    if (e == null) throw StateError('The torrent engine has not been started.');
    return e;
  }

  @override
  Future<void> start(String defaultSavePath) async {
    // The library must be initialised once, before anything else.
    await LibtorrentFlutter.init(defaultSavePath: defaultSavePath);
    _engine = LibtorrentFlutter.instance;
  }

  @override
  Stream<List<TorrentSnapshot>> get updates => _e.torrentUpdates.map((all) {
        // The library sends a map of id -> info. Copy the fields we need.
        return [
          for (final entry in all.entries)
            TorrentSnapshot(
              id: entry.key,
              stateLabel: entry.value.state.label,
              progress: entry.value.progress.toDouble(),
              downRate: entry.value.downloadRate.toInt(),
              upRate: entry.value.uploadRate.toInt(),
              peers: entry.value.numPeers.toInt(),
              hasMetadata: entry.value.hasMetadata,
              totalDone: entry.value.totalDone.toInt(),
              totalWanted: entry.value.totalWanted.toInt(),
            ),
        ];
      });

  // Future<int>.value accepts either an int or a Future<int>, so this works whichever the library returns.
  @override
  Future<int> addMagnet(String magnet, String savePath) => Future<int>.value(_e.addMagnet(magnet, savePath));

  @override
  void pause(int id) => _e.pauseTorrent(id);

  @override
  void resume(int id) => _e.resumeTorrent(id);

  @override
  void remove(int id, {required bool deleteFiles}) => _e.removeTorrent(id, deleteFiles: deleteFiles);

  @override
  void setDownloadLimit(int bytesPerSecond) => _e.setDownloadLimit(bytesPerSecond);

  @override
  void setUploadLimit(int bytesPerSecond) => _e.setUploadLimit(bytesPerSecond);

  @override
  Future<void> dispose() async {
    await _engine?.dispose();
    _engine = null;
  }
}

/// Used by DownloadManager when torrents are switched on.
TorrentEngine createLibtorrentEngine() => LibtorrentEngine();
