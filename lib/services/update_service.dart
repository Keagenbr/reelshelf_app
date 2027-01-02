import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../core/changelog_sections.dart';

/// Checks published GitHub Releases. Nothing is downloaded or installed until the person taps Update.
class UpdateInfo {
  const UpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseUrl,
    this.downloadUrl,
    this.sha256,
    this.notes = '',
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseUrl;
  final String? downloadUrl;
  final String notes; // the release description from GitHub, shown in the update popup
  final String? sha256; // from GitHub ("sha256:..."), used to check the download

  bool get available =>
      UpdateService.compareVersions(latestVersion, currentVersion) > 0;
}

class UpdateService {
  // The newest releases, newest first. We list several (not just /latest) so a release that has no
  // files attached, such as one made by hand on the GitHub website, does not hide an older one that has.
  static const _releaseApi =
      'https://api.github.com/repos/Keagenbr/reelshelf_app/releases?per_page=10';

  static Future<UpdateInfo> check({http.Client? client}) async {
    final package = await PackageInfo.fromPlatform();
    final ownClient = client ?? http.Client();

    try {
      final response = await ownClient
          .get(
            Uri.parse(_releaseApi),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Reelshelf-App-Update-Checker',
              'X-GitHub-Api-Version': '2022-11-28',
            },
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode == 404) {
        throw const FormatException(
          'No published stable release is available yet.',
        );
      }
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw const HttpException(
          'GitHub rate limit reached. Try checking again later.',
        );
      }
      if (response.statusCode != 200) {
        throw HttpException('GitHub returned HTTP ${response.statusCode}.');
      }

      final all = (jsonDecode(response.body) as List)
          .whereType<Map<String, dynamic>>()
          .where((r) => r['draft'] != true && r['prerelease'] != true)
          .toList();
      if (all.isEmpty) {
        throw const FormatException(
          'No published stable release is available yet.',
        );
      }
      // Only releases that have a file for this platform AND notes for it count. A Windows-only release
      // is skipped by the Android app (and the other way round), so each app gets only the updates it needs.
      final wantNames = _assetNamesForPlatform();
      bool hasFile(Map<String, dynamic> r) =>
          (r['assets'] as List? ?? const []).whereType<Map>().any((a) => wantNames.contains(a['name']));
      bool hasNotesHere(Map<String, dynamic> r) =>
          ChangelogSections.appliesTo((r['body'] as String?) ?? '', notesPlatform);
      final relevant = all.where((r) => hasFile(r) && hasNotesHere(r)).toList();
      if (relevant.isEmpty && all.any(hasFile)) {
        // Releases have files, but none has notes for this app: there is nothing to update to.
        return UpdateInfo(
          currentVersion: package.version,
          latestVersion: package.version,
          releaseUrl: (all.first['html_url'] as String?) ?? '',
        );
      }
      // With no file at all for this platform, fall back to the newest release (as before).
      final Map<String, dynamic> release = relevant.isNotEmpty ? relevant.first : all.first;
      final tag = (release['tag_name'] as String?)?.trim();
      final releaseUrl = release['html_url'] as String?;
      if (tag == null || tag.isEmpty || releaseUrl == null) {
        throw const FormatException('GitHub returned an invalid release.');
      }

      final assets = (release['assets'] as List? ?? const [])
          .whereType<Map>()
          .toList();
      String? downloadUrl;
      String? sha256;
      // Names are listed best first (Windows: the installer .exe, then the old .zip).
      for (final name in wantNames) {
        for (final asset in assets) {
          if (asset['name'] == name && asset['browser_download_url'] is String) {
            downloadUrl = asset['browser_download_url'] as String;
            final d = asset['digest'];
            if (d is String && d.startsWith('sha256:')) sha256 = d.substring(7);
            break;
          }
        }
        if (downloadUrl != null) break;
      }

      return UpdateInfo(
        currentVersion: package.version,
        latestVersion: _cleanVersion(tag),
        releaseUrl: releaseUrl,
        downloadUrl: downloadUrl,
        sha256: sha256,
        notes: ChangelogSections.notesFor((release['body'] as String?) ?? '', notesPlatform),
      );
    } finally {
      if (client == null) ownClient.close();
    }
  }

  /// Release files that can update this platform, best first.
  static List<String> _assetNamesForPlatform() {
    if (Platform.isAndroid) return const ['Reelshelf-android.apk'];
    // Windows prefers the installer; the zip is the fallback for releases built before it existed.
    if (Platform.isWindows) return const ['Reelshelf-setup.exe', 'Reelshelf-windows.zip'];
    if (Platform.isLinux) return const ['Reelshelf-linux.tar.gz'];
    return const [];
  }

  static String _cleanVersion(String value) =>
      value.trim().replaceFirst(RegExp(r'^[vV]'), '');

  /// Numeric semantic-version comparison; ignores build metadata and prerelease text.
  /// Returns a negative number, zero, or a positive number.
  static int compareVersions(String left, String right) {
    List<int> parts(String value) {
      final core = _cleanVersion(value).split('+').first.split('-').first;
      final numbers = RegExp(
        r'\d+',
      ).allMatches(core).map((match) => int.parse(match.group(0)!)).toList();
      return numbers.isEmpty ? [0] : numbers;
    }

    final a = parts(left);
    final b = parts(right);
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }
}
