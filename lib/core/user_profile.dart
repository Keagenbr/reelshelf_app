// The user's profile settings. They are saved on the device and synced to the private server.

import 'link_sources.dart';

class UserProfile {
  const UserProfile({
    this.displayName = '',
    this.region = 'US',
    this.sources = LinkSource.defaults,
    this.shareSources = false,
    this.updatedAt = 0,
  });

  final String displayName;
  final String region; // two-letter country code, used for streaming availability
  final List<LinkSource> sources;
  final bool shareSources; // true = friends on this server may copy my sources
  final int updatedAt; // newest change wins when syncing

  UserProfile copyWith({
    String? displayName,
    String? region,
    List<LinkSource>? sources,
    bool? shareSources,
    int? updatedAt,
  }) =>
      UserProfile(
        displayName: displayName ?? this.displayName,
        region: region ?? this.region,
        sources: sources ?? this.sources,
        shareSources: shareSources ?? this.shareSources,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  // The part the server stores as the profile "data" field.
  Map<String, Object?> dataJson() => {
        'displayName': displayName,
        'region': region,
        'sources': sources.map((s) => s.toJson()).toList(),
      };

  // Used by both local storage and server responses.
  factory UserProfile.fromData(Map<String, dynamic> data, {bool shareSources = false, int updatedAt = 0}) {
    final raw = data['sources'];
    return UserProfile(
      displayName: (data['displayName'] as String?) ?? '',
      region: (data['region'] as String?) ?? 'US',
      // A brand new account has no saved sources yet, so it keeps the defaults.
      sources: raw is List
          ? raw.map((e) => LinkSource.fromJson(e as Map<String, dynamic>)).toList()
          : LinkSource.defaults,
      shareSources: shareSources,
      updatedAt: updatedAt,
    );
  }
}
