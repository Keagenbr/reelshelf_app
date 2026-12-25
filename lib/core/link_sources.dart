// Link sources: websites the user chooses in their profile, opened with a title filled in.
// The app never fetches these sites or reads their pages. It only builds a link and hands it
// to the browser, exactly like a custom search shortcut.

import 'dart:math';

/// A random id for a new source, so devices can tell sources apart.
String newSourceId() {
  final r = Random.secure();
  return List.generate(
    8,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class LinkSource {
  const LinkSource({required this.id, required this.name, required this.url});

  final String id;
  final String name;
  final String
  url; // template, for example https://example.com/search?q={title}

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'url': url};

  factory LinkSource.fromJson(Map<String, dynamic> j) => LinkSource(
    id: j['id'] as String,
    name: j['name'] as String,
    url: j['url'] as String,
  );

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
    final probe = Uri.tryParse(
      url
          .replaceAll('{title_plus}', 'x')
          .replaceAll('{title}', 'x')
          .replaceAll('{year}', '2000')
          .replaceAll('{region}', 'us'),
    );
    // Only normal web links: never javascript:, file:, or similar.
    if (probe == null ||
        !(probe.scheme == 'https' || probe.scheme == 'http') ||
        probe.host.isEmpty) {
      return 'The link must start with https://';
    }
    return null;
  }

  // ---- Building a source from "a website + a search style" (the Add site dialog) ----

  /// The site's address without any path: "anikototv.bz/home" becomes https://anikototv.bz.
  /// Returns null when the text is not a usable http(s) address with a real host name.
  static Uri? siteOrigin(String input) {
    var text = input.trim();
    if (text.isEmpty || text.contains('{')) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http'))
      return null;
    if (uri.host.isEmpty || !uri.host.contains('.')) return null;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
  }

  /// Turns the dialog's answers into a link template.
  ///   [site]    the website: a domain or any page address on it
  ///   [style]   one of [searchStyles], or null for a custom pattern
  ///   [custom]  used when [style] is null: a path such as /search?q={title}, or a full link with {title}
  /// Returns (template, null) or (null, "what is wrong").
  static ({String? template, String? error}) compose(
    String site,
    SearchStyle? style,
    String custom,
  ) {
    final typed = site.trim();
    // Power users may paste a complete template into the website box; accept it as it is.
    if (typed.contains('{title}') || typed.contains('{title_plus}')) {
      final problem = validate('x', typed);
      return (template: problem == null ? typed : null, error: problem);
    }
    final origin = siteOrigin(typed);
    if (origin == null)
      return (
        template: null,
        error: 'Enter the website, for example example.com',
      );
    var pattern = style?.pattern ?? custom.trim();
    if (pattern.isEmpty)
      return (
        template: null,
        error: 'Enter the search path, for example /search?q={title}',
      );
    final String template;
    if (pattern.startsWith('http://') || pattern.startsWith('https://')) {
      template = pattern; // a full link was typed in the custom box
    } else {
      if (!pattern.startsWith('/') && !pattern.startsWith('?'))
        pattern = '/$pattern';
      template = '$origin$pattern';
    }
    final problem = validate('x', template);
    return (template: problem == null ? template : null, error: problem);
  }

  /// For editing: which preset produced [template], or null when it is custom.
  static SearchStyle? styleOf(String template) {
    final origin = siteOrigin(template.replaceAll(RegExp(r'\{[a-z_]+\}'), 'x'));
    if (origin == null) return null;
    for (final s in searchStyles) {
      if (template == '$origin${s.pattern}') return s;
    }
    return null;
  }

  // Starting list for a new account: legal places only. Users add their own.
  static const defaults = [
    LinkSource(
      id: 'default-justwatch',
      name: 'JustWatch',
      url: 'https://www.justwatch.com/{region}/search?q={title}',
    ),
    LinkSource(
      id: 'default-archive',
      name: 'Internet Archive',
      url: 'https://archive.org/search?query={title}',
    ),
  ];
}

/// A common way sites build their search address. [pattern] is added to the site's domain.
class SearchStyle {
  const SearchStyle(this.label, this.pattern);
  final String label;
  final String pattern;
}

/// The presets offered in the Add site dialog. Most sites use one of these; otherwise choose Custom.
const searchStyles = [
  SearchStyle('/search?q=', '/search?q={title}'),
  SearchStyle('/search?keyword=', '/search?keyword={title}'),
  SearchStyle('/search?query=', '/search?query={title}'),
  SearchStyle('/?s=  (WordPress sites)', '/?s={title_plus}'),
  SearchStyle('/search/Title', '/search/{title}'),
  SearchStyle('/?q=', '/?q={title}'),
];
