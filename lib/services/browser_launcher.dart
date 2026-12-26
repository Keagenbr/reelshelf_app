// Opens a web link in the browser the person chose in Settings ("system" = the operating system's default).
// Windows/Linux: a browser program found on the computer, or any program the person picks.
// Android: an installed browser app, chosen by its package name (saved as "pkg:<package>").

import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:url_launcher/url_launcher.dart';

/// A browser the person can choose. [path] is a program path (desktop) or "pkg:<package>" (Android).
class BrowserChoice {
  const BrowserChoice(this.name, this.path);
  final String name;
  final String path;
}

class BrowserLauncher {
  // Where the common browsers are normally installed on Windows. "%LOCAL%" is the per-user programs folder.
  static const _windows = {
    'Google Chrome': [
      r'C:\Program Files\Google\Chrome\Application\chrome.exe',
      r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
      r'%LOCAL%\Google\Chrome\Application\chrome.exe',
    ],
    'Microsoft Edge': [
      r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
      r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
    ],
    'Firefox': [
      r'C:\Program Files\Mozilla Firefox\firefox.exe',
      r'C:\Program Files (x86)\Mozilla Firefox\firefox.exe',
      r'%LOCAL%\Mozilla Firefox\firefox.exe',
    ],
    'Brave': [
      r'C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe',
      r'C:\Program Files (x86)\BraveSoftware\Brave-Browser\Application\brave.exe',
      r'%LOCAL%\BraveSoftware\Brave-Browser\Application\brave.exe',
    ],
    'Opera': [
      r'C:\Program Files\Opera\opera.exe',
      r'%LOCAL%\Programs\Opera\opera.exe',
      r'%LOCAL%\Programs\Opera GX\opera.exe',
    ],
    'Vivaldi': [r'%LOCAL%\Vivaldi\Application\vivaldi.exe', r'C:\Program Files\Vivaldi\Application\vivaldi.exe'],
  };
  static const _linux = {
    'Google Chrome': ['/usr/bin/google-chrome', '/usr/bin/google-chrome-stable'],
    'Chromium': ['/usr/bin/chromium', '/usr/bin/chromium-browser', '/snap/bin/chromium'],
    'Firefox': ['/usr/bin/firefox', '/snap/bin/firefox'],
    'Brave': ['/usr/bin/brave-browser'],
  };
  // Android browser apps: name -> package.
  static const _android = {
    'Chrome': 'com.android.chrome',
    'Firefox': 'org.mozilla.firefox',
    'Brave': 'com.brave.browser',
    'Edge': 'com.microsoft.emmx',
    'Opera': 'com.opera.browser',
    'Samsung Internet': 'com.sec.android.app.sbrowser',
    'DuckDuckGo': 'com.duckduckgo.mobile.android',
  };

  /// Browsers that exist on this device. Safe to call on every platform.
  static Future<List<BrowserChoice>> detect() async {
    final found = <BrowserChoice>[];
    if (Platform.isAndroid) {
      for (final e in _android.entries) {
        try {
          // Only listed when an app with that package can really open a web link.
          final ok = await AndroidIntent(action: 'action_view', data: 'https://example.com', package: e.value).canResolveActivity();
          if (ok == true) found.add(BrowserChoice(e.key, 'pkg:${e.value}'));
        } catch (_) {/* not installed or not visible */}
      }
      return found;
    }
    final table = Platform.isWindows ? _windows : (Platform.isLinux ? _linux : const <String, List<String>>{});
    final local = Platform.environment['LOCALAPPDATA'] ?? '';
    for (final e in table.entries) {
      for (final raw in e.value) {
        if (raw.contains('%LOCAL%') && local.isEmpty) continue;
        final path = raw.replaceAll('%LOCAL%', local);
        if (File(path).existsSync()) {
          found.add(BrowserChoice(e.key, path));
          break;
        }
      }
    }
    return found;
  }

  /// Opens [uri]. [choice] is 'system', a program path (desktop) or 'pkg:<package>' (Android).
  /// Falls back to the system browser when the chosen one cannot be used. Returns false when nothing could open it.
  static Future<bool> open(Uri uri, String choice) async {
    // Only web links are ever opened.
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    if (choice.startsWith('pkg:') && Platform.isAndroid) {
      try {
        // Ask the chosen browser app to open the link.
        await AndroidIntent(action: 'action_view', data: uri.toString(), package: choice.substring(4)).launch();
        return true;
      } catch (_) {/* browser removed: use the default below */}
    } else if (choice != 'system' && (Platform.isWindows || Platform.isLinux) && File(choice).existsSync()) {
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
