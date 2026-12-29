// Reads the bundled changelog (assets/CHANGELOG.md) and remembers which version the person last saw.
//
// File format: a "## <version> - <date>" heading per release, newest first, then "- " bullet lines.
// Lines starting with "#" before the first "##" heading are comments.

import 'package:flutter/services.dart' show rootBundle;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_service.dart';

class ChangelogEntry {
  const ChangelogEntry(this.version, this.date, this.items);

  final String version;
  final String date; // may be empty
  final List<String> items;
}

class Changelog {
  static const _seenKey = 'lastSeenVersion';

  /// Parses the changelog text into entries (newest first, as in the file).
  static List<ChangelogEntry> parse(String text) {
    final entries = <ChangelogEntry>[];
    String? version;
    var date = '';
    var items = <String>[];
    void flush() {
      if (version != null) entries.add(ChangelogEntry(version!, date, items));
    }

    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('## ')) {
        flush();
        // "## 4.0.1 - 2026-12-29" -> version 4.0.1, date 2026-12-29
        final parts = line.substring(3).split(' - ');
        version = parts.first.trim();
        date = parts.length > 1 ? parts[1].trim() : '';
        items = <String>[];
      } else if (line.startsWith('- ') && version != null) {
        items.add(line.substring(2).trim());
      }
    }
    flush();
    return entries;
  }

  /// Every entry in the bundled file. Empty when the file cannot be read.
  static Future<List<ChangelogEntry>> loadAll() async {
    try {
      return parse(await rootBundle.loadString('assets/CHANGELOG.md'));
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
