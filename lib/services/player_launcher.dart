// Opens a video in an external player. VLC is tried first.
// If VLC is not available we return an error message and the UI asks the user
// which player to use (see ui/play_helper.dart).

import 'dart:io';

import 'package:open_filex/open_filex.dart';

class PlayerLauncher {
  // Places VLC is normally installed on desktop.
  static const _windowsVlc = [
    r'C:\Program Files\VideoLAN\VLC\vlc.exe',
    r'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe',
  ];
  static const _linuxVlc = [
    '/usr/bin/vlc',
    '/usr/local/bin/vlc',
    '/snap/bin/vlc',
  ];

  /// Is VLC installed? Checks the usual install folders (Windows) or the PATH (Linux).
  static Future<bool> vlcDetected() async {
    if (Platform.isWindows) return _windowsVlc.any((f) => File(f).existsSync());
    if (Platform.isLinux) {
      if (_linuxVlc.any((f) => File(f).existsSync())) return true;
      final r = await Process.run('which', ['vlc']);
      return r.exitCode == 0;
    }
    return false;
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
        await Process.start(choice.substring(7), [
          path,
        ], mode: ProcessStartMode.detached);
        return null;
      }
      if (choice == 'system') return await _system(path);
      return await _vlc(path);
    } catch (e) {
      return 'Could not start the player: $e';
    }
  }

  /// Plays several files as one playlist (desktop VLC or a chosen program take them all at once).
  /// Players that take one file at a time (system default, Android) get the first file.
  static Future<String?> playMany(List<String> paths, String choice) async {
    if (paths.isEmpty) return null;
    if (paths.length == 1 || choice == 'system' || !(Platform.isWindows || Platform.isLinux)) {
      return play(paths.first, choice);
    }
    try {
      if (choice.startsWith('custom:')) {
        await Process.start(choice.substring(7), paths, mode: ProcessStartMode.detached);
        return null;
      }
      final candidates = Platform.isWindows ? _windowsVlc : _linuxVlc;
      for (final exe in [...candidates, 'vlc']) {
        if (exe != 'vlc' && !File(exe).existsSync()) continue;
        try {
          await Process.start(exe, paths, mode: ProcessStartMode.detached);
          return null;
        } catch (_) {/* try the next place */}
      }
      return 'VLC was not found.';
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
    // On phones the system chooser lists VLC and other players.
    if (Platform.isAndroid || Platform.isIOS) return _system(path);
    return 'VLC is not supported on this platform.';
  }

  static Future<String?> _system(String path) async {
    if (Platform.isAndroid || Platform.isIOS) {
      // Hands the file to the phone's own video player (or lets the person pick one).
      final r = await OpenFilex.open(path, type: 'video/*');
      return r.type == ResultType.done
          ? null
          : 'No video player could open this file (${r.message}).';
    }
    if (Platform.isWindows) {
      // explorer opens the file with its default program. Unlike "cmd /c start" it is safe
      // for file names that contain characters such as & or ^.
      await Process.start('explorer', [path], mode: ProcessStartMode.detached);
      return null;
    }
    if (Platform.isLinux) {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
      return null;
    }
    return 'Opening files is not supported on this platform.';
  }
}
