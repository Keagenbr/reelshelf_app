// The only file that talks to the torrent library.
//
// The rest of the app uses the small [TorrentEngine] interface below. If the library changes
// or is replaced (for example by a pure-Dart one), only [LibtorrentEngine] needs rewriting.
//
// Library: libtorrent_flutter (native libtorrent, the engine behind qBittorrent).
// It is licensed GPL v3. That is fine for a private app, but check it before you distribute
// builds to other people.

import 'dart:async';

import 'package:libtorrent_flutter/libtorrent_flutter.dart';

/// A snapshot of one torrent, copied out of the library so the app never depends on its types.
class TorrentSnapshot {
  const TorrentSnapshot({
    required this.id,
    required this.stateLabel,
    required this.progress,
    required this.downRate,
    required this.upRate,
    required this.peers,
    required this.hasMetadata,
    required this.totalDone,
    required this.totalWanted,
  });

  final int id;
  final String stateLabel; // the library's own text, for example "Downloading" or "Seeding"
  final double progress; // 0.0 to 1.0
  final int downRate; // bytes per second
  final int upRate;
  final int peers;
  final bool hasMetadata; // true once the file list is known
  final int totalDone; // bytes
  final int totalWanted; // bytes
}

abstract class TorrentEngine {
  /// Starts the engine once. Files go to [defaultSavePath] unless a download says otherwise.
  Future<void> start(String defaultSavePath);

  /// Fires about once a second with every torrent the engine currently holds.
  Stream<List<TorrentSnapshot>> get updates;

  /// Adds a magnet link and returns the engine's id for it.
  Future<int> addMagnet(String magnet, String savePath);

  void pause(int id);
  void resume(int id);

  /// Removes a torrent from the engine. [deleteFiles] also deletes what was downloaded.
  void remove(int id, {required bool deleteFiles});

  /// Speed caps in bytes per second. 0 means unlimited.
  void setDownloadLimit(int bytesPerSecond);
  void setUploadLimit(int bytesPerSecond);

  Future<void> dispose();
}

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
