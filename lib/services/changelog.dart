// Reads the bundled changelog (assets/CHANGELOG.md) and remembers which version the person last saw.
//
// File format: a "## <version> - <date>" heading per release, newest first.
// Under it, "### Windows" and "### Phone" headings group the "- " bullet lines for each app.
// The Windows app (and Linux) shows the Windows list; the Android app shows the Phone list.
// A release with no items for this app is left out of this app's "What's new" popup.
// Bullets with no "###" heading under a version apply to every app.
// Lines starting with "#" before the first "##" heading are comments.

import 'package:flutter/services.dart' show rootBundle;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/changelog_sections.dart';
import 'update_service.dart';

class ChangelogEntry {
  ChangelogEntry(this.version, this.date, this.sections);

  final String version;
  final String date; // may be empty

  // The bullets under each "### " heading, keyed by the heading in lower case ("windows", "phone").
  // Bullets with no heading use the key "".
  final Map<String, List<String>> sections;

  /// The bullets for this app: its own list, or every bullet when the version has no headings at all.
  List<String> get items {
    final hasHeadings = sections.keys.any((k) => k.isNotEmpty);
    if (!hasHeadings) return [for (final list in sections.values) ...list];
    return sections[notesPlatform] ?? const [];
  }
}

class Changelog {
  static const _seenKey = 'lastSeenVersion';

  /// Parses the changelog text into entries (newest first, as in the file).
  static List<ChangelogEntry> parse(String text) {
    final entries = <ChangelogEntry>[];
    String? version;
    var date = '';
    var sections = <String, List<String>>{};
    var section = ''; // the "### " heading the bullets below belong to
    void flush() {
      if (version != null) entries.add(ChangelogEntry(version!, date, sections));
    }

    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('## ')) {
        flush();
        // "## 4.0.1 - 2026-12-29" -> version 4.0.1, date 2026-12-29
        final parts = line.substring(3).split(' - ');
        version = parts.first.trim();
        date = parts.length > 1 ? parts[1].trim() : '';
        sections = <String, List<String>>{};
        section = '';
      } else if (line.startsWith('### ') && version != null) {
        // "### Windows" or "### Phone"
        section = line.substring(4).trim().toLowerCase();
        sections.putIfAbsent(section, () => <String>[]);
      } else if (line.startsWith('- ') && version != null) {
        sections.putIfAbsent(section, () => <String>[]).add(line.substring(2).trim());
      }
    }
    flush();
    return entries;
  }

  /// Every version that has notes for this app, newest first. Empty when the file cannot be read.
  static Future<List<ChangelogEntry>> loadAll() async {
    try {
      final all = parse(await rootBundle.loadString('assets/CHANGELOG.md'));
      return all.where((e) => e.items.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  /// The entries the person has not seen yet: newer than the last version they saw, up to this one (at most 3).
  /// Returns nothing when they have already seen this version.
  static Future<List<ChangelogEntry>> unseen() async {
    final current = (await PackageInfo.fromPlatform()).version;
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getString(_seenKey);
    if (seen == current) return const [];
    final all = await loadAll();
    final fresh = <ChangelogEntry>[
      for (final e in all)
        if (UpdateService.compareVersions(e.version, current) <= 0 &&
            (seen == null
                // First time this feature runs: only this version's notes, not the whole history.
                ? e.version == current
                : UpdateService.compareVersions(e.version, seen) > 0))
          e,
    ];
    return fresh.take(3).toList();
  }

  /// Remembers that this version's notes were shown.
  static Future<void> markSeen() async {
    final current = (await PackageInfo.fromPlatform()).version;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seenKey, current);
  }
}
