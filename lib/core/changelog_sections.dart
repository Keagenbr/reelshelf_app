// Changelog sections for each app. A version's notes (assets/CHANGELOG.md, also the GitHub release text)
// can have a "### Windows" list and a "### Phone" list. The Windows app and Linux use the Windows list;
// the Android app uses the Phone list. Notes with no "###" heading apply to every app.

import 'dart:io';

/// The heading that belongs to this app: "phone" on Android, "windows" everywhere else (Windows and Linux).
String get notesPlatform => Platform.isAndroid ? 'phone' : 'windows';

class ChangelogSections {
  /// True when [text] has at least one "### " heading.
  static bool hasHeadings(String text) => text.split('\n').any((l) => l.trim().startsWith('### '));

  /// The lines under the heading for [platform], without the headings themselves.
  /// Text with no headings is returned unchanged (trimmed).
  static String notesFor(String text, String platform) {
    if (!hasHeadings(text)) return text.trim();
    final out = <String>[];
    var keep = false; // whether the lines under the current heading belong to [platform]
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('### ')) {
        keep = line.substring(4).trim().toLowerCase() == platform;
        continue;
      }
      if (keep && line.isNotEmpty) out.add(line);
    }
    return out.join('\n');
  }

  /// True when the notes have at least one bullet for [platform]. Text with no headings applies to everyone.
  static bool appliesTo(String text, String platform) {
    if (!hasHeadings(text)) return true;
    return notesFor(text, platform).split('\n').any((l) => l.startsWith('- '));
  }
}
