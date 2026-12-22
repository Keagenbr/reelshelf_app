// Opens a video in an external player. VLC is tried first.
// If VLC is not available we return an error message and the UI asks the user
// which player to use (see ui/play_helper.dart).

import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:open_filex/open_filex.dart';

class PlayerLauncher {
  // Places VLC is normally installed on desktop.
  static const _windowsVlc = [
    r'C:\Program Files\VideoLAN\VLC\vlc.exe',
    r'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe',
  ];
  static const _linuxVlc = ['/usr/bin/vlc', '/usr/local/bin/vlc', '/snap/bin/vlc'];

  /// Is VLC installed? Only desktop can tell for sure; on phones we just try it.
  static Future<bool> vlcDetected() async {
    if (Platform.isWindows) return _windowsVlc.any((f) => File(f).existsSync());
    if (Platform.isLinux) {
      if (_linuxVlc.any((f) => File(f).existsSync())) return true;
      final r = await Process.run('which', ['vlc']);
      return r.exitCode == 0;
    }
    return true;
  }

  /// Plays [path] with the player named by [choice]:
  ///   'vlc'      VLC
  ///   'system'   the operating system's default player or chooser
  ///   'custom:X' the program at path X (desktop)
  /// Returns null on success, or a message the UI can show.
  static Future<String?> play(String path, String choice) async {
    try {
      if (choice.startsWith('custom:')) {
        // A program the user picked by hand (desktop only).
        await Process.start(choice.substring(7), [path], mode: ProcessStartMode.detached);
        return null;
      }
      if (choice == 'system') return _system(path);
      return await _vlc(path);
    } catch (e) {
      return 'Could not start the player: $e';
    }
  }

  static Future<String?> _vlc(String path) async {
    if (Platform.isWindows || Platform.isLinux) {
      final candidates = Platform.isWindows ? _windowsVlc : _linuxVlc;
      for (final exe in [...candidates, 'vlc']) {
        // For absolute paths skip entries that do not exist.
        if (exe != 'vlc' && !File(exe).existsSync()) continue;
        try {
          await Process.start(exe, [path], mode: ProcessStartMode.detached);
          return null;
        } on ProcessException {
          continue; // try the next candidate
        }
      }
      return 'VLC was not found on this computer.';
    }
    if (Platform.isAndroid) {
      try {
        // Ask Android to open the file in VLC specifically.
        await AndroidIntent(
          action: 'action_view',
          package: 'org.videolan.vlc',
          data: Uri.file(path).toString(),
          type: 'video/*',
        ).launch();
        return null;
      } catch (_) {
        // VLC missing, or Android blocked the file:// link. Use the system chooser instead.
        return _system(path);
      }
    }
    // iOS cannot hand local files to VLC, so use the system "Open in" sheet.
    return _system(path);
  }

  static Future<String?> _system(String path) async {
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', path], mode: ProcessStartMode.detached);
      return null;
    }
    if (Platform.isLinux) {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
      return null;
    }
    // Android and iOS: open_filex shows the system chooser.
    final result = await OpenFilex.open(path);
    return result.type == ResultType.done ? null : result.message;
  }
}
