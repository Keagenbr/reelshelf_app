// The crash log: keeps a list of problems the app ran into, so they can be read, copied or sent to your server.
//
// Three sources feed it:
//   1. Errors thrown inside the app's own (Dart) code, caught by the hooks installed in [CrashLog.init].
//   2. Android's own record of why the app last stopped (a native crash, a Java crash or a freeze). This catches
//      crashes that kill the app instantly, which no code inside the app can catch.
//   3. The torrent engine's "died inside this call" note (see DownloadManager).
//
// Reports are saved on the phone or computer. They only leave the device when the person taps Send,
// or turns on "Send crash reports automatically" and is signed in to their own server.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api_client.dart';

/// One saved problem.
class CrashReport {
  CrashReport({
    required this.id,
    required this.kind,
    required this.message,
    required this.stack,
    required this.occurredAt,
    required this.appVersion,
    required this.platform,
    required this.device,
    this.sent = false,
  });

  final int id; // milliseconds since epoch when it was saved, unique enough for a list
  final String kind; // "Dart error", "Native crash", ...
  final String message;
  final String stack;
  final int occurredAt; // milliseconds since epoch
  final String appVersion;
  final String platform;
  final String device;
  bool sent; // true once the server has it

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'message': message,
        'stack': stack,
        'occurredAt': occurredAt,
        'appVersion': appVersion,
        'platform': platform,
        'device': device,
        'sent': sent,
      };

  static CrashReport fromJson(Map<String, dynamic> j) => CrashReport(
        id: (j['id'] as num).toInt(),
        kind: '${j['kind'] ?? ''}',
        message: '${j['message'] ?? ''}',
        stack: '${j['stack'] ?? ''}',
        occurredAt: (j['occurredAt'] as num?)?.toInt() ?? 0,
        appVersion: '${j['appVersion'] ?? ''}',
        platform: '${j['platform'] ?? ''}',
        device: '${j['device'] ?? ''}',
        sent: j['sent'] == true,
      );

  /// Plain text for copying or sharing.
  String toText() {
    final when = DateTime.fromMillisecondsSinceEpoch(occurredAt).toLocal();
    return 'Reelshelf crash report\n'
        'Kind: $kind\n'
        'When: $when\n'
        'App version: $appVersion\n'
        'Platform: $platform\n'
        'Device: $device\n\n'
        '$message\n\n$stack';
  }
}

class CrashLog extends ChangeNotifier {
  CrashLog._();

  /// The one shared log.
  static final CrashLog instance = CrashLog._();

  static const _listKey = 'crashReports';
  static const _autoKey = 'autoSendCrashes';
  static const _lastExitKey = 'crashLastExit';
  static const _maxReports = 30;
  // Android side of the diagnostics (android/.../DiagBridge.kt).
  static const MethodChannel _diag = MethodChannel('reelshelf/diag');

  SharedPreferences? _prefs;
  List<CrashReport> _reports = [];
  String _appVersion = '';
  String _device = '';

  /// Newest first.
  List<CrashReport> get reports => List.unmodifiable(_reports);

  /// True when unsent reports should go to the server on their own (off until the person turns it on).
  bool get autoSend => _prefs?.getBool(_autoKey) ?? false;
  set autoSend(bool v) {
    _prefs?.setBool(_autoKey, v);
    notifyListeners();
  }

  int get unsentCount => _reports.where((r) => !r.sent).length;

  /// Loads saved reports, installs the error hooks, and (on Android) records why the app last stopped.
  /// Safe to call once at start-up; it never throws.
  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      try {
        _reports = [
          for (final e in jsonDecode(_prefs!.getString(_listKey) ?? '[]') as List)
            CrashReport.fromJson(Map<String, dynamic>.from(e as Map)),
        ];
      } catch (_) {
        _reports = []; // unreadable: start a fresh list
      }
      try {
        _appVersion = (await PackageInfo.fromPlatform()).version;
      } catch (_) {}
      _device = Platform.operatingSystemVersion;
      if (Platform.isAndroid) {
        try {
          _device = '${await _diag.invokeMethod<String>('device')}';
        } catch (_) {}
      }

      // Errors in the app's own Flutter code (a widget failing to build, for example).
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        record('Flutter error', details.exceptionAsString(), '${details.stack ?? ''}');
        previous?.call(details); // keep the normal console output
      };
      // Errors that nothing else caught (a failed future, for example).
      PlatformDispatcher.instance.onError = (error, stack) {
        record('Dart error', '$error', '$stack');
        return false; // not handled here, so the usual behaviour continues
      };

      if (Platform.isAndroid) await _collectAndroidExits();
    } catch (_) {
      // The crash log itself must never be the thing that crashes the app.
    }
  }

  // Asks Android why the app's recent processes ended, and saves the crashes it has not seen yet.
  Future<void> _collectAndroidExits() async {
    try {
      final raw = await _diag.invokeListMethod<Map>('exitReasons') ?? const <Map>[];
      final seen = _prefs?.getInt(_lastExitKey) ?? 0;
      var newest = seen;
      // Oldest first, so the list ends up with the newest on top.
      final fresh = raw.where((m) => ((m['timestamp'] as num?)?.toInt() ?? 0) > seen).toList()
        ..sort((a, b) => ((a['timestamp'] as num).toInt()).compareTo((b['timestamp'] as num).toInt()));
      for (final m in fresh) {
        final ts = (m['timestamp'] as num).toInt();
        if (ts > newest) newest = ts;
        final desc = '${m['description'] ?? ''}'.trim();
        record(
          '${m['kind']}',
          desc.isEmpty ? 'Android ended the app (${m['kind']}).' : desc,
          '${m['trace'] ?? ''}',
          ts, // when Android says the app stopped, not now
        );
      }
      if (newest > seen) await _prefs?.setInt(_lastExitKey, newest);
    } catch (_) {
      // Older Android versions have no exit history: nothing to collect.
    }
  }

  /// Saves one problem. Never throws.
  void record(String kind, String message, [String stack = '', int? occurredAt]) {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      _reports.insert(
        0,
        CrashReport(
          id: now,
          kind: kind,
          message: message.length > 4000 ? message.substring(0, 4000) : message,
          stack: stack.length > 16000 ? stack.substring(0, 16000) : stack,
          occurredAt: occurredAt ?? now,
          appVersion: _appVersion,
          platform: Platform.operatingSystem,
          device: _device,
        ),
      );
      if (_reports.length > _maxReports) _reports = _reports.take(_maxReports).toList();
      _save();
      notifyListeners();
    } catch (_) {}
  }

  void _save() {
    _prefs?.setString(_listKey, jsonEncode([for (final r in _reports) r.toJson()]));
  }

  void remove(CrashReport r) {
    _reports.remove(r);
    _save();
    notifyListeners();
  }

  void clear() {
    _reports = [];
    _save();
    notifyListeners();
  }

  /// Sends one report to the signed-in server. Returns an error message, or null on success.
  Future<String?> send(ApiClient api, CrashReport r) async {
    try {
      await api.sendReport(r.toJson());
      r.sent = true;
      _save();
      notifyListeners();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  /// Sends every report that has not been sent yet. Stops at the first failure (offline, signed out).
  Future<void> sendPending(ApiClient api) async {
    for (final r in List<CrashReport>.of(_reports.where((r) => !r.sent))) {
      if (await send(api, r) != null) return;
    }
  }
}
