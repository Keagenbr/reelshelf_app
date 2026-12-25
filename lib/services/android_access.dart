// Android only: videos live outside the app, so the app needs "All files access" before it can scan them.
// On every other platform this does nothing.

import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

class AndroidAccess {
  /// Asks for access to the phone's videos. Returns true when scanning may go ahead.
  static Future<bool> ensureVideoAccess() async {
    if (!Platform.isAndroid) return true;
    // Android 11+ needs "All files access" to read files by path; older versions use the storage permission.
    if (await Permission.manageExternalStorage.isGranted ||
        await Permission.videos.isGranted)
      return true;
    final all = await Permission.manageExternalStorage
        .request(); // opens the system settings page
    if (all.isGranted) return true;
    final videos = await Permission.videos.request(); // Android 13+
    if (videos.isGranted) return true;
    return (await Permission.storage.request())
        .isGranted; // Android 12 and older
  }
}
