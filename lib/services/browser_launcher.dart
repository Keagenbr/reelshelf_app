// Opens a web link in the browser the person chose in Settings ("system" = the operating system's default).
// On desktop a specific browser program can be picked. On Android the system decides.

import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

/// A browser found on this computer.
class BrowserChoice {
  const BrowserChoice(this.name, this.path);
  final String name;
  final String path;
}

class BrowserLauncher {
  // Where the common browsers are normally installed.
  static const _windows = {
    'Google Chrome': [r'C:\Program Files\Google\Chrome\Application\chrome.exe', r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe'],
    'Microsoft Edge': [r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', r'C:\Program Files\Microsoft\Edge\Application\msedge.exe'],
    'Firefox': [r'C:\Program Files\Mozilla Firefox\firefox.exe', r'C:\Program Files (x86)\Mozilla Firefox\firefox.exe'],
    'Brave': [r'C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe'],
    'Opera': [r'C:\Program Files\Opera\opera.exe'],
  };
  static const _linux = {
    'Google Chrome': ['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable'],
    'Chromium': ['/usr/bin/chromium', '/usr/bin/chromium-browser', '/snap/bin/chromium'],
    'Firefox': ['/usr/bin/firefox', '/snap/bin/firefox'],
    'Brave': ['/usr/bin/brave-browser'],
  };

  /// Browsers that exist on this computer (empty on Android).
  static List<BrowserChoice> detect() {
    final table = Platform.isWindows ? _windows : (Platform.isLinux ? _linux : const <String, List<String>>{});
    final found = <BrowserChoice>[];
    for (final e in table.entries) {
      for (final path in e.value) {
        if (File(path).existsSync()) {
          found.add(BrowserChoice(e.key, path));
          break;
        }
      }
    }
    return found;
  }

  /// Opens [uri]. [choice] is 'system' or the path of a browser program. Returns false when nothing could open it.
  static Future<bool> open(Uri uri, String choice) async {
    // Only web links are ever opened.
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    if (choice != 'system' && (Platform.isWindows || Platform.isLinux) && File(choice).existsSync()) {
      try {
        await Process.start(choice, [uri.toString()], mode: ProcessStartMode.detached);
        return true;
      } catch (_) {/* fall back to the system browser below */}
    }
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
