// The torrent engine interface used by the rest of the app, plus a stand-in engine.
//
// The default build ships [UnavailableEngine]: the app builds and runs everywhere, and the
// Download buttons explain that torrents are switched off. The real engine lives in
// optional/torrent/ because its native library (libtorrent_flutter, GPL v3) can fail to build
// on some machines. tool/enable_torrents.* copies it into place. Check the GPL v3 licence
// before you distribute builds to other people.

import 'dart:async';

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
  final String
  stateLabel; // the library's own text, for example "Downloading" or "Seeding"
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

/// Stand-in used when the real engine is not installed. Starting it fails with a readable message,
/// which DownloadManager shows in the app, so nothing else needs to special-case it.
class UnavailableEngine implements TorrentEngine {
  static const message =
      'The torrent engine is not included in this build. See "Turn on downloads" in the README.';

  @override
  Future<void> start(String defaultSavePath) async =>
      throw const _EngineMissing();
  @override
  Stream<List<TorrentSnapshot>> get updates => const Stream.empty();
  @override
  Future<int> addMagnet(String magnet, String savePath) async =>
      throw const _EngineMissing();
  @override
  void pause(int id) {}
  @override
  void resume(int id) {}
  @override
  void remove(int id, {required bool deleteFiles}) {}
  @override
  void setDownloadLimit(int bytesPerSecond) {}
  @override
  void setUploadLimit(int bytesPerSecond) {}
  @override
  Future<void> dispose() async {}
}

// An exception whose text is just the readable message (no "Bad state:" prefix).
class _EngineMissing implements Exception {
  const _EngineMissing();
  @override
  String toString() => UnavailableEngine.message;
}

/// Default factory: no real engine. tool/enable_torrents.* replaces this function with the real one.
TorrentEngine createTorrentEngine() => UnavailableEngine();
