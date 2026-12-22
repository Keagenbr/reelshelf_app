// Link sources: websites the user chooses in their profile, opened with a title filled in.
// The app never fetches these sites or reads their pages. It only builds a link and hands it
// to the browser, exactly like a custom search shortcut.

import 'dart:math';

/// A random id for a new source, so devices can tell sources apart.
String newSourceId() {
  final r = Random.secure();
  return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class LinkSource {
  const LinkSource({required this.id, required this.name, required this.url});

  final String id;
  final String name;
  final String url; // template, for example https://example.com/search?q={title}

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'url': url};

  factory LinkSource.fromJson(Map<String, dynamic> j) =>
      LinkSource(id: j['id'] as String, name: j['name'] as String, url: j['url'] as String);

  /// Fills the template in. Placeholders:
  ///   {title}       title, URL-encoded (spaces become %20)
  ///   {title_plus}  title with + for spaces
  ///   {year}        release year, or empty
  ///   {region}      two-letter country code in lower case
  Uri build(String title, int? year, String region) {
    final encoded = Uri.encodeComponent(title);
    final filled = url
        .replaceAll('{title_plus}', encoded.replaceAll('%20', '+'))
        .replaceAll('{title}', encoded)
        .replaceAll('{year}', year?.toString() ?? '')
        .replaceAll('{region}', region.toLowerCase());
    return Uri.parse(filled);
  }

  /// Returns an error message for a bad template, or null when it is fine.
  static String? validate(String name, String url) {
    if (name.trim().isEmpty) return 'Give the site a name';
    if (!url.contains('{title}') && !url.contains('{title_plus}')) {
      return 'The link must contain {title} where the movie name goes';
    }
    final probe = Uri.tryParse(url
        .replaceAll('{title_plus}', 'x')
        .replaceAll('{title}', 'x')
        .replaceAll('{year}', '2000')
        .replaceAll('{region}', 'us'));
    // Only normal web links: never javascript:, file:, or similar.
    if (probe == null || !(probe.scheme == 'https' || probe.scheme == 'http') || probe.host.isEmpty) {
      return 'The link must start with https://';
    }
    return null;
  }

  // Starting list for a new account: legal places only. Users add their own.
  static const defaults = [
    LinkSource(id: 'default-justwatch', name: 'JustWatch', url: 'https://www.justwatch.com/{region}/search?q={title}'),
    LinkSource(id: 'default-archive', name: 'Internet Archive', url: 'https://archive.org/search?query={title}'),
  ];
}
