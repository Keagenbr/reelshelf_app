// The Android notification that keeps downloads alive in the background.
//
// Android stops apps that run in the background. While downloads are active (or waiting for Wi-Fi
// or the schedule) a "foreground service" keeps the app running and shows a notification with the
// progress and a Pause all / Resume all button.

import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// Runs in the service's own isolate. It only forwards notification button presses to the app.
@pragma('vm:entry-point')
void downloadServiceCallback() {
  FlutterForegroundTask.setTaskHandler(_ButtonRelay());
}

class _ButtonRelay extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  // A press on "Pause all" / "Resume all": tell the app, which owns the downloads.
  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(id);
  }
}

class DownloadService {
  /// Called with the button id ('toggle') when the user taps a notification button.
  void Function(String id)? onButton;

  bool _ready = false;
  String _lastText = '';
  bool _lastPaused = false;
  bool _on = false;

  void _onData(Object data) {
    if (data is String) onButton?.call(data);
  }

  /// Opens the channel between the app and the notification service. Call once in main(), before runApp.
  static void openPort() {
    if (Platform.isAndroid) FlutterForegroundTask.initCommunicationPort();
  }

  /// One-time setup. Safe to call more than once; does nothing off Android.
  Future<void> init() async {
    if (!Platform.isAndroid || _ready) return;
    FlutterForegroundTask.addTaskDataCallback(_onData);
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'reelshelf_downloads',
        channelName: 'Downloads',
        channelDescription: 'Shows download progress',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true, // keeps the CPU awake while downloading
        allowWifiLock: true, // keeps Wi-Fi from sleeping while downloading
      ),
    );
    _ready = true;
  }

  /// Asks for permission to show the notification (Android 13+).
  Future<void> askPermission() async {
    if (!Platform.isAndroid) return;
    try {
      final p = await FlutterForegroundTask.checkNotificationPermission();
      if (p != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
    } catch (_) {
      // Without the permission the downloads still run, only the notification is hidden.
    }
  }

  /// Shows (or updates) the notification. [paused] switches the button to "Resume all".
  Future<void> show({required String text, required bool paused}) async {
    if (!Platform.isAndroid || !_ready) return;
    if (_on && text == _lastText && paused == _lastPaused) return; // nothing changed
    _lastText = text;
    _lastPaused = paused;
    final buttons = [NotificationButton(id: 'toggle', text: paused ? 'Resume all' : 'Pause all')];
    try {
      if (_on || await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'Reelshelf downloads',
          notificationText: text,
          notificationButtons: buttons,
        );
      } else {
        await FlutterForegroundTask.startService(
          serviceId: 7101,
          serviceTypes: [ForegroundServiceTypes.dataSync],
          notificationTitle: 'Reelshelf downloads',
          notificationText: text,
          notificationButtons: buttons,
          callback: downloadServiceCallback,
        );
      }
      _on = true;
    } catch (_) {
      // A refused service must not break the downloader itself.
    }
  }

  /// Removes the notification and lets Android stop the app in the background again.
  Future<void> stop() async {
    if (!Platform.isAndroid || !_on) return;
    _on = false;
    _lastText = '';
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }

  void dispose() {
    if (_ready) FlutterForegroundTask.removeTaskDataCallback(_onData);
  }
}
