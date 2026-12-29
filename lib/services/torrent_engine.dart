// The torrent engine interface used by the rest of the app, plus a stand-in engine.
//
// Android uses NativeTorrentEngine (native_torrent_engine.dart, backed by libtorrent4j in Kotlin).
// Every other platform gets [UnavailableEngine], so the app builds and runs everywhere (Windows, Linux)
// and the Downloads screen simply explains that torrents are Android-only.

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
    this.name = '',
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
  final String name; // file or folder name of the content, empty until the file list is known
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

  /// Text naming the call the engine died in last time (a native crash), or null when the last run was clean.
  Future<String?> crashNote();

  Future<void> dispose();
}

/// Stand-in used on platforms without the real engine (everything except Android). Starting it fails with a readable message,
/// which DownloadManager shows in the app, so nothing else needs to special-case it.
class UnavailableEngine implements TorrentEngine {
  static const message = 'Torrent downloads are only available in the Android app.';

  @override
  Future<void> start(String defaultSavePath) async => throw const _EngineMissing();
  @override
  Stream<List<TorrentSnapshot>> get updates => const Stream.empty();
  @override
  Future<int> addMagnet(String magnet, String savePath) async => throw const _EngineMissing();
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
  Future<String?> crashNote() async => null;
  @override
  Future<void> dispose() async {}
}

// An exception whose text is just the readable message (no "Bad state:" prefix).
class _EngineMissing implements Exception {
  const _EngineMissing();
  @override
  String toString() => UnavailableEngine.message;
}
