// The real torrent engine for Android.
//
// The work is done in Kotlin (android/app/src/main/kotlin/.../TorrentBridge.kt), which wraps the
// libtorrent4j library. This class only talks to it over a MethodChannel and turns the replies
// into the TorrentSnapshot objects the rest of the app uses.

import 'dart:async';

import 'package:flutter/services.dart';

import 'torrent_engine.dart';

class NativeTorrentEngine implements TorrentEngine {
  // Must match CHANNEL in TorrentBridge.kt.
  static const MethodChannel _channel = MethodChannel('reelshelf/torrent');

  final StreamController<List<TorrentSnapshot>> _updates = StreamController<List<TorrentSnapshot>>.broadcast();
  Timer? _timer;
  bool _polling = false;

  @override
  Future<void> start(String defaultSavePath) async {
    try {
      await _channel.invokeMethod('start', {'path': defaultSavePath});
    } on PlatformException catch (e) {
      throw _EngineError(e.message ?? 'The torrent engine could not start.');
    } on MissingPluginException {
      throw const _EngineError('The torrent engine is missing from this build.');
    }
    // Ask for progress once a second and pass it on.
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  // Asks Kotlin for the state of every torrent and publishes it. Skips a beat if the last ask is still running.
  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final raw = await _channel.invokeListMethod<Map>('snapshot') ?? const <Map>[];
      final list = <TorrentSnapshot>[
        for (final m in raw)
          TorrentSnapshot(
            id: (m['id'] as num).toInt(),
            stateLabel: '${m['state']}',
            progress: (m['progress'] as num).toDouble(),
            downRate: (m['downRate'] as num).toInt(),
            upRate: (m['upRate'] as num).toInt(),
            peers: (m['peers'] as num).toInt(),
            hasMetadata: m['hasMetadata'] == true,
            totalDone: (m['totalDone'] as num).toInt(),
            totalWanted: (m['totalWanted'] as num).toInt(),
            name: '${m['name'] ?? ''}',
          ),
      ];
      if (!_updates.isClosed) _updates.add(list);
    } catch (_) {
      // A missed update is harmless; the next one arrives in a second.
    } finally {
      _polling = false;
    }
  }

  @override
  Stream<List<TorrentSnapshot>> get updates => _updates.stream;

  @override
  Future<int> addMagnet(String magnet, String savePath) async {
    try {
      final id = await _channel.invokeMethod<int>('addMagnet', {'magnet': magnet, 'path': savePath});
      return id!;
    } on PlatformException catch (e) {
      throw _EngineError(e.message ?? 'The torrent could not be added.');
    }
  }

  // The calls below do not return anything useful, so they are sent and forgotten.
  void _send(String method, [Map<String, Object?>? args]) {
    _channel.invokeMethod(method, args).catchError((_) {});
  }

  @override
  void pause(int id) => _send('pause', {'id': id});

  @override
  void resume(int id) => _send('resume', {'id': id});

  @override
  void remove(int id, {required bool deleteFiles}) => _send('remove', {'id': id, 'deleteFiles': deleteFiles});

  @override
  void setDownloadLimit(int bytesPerSecond) => _send('setDownloadLimit', {'bytes': bytesPerSecond});

  @override
  void setUploadLimit(int bytesPerSecond) => _send('setUploadLimit', {'bytes': bytesPerSecond});

  // Asks Kotlin which call the engine was inside when the app last crashed (null when it did not).
  @override
  Future<String?> crashNote() async {
    try {
      return await _channel.invokeMethod<String>('crashNote');
    } catch (_) {
      return null;
    }
  }

  // Stops asking for progress. The Kotlin side keeps the downloads going while the app process is alive.
  @override
  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    await _updates.close();
  }
}

// An exception whose text is just the readable message (no "PlatformException(...)" wrapper).
class _EngineError implements Exception {
  const _EngineError(this.message);
  final String message;
  @override
  String toString() => message;
}
