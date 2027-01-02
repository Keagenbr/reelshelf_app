// Talks to the private Reelshelf server (the Cloudflare Worker in /server).

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/link_sources.dart';
import '../core/models.dart';
import '../core/user_profile.dart';

/// A readable error from the server or the network.
class ApiException implements Exception {
  ApiException(this.message, {this.status});

  final String message;
  final int? status; // HTTP status, null for network problems

  @override
  String toString() => message;
}

/// What the server sends back after a sync.
class SyncResult {
  SyncResult(this.profile, this.wishlist, this.watched, this.serverTime);

  final UserProfile? profile; // null when the server did not pull (an upload call)
  final List<WishlistEntry> wishlist; // only what changed since the last sync
  final List<WatchedFlag> watched; // only what changed since the last sync
  final int? serverTime; // the server's clock when it answered
}

class ApiClient {
  ApiClient(this.baseUrl, {this.token, this.onUnauthorized});

  final String baseUrl; // for example https://reelshelf-api.you.workers.dev
  final String? token;
  // Called when the server says the saved login is no longer valid.
  final void Function()? onUnauthorized;

  /// Makes a typed address safe to use. Passwords must never travel over plain http,
  /// except to a server running on this same machine during development.
  static String normalizeUrl(String input) {
    var url = input.trim();
    if (url.isEmpty) throw ApiException('Enter the server address');
    if (!url.contains('://')) url = 'https://$url';
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty)
      throw ApiException('That server address is not valid');
    final local = const {
      'localhost',
      '127.0.0.1',
      '10.0.2.2',
    }.contains(uri.host);
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && local)) {
      throw ApiException('The server address must start with https://');
    }
    return url.replaceAll(RegExp(r'/+$'), '');
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Object? body,
    bool auth = true,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final headers = {
      'Content-Type': 'application/json',
      if (auth && token != null) 'Authorization': 'Bearer $token',
    };
    http.Response res;
    try {
      final request = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) request.body = jsonEncode(body);
      res = await http.Response.fromStream(
        await request.send().timeout(const Duration(seconds: 20)),
      );
    } catch (_) {
      throw ApiException(
        'Cannot reach the server. Check the address and your connection.',
      );
    }
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      // Not JSON: leave data empty, the status code still tells the story.
    }
    if (res.statusCode == 401 && auth) onUnauthorized?.call();
    if (res.statusCode >= 400) {
      throw ApiException(
        (data['error'] as String?) ?? 'Server error (${res.statusCode})',
        status: res.statusCode,
      );
    }
    return data;
  }

  // ---- Accounts ----

  Future<Map<String, dynamic>> signup(
    String username,
    String password,
    String inviteCode,
    String device,
  ) => _send(
    'POST',
    '/auth/signup',
    auth: false,
    body: {
      'username': username,
      'password': password,
      'inviteCode': inviteCode,
      'device': device,
    },
  );

  Future<Map<String, dynamic>> login(
    String username,
    String password,
    String device,
  ) => _send(
    'POST',
    '/auth/login',
    auth: false,
    body: {'username': username, 'password': password, 'device': device},
  );

  /// Change the password. Needs the current one. The server ends every other session and
  /// returns a fresh token for this device, which the caller must store.
  Future<String> changePassword(
    String current,
    String next,
    String device,
  ) async {
    final data = await _send(
      'POST',
      '/auth/password',
      body: {'currentPassword': current, 'newPassword': next, 'device': device},
    );
    return data['token'] as String;
  }

  /// "Download info": everything the server holds about this account (needs the password).
  Future<Map<String, dynamic>> exportAccount(String password) =>
      _send('POST', '/account/export', body: {'password': password});

  /// "Delete account": removes the account and all its data on the server (needs the password).
  Future<void> deleteAccount(String password) =>
      _send('POST', '/account/delete', body: {'password': password});

  /// Sends one crash report to the server (the person turned this on, or tapped Send).
  Future<void> sendReport(Map<String, dynamic> report) => _send('POST', '/reports', body: report);

  /// Upload this computer's library list (replaces the previous upload from the same device).
  Future<void> putLibrary({
    required String deviceId,
    required String deviceName,
    required List<Map<String, Object?>> items,
  }) => _send(
    'PUT',
    '/library',
    body: {'deviceId': deviceId, 'deviceName': deviceName, 'items': items},
  );

  /// The libraries other devices uploaded, as raw rows. With [since] only the lists that changed after
  /// that server time come back. The answer also has 'serverTime', the server's clock.
  Future<Map<String, dynamic>> deviceLibraries({int since = 0}) =>
      _send('GET', '/library?since=$since');

  /// Report what this phone is downloading (replaces its previous report).
  Future<void> putDownloads({
    required String deviceId,
    required String deviceName,
    required List<Map<String, Object?>> items,
  }) => _send(
    'PUT',
    '/downloads',
    body: {'deviceId': deviceId, 'deviceName': deviceName, 'items': items},
  );

  /// What your devices last reported, with the server's clock for working out how old it is.
  Future<Map<String, dynamic>> deviceDownloads() => _send('GET', '/downloads');

  Future<void> logout() async {
    try {
      await _send('POST', '/auth/logout');
    } on ApiException {
      // Signing out locally must work even when the server cannot be reached.
    }
  }

  /// Admin only. Returns a single-use invite code.
  Future<String> createInvite({bool makeAdmin = false}) async {
    final data = await _send(
      'POST',
      '/admin/invites',
      body: {'days': 7, 'makeAdmin': makeAdmin},
    );
    return data['code'] as String;
  }

  // ---- Sync ----

  /// [since] is the server's time from the last sync: only newer changes come back.
  /// [pull] false sends this call's changes without asking for any back.
  Future<SyncResult> sync({
    UserProfile? profile,
    List<WishlistEntry> wishlist = const [],
    List<WatchedFlag> watched = const [],
    int since = 0,
    bool pull = true,
  }) async {
    final data = await _send(
      'POST',
      '/sync',
      body: {
        'since': since,
        'pull': pull,
        if (profile != null)
          'profile': {
            'data': profile.dataJson(),
            'shareSources': profile.shareSources,
            'updatedAt': profile.updatedAt,
          },
        'wishlist': wishlist.map((w) => w.toApi()).toList(),
        'watched': watched
            .map(
              (w) => {
                'key': w.key,
                'watched': w.watched,
                'status': w.status,
                'updatedAt': w.updatedAt,
              },
            )
            .toList(),
      },
    );
    final p = data['profile'] as Map<String, dynamic>?;
    return SyncResult(
      p == null
          ? null
          : UserProfile.fromData(
              p['data'] as Map<String, dynamic>,
              shareSources: p['shareSources'] == true,
              updatedAt: p['updatedAt'] as int,
            ),
      (data['wishlist'] as List)
          .map((e) => WishlistEntry.fromApi(e as Map<String, dynamic>))
          .toList(),
      (data['watched'] as List)
          .map(
            (e) => WatchedFlag(
              e['key'] as String,
              e['watched'] == true,
              e['updatedAt'] as int,
              status: e['status'] is int ? e['status'] as int : null,
            ),
          )
          .toList(),
      data['serverTime'] as int?,
    );
  }

  // ---- Friends ----

  /// The link sources a friend chose to share. Throws a 404 ApiException when they are not sharing.
  Future<List<LinkSource>> friendSources(String username) async {
    final data = await _send(
      'GET',
      '/users/${Uri.encodeComponent(username.trim())}/sources',
    );
    return (data['sources'] as List)
        .map((e) => LinkSource.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Generates a new friend code; a new code invalidates the previous one.
  Future<String> myFriendCode() async {
    final data = await _send('POST', '/friends/code');
    return data['code'] as String;
  }

  /// Lists mutually connected accounts.
  Future<List<FriendSummary>> friends() async {
    final data = await _send('GET', '/friends');
    return [for (final e in data['friends'] as List) FriendSummary.fromJson(Map<String, dynamic>.from(e as Map))];
  }

  /// Connects to the owner of a friend code.
  Future<String> connectFriend(String code) async {
    final data = await _send('POST', '/friends/connect', body: {'code': code});
    return data['username'] as String;
  }

  /// Removes a mutual friend connection.
  Future<void> disconnectFriend(String username) async {
    await _send('DELETE', '/friends/' + Uri.encodeComponent(username));
  }

  /// A friend's library (titles only). Throws a 404 ApiException when they are not sharing.
  Future<List<FriendTitle>> friendLibrary(String username) async {
    final data = await _send(
      'GET',
      '/users/${Uri.encodeComponent(username.trim())}/library',
    );
    return [
      for (final e in data['items'] as List)
        FriendTitle(
          title: (e as Map)['title'] as String,
          year: e['year'] as int?,
          isTv: e['isTv'] == true,
          count: (e['count'] as int?) ?? 1,
          posterPath: e['poster'] as String?,
        ),
    ];
  }
}

/// One title in a friend's library.
class FriendSummary {
  const FriendSummary({required this.username, required this.displayName, required this.sharingLibrary});
  final String username;
  final String displayName;
  final bool sharingLibrary;

  factory FriendSummary.fromJson(Map<String, dynamic> json) => FriendSummary(
    username: json['username'] as String,
    displayName: (json['displayName'] as String?) ?? '',
    sharingLibrary: json['sharingLibrary'] == true,
  );
}

class FriendTitle {
  const FriendTitle({
    required this.title,
    this.year,
    required this.isTv,
    required this.count,
    this.posterPath,
  });
  final String title;
  final int? year;
  final bool isTv;
  final int count; // episodes, for a series
  final String? posterPath; // TMDB poster path, never a local path
}

/// One episode of a series that lives on another device (view only: no file is available here).
class RemoteEpisode {
  const RemoteEpisode({required this.season, required this.episode, required this.key});

  final int season;
  final int episode;
  final String key; // watched-status key, shared with the other device
}

/// A title that lives on another of your devices (view only here).
class RemoteTitle {
  const RemoteTitle({
    required this.title,
    this.year,
    required this.isTv,
    required this.anime,
    required this.count,
    required this.device,
    this.poster,
    this.collId,
    this.collName,
    this.added = 0,
    this.keys = const [],
    this.tmdbId,
    this.episodes = const [],
    this.extras = const [],
  });

  /// The same title with its extras (featurette file names) attached.
  RemoteTitle withExtras(List<String> names) => RemoteTitle(
        title: title,
        year: year,
        isTv: isTv,
        anime: anime,
        count: count,
        device: device,
        poster: poster,
        collId: collId,
        collName: collName,
        added: added,
        keys: keys,
        tmdbId: tmdbId,
        episodes: episodes,
        extras: names,
      );

  /// Episodes of a series, for the season dropdowns. Never includes extras.
  final List<RemoteEpisode> episodes;

  /// Names of the extras (featurettes, deleted scenes ...) that belong to this title. They are not episodes.
  final List<String> extras;

  /// The watched-status keys of this title's files (one per film, one per episode). They are the
  /// same keys the other device saves statuses under, so the synced Watching/Watched state lines up.
  final List<String> keys;
  final int? tmdbId; // TMDB id the other device matched, for the info popup
  final String? poster; // TMDB poster path, shown from image.tmdb.org
  final int? collId; // movie series this film belongs to
  final String? collName;
  final int added; // order the other device listed it (for sorting)
  final String title;
  final int? year;
  final bool isTv;
  final bool anime;
  final int count; // episodes, for a series
  final String device;
}
