// The user's profile settings. They are saved on this device only.

import 'link_sources.dart';

class UserProfile {
  const UserProfile({
    this.displayName = '',
    this.region = 'US',
    this.sources = LinkSource.defaults,
    this.shareSources = false,
    this.updatedAt = 0,
    this.downloadSite = '',
    this.watchSite = '',
    this.animeSite = '',
    this.shareLibrary = false,
    this.hidden = const [],
    this.anilistUser = '',
  });

  final String displayName;
  final String
  region; // two-letter country code, used for streaming availability
  final List<LinkSource> sources;
  final bool shareSources; // unused now (kept so older saved profiles still load)
  final int updatedAt; // when the profile was last changed
  // Linked sites (link templates with {title}) behind the Download / Watch now buttons.
  final String downloadSite;
  final String watchSite; // movies and series
  final String animeSite;
  final bool
  shareLibrary; // unused now (kept so older saved profiles still load)
  final List<String> hidden; // unused now
  final String anilistUser; // public AniList name

  UserProfile copyWith({
    String? displayName,
    String? region,
    List<LinkSource>? sources,
    bool? shareSources,
    int? updatedAt,
    String? downloadSite,
    String? watchSite,
    String? animeSite,
    bool? shareLibrary,
    List<String>? hidden,
    String? anilistUser,
  }) => UserProfile(
    displayName: displayName ?? this.displayName,
    region: region ?? this.region,
    sources: sources ?? this.sources,
    shareSources: shareSources ?? this.shareSources,
    updatedAt: updatedAt ?? this.updatedAt,
    downloadSite: downloadSite ?? this.downloadSite,
    watchSite: watchSite ?? this.watchSite,
    animeSite: animeSite ?? this.animeSite,
    shareLibrary: shareLibrary ?? this.shareLibrary,
    hidden: hidden ?? this.hidden,
    anilistUser: anilistUser ?? this.anilistUser,
  );

  // The profile as saved on this device.
  Map<String, Object?> dataJson() => {
    'displayName': displayName,
    'region': region,
    'sources': sources.map((s) => s.toJson()).toList(),
    'sites': {'download': downloadSite, 'watch': watchSite, 'anime': animeSite},
    'shareLibrary': shareLibrary,
    'hidden': hidden,
    'anilistUser': anilistUser,
  };

  // Reads the saved profile.
  factory UserProfile.fromData(
    Map<String, dynamic> data, {
    bool shareSources = false,
    int updatedAt = 0,
  }) {
    final raw = data['sources'];
    final sites = data['sites'] is Map ? data['sites'] as Map : const {};
    return UserProfile(
      displayName: (data['displayName'] as String?) ?? '',
      region: (data['region'] as String?) ?? 'US',
      // A brand new account has no saved sources yet, so it keeps the defaults.
      sources: raw is List
          ? raw
                .map((e) => LinkSource.fromJson(e as Map<String, dynamic>))
                .toList()
          : LinkSource.defaults,
      shareSources: shareSources,
      updatedAt: updatedAt,
      downloadSite: (sites['download'] as String?) ?? '',
      watchSite: (sites['watch'] as String?) ?? '',
      animeSite: (sites['anime'] as String?) ?? '',
      shareLibrary: data['shareLibrary'] == true,
      hidden: [
        for (final k in (data['hidden'] as List? ?? const [])) k.toString(),
      ],
      anilistUser: (data['anilistUser'] as String?) ?? '',
    );
  }
}
