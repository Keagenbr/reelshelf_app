// Opens a video in an external player: the system's default video player, or a program the person
// picked by hand on desktop. No particular player is needed (VLC is not required).
// If a player cannot start, we return an error message and the UI asks which player to use
// (see ui/play_helper.dart).

import 'dart:io';

import 'package:open_filex/open_filex.dart';

class PlayerLauncher {
  /// Plays [path] with the player named by [choice]:
  ///   'system'   the operating system's default video player (or its chooser on phones)
  ///   'custom:X' the program at path X (desktop)
  /// Returns null on success, or a message the UI can show.
  static Future<String?> play(String path, String choice) async {
    try {
      if (choice.startsWith('custom:')) {
        // A program the user picked by hand (desktop only).
        await Process.start(choice.substring(7), [path], mode: ProcessStartMode.detached);
        return null;
      }
      return await _system(path);
    } catch (e) {
      return 'Could not start the player: $e';
    }
  }

  /// Plays several files. Players that take one file at a time (the system default, Android) get the
  /// first file only; a program picked by hand gets the whole list as a playlist.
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
      return await _system(paths.first);
    } catch (e) {
      return 'Could not start the player: $e';
    }
  }

  /// Hands the file to the operating system, which opens it with its default program.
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
