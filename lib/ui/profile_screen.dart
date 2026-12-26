// Profile and link sources: account info, sites for "Find online", sharing, and importing a friend's sites.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:provider/provider.dart';

import '../core/link_sources.dart';
import '../data/api_client.dart';
import '../services/anilist_service.dart';
import '../services/browser_launcher.dart';
import '../state/app_state.dart';
import '../state/auth_state.dart';
import 'theme.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final TextEditingController _name;
  late final TextEditingController _region;

  @override
  void initState() {
    super.initState();
    final p = context.read<AppState>().profile;
    _name = TextEditingController(text: p.displayName);
    _region = TextEditingController(text: p.region);
  }

  @override
  void dispose() {
    _name.dispose();
    _region.dispose();
    super.dispose();
  }

  // ---- Link source dialogs ----

  // Add a new site (existing == null) or edit one.
  // The person gives a name, the website, and how that site writes its search address.
  Future<void> _editSource(AppState app, {LinkSource? existing}) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final site = TextEditingController();
    final custom = TextEditingController();
    // The last entry of the drop-down is "Custom".
    var styleIndex = 0;
    if (existing != null) {
      final origin = LinkSource.siteOrigin(
        existing.url.replaceAll(RegExp(r'\{[a-z_]+\}'), 'x'),
      );
      final preset = LinkSource.styleOf(existing.url);
      site.text = origin?.toString() ?? existing.url;
      if (preset != null) {
        styleIndex = searchStyles.indexOf(preset);
      } else {
        styleIndex = searchStyles.length;
        custom.text =
            origin != null && existing.url.startsWith(origin.toString())
            ? existing.url.substring(origin.toString().length)
            : existing.url;
      }
    }
    String? error;
    final saved = await showDialog<LinkSource>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final isCustom = styleIndex == searchStyles.length;
          // Live example so the person can see the address that will be opened.
          final built = LinkSource.compose(
            site.text,
            isCustom ? null : searchStyles[styleIndex],
            custom.text,
          );
          final example = built.template == null
              ? null
              : LinkSource(
                  id: 'x',
                  name: 'x',
                  url: built.template!,
                ).build('The Matrix', 1999, 'za').toString();
          return AlertDialog(
            title: Text(existing == null ? 'Add a site' : 'Edit site'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: 'Name',
                        hintText: 'Any name you like',
                      ),
                    ),
                    TextField(
                      controller: site,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      onChanged: (_) => setLocal(() => error = null),
                      decoration: const InputDecoration(
                        labelText: 'Website',
                        hintText: 'example.com',
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: styleIndex,
                      decoration: const InputDecoration(
                        labelText: 'How does the site search?',
                      ),
                      items: [
                        for (var i = 0; i < searchStyles.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(searchStyles[i].label),
                          ),
                        DropdownMenuItem(
                          value: searchStyles.length,
                          child: const Text('Custom...'),
                        ),
                      ],
                      onChanged: (v) => setLocal(() => styleIndex = v ?? 0),
                    ),
                    if (isCustom)
                      TextField(
                        controller: custom,
                        autocorrect: false,
                        onChanged: (_) => setLocal(() => error = null),
                        decoration: const InputDecoration(
                          labelText: 'Search path',
                          hintText: '/search?q={title}',
                          helperText:
                              'Use {title} where the name goes. Also: {title_plus}, {year}, {region}.',
                          helperMaxLines: 2,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      example == null
                          ? 'Pick the site and how it searches to see an example.'
                          : 'Example: $example',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Palette.muted,
                      ),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          error!,
                          style: const TextStyle(color: Colors.redAccent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final r = LinkSource.compose(
                    site.text,
                    isCustom ? null : searchStyles[styleIndex],
                    custom.text,
                  );
                  final problem = name.text.trim().isEmpty
                      ? 'Give the site a name'
                      : r.error;
                  if (problem != null || r.template == null) {
                    setLocal(
                      () => error =
                          problem ?? 'Check the website and search path',
                    );
                    return;
                  }
                  Navigator.pop(
                    ctx,
                    LinkSource(
                      id: existing?.id ?? newSourceId(),
                      name: name.text.trim(),
                      url: r.template!,
                    ),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (saved == null) return;
    final list = [...app.profile.sources];
    final i = list.indexWhere((s) => s.id == saved.id);
    if (i >= 0) {
      list[i] = saved; // edited an existing site
    } else {
      list.add(saved); // brand new site
    }
    await app.updateProfile(app.profile.copyWith(sources: list));
  }

  // Copy sites from a friend on the same server, only if they chose to share.
  Future<void> _importFromFriend(AppState app) async {
    final api = context.read<AuthState>().client;
    if (api == null) return;
    final username = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import from a friend'),
        content: TextField(
          controller: username,
          autofocus: true,
          decoration: const InputDecoration(labelText: "Friend's username"),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, username.text.trim()),
            child: const Text('Look up'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;

    List<LinkSource> theirs;
    try {
      theirs = await api.friendSources(name);
    } on ApiException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    if (!mounted) return;

    // Skip sites the user already has (same link).
    final mine = app.profile.sources.map((s) => s.url).toSet();
    final fresh = theirs.where((s) => !mine.contains(s.url)).toList();
    final picked = {for (final s in fresh) s.id};
    final chosen = await showDialog<List<LinkSource>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text("$name's sites"),
          content: fresh.isEmpty
              ? const Text('Nothing new: you already have all of their sites.')
              : SizedBox(
                  width: 360,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final s in fresh)
                        CheckboxListTile(
                          value: picked.contains(s.id),
                          title: Text(s.name),
                          subtitle: Text(
                            s.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: (v) => setLocal(
                            () => v == true
                                ? picked.add(s.id)
                                : picked.remove(s.id),
                          ),
                        ),
                    ],
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            if (fresh.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  fresh.where((s) => picked.contains(s.id)).toList(),
                ),
                child: const Text('Add selected'),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen.isEmpty) return;
    // Give the copies new ids, so they belong to this user and can be edited freely.
    final copies = [
      for (final s in chosen)
        LinkSource(id: newSourceId(), name: s.name, url: s.url),
    ];
    await app.updateProfile(
      app.profile.copyWith(sources: [...app.profile.sources, ...copies]),
    );
  }

  // Asks for the password in a small dialog and returns it (null when cancelled).
  Future<String?> _askPassword(String title, String message, String action, {bool danger = false}) {
    final pw = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            const SizedBox(height: 12),
            TextField(
              controller: pw,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Password'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: const Color(0xFFE5645B)) : null,
            onPressed: () => Navigator.pop(ctx, pw.text),
            child: Text(action),
          ),
        ],
      ),
    );
  }

  // "Download info": saves everything the server holds about this account as a .json file.
  Future<void> _downloadInfo(AuthState auth) async {
    final messenger = ScaffoldMessenger.of(context);
    final pw = await _askPassword(
      'Download my info',
      'Saves your account data (profile, wishlist, watched list, library lists, friends) as a file. Your password is never included.',
      'Download',
    );
    if (pw == null || pw.isEmpty) return;
    try {
      final text = await auth.exportAccount(pw);
      final bytes = Uint8List.fromList(utf8.encode(text));
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Save my Reelshelf info',
        fileName: 'reelshelf-my-info.json',
        bytes: bytes, // phones write the file themselves
      );
      // Computers only return the chosen path, so the file is written here.
      if (path != null && (Platform.isWindows || Platform.isLinux)) await File(path).writeAsBytes(bytes);
      if (path != null) messenger.showSnackBar(const SnackBar(content: Text('Saved your info')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  // "Delete account": asks twice (password, then a final yes), then removes the account everywhere.
  Future<void> _deleteAccount(AuthState auth) async {
    final messenger = ScaffoldMessenger.of(context);
    final pw = await _askPassword(
      'Delete my account',
      'This permanently deletes your account and everything stored for it on the server: profile, wishlist, watched list, library lists and friend links. Downloaded files on this device stay. This cannot be undone.',
      'Delete',
      danger: true,
    );
    if (pw == null || pw.isEmpty || !mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Really delete the account?'),
        content: const Text('There is no way to get it back.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep it')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE5645B)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete forever'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await auth.deleteAccount(pw); // signs this device out; the app then clears the local copy
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  // Ask for the current and new password, then change it on the server.
  Future<void> _changePassword(AuthState auth) async {
    final cur = TextEditingController();
    final next = TextEditingController();
    final again = TextEditingController();
    String? error;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Change password'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: cur,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Current password',
                  ),
                ),
                TextField(
                  controller: next,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'New password',
                    helperText: 'At least 12 characters',
                  ),
                ),
                TextField(
                  controller: again,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Repeat new password',
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Every other device will be signed out. This one stays signed in.',
                  style: TextStyle(fontSize: 12, color: Palette.muted),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error!,
                      style: const TextStyle(color: Palette.amber),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      // Check the obvious mistakes here; the server checks the rest.
                      if (next.text != again.text) {
                        setLocal(
                          () => error = 'The new passwords do not match',
                        );
                        return;
                      }
                      if (next.text.length < 12) {
                        setLocal(() => error = 'Use at least 12 characters');
                        return;
                      }
                      setLocal(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await auth.changePassword(cur.text, next.text);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Password changed. Other devices were signed out.',
                              ),
                            ),
                          );
                        }
                      } on ApiException catch (e) {
                        setLocal(() {
                          busy = false;
                          error = e.message;
                        });
                      }
                    },
              child: const Text('Change password'),
            ),
          ],
        ),
      ),
    );
    cur.dispose();
    next.dispose();
    again.dispose();
  }

  // Admin only: make a single-use invite code and show it.
  Future<void> _invite(AuthState auth) async {
    try {
      final code = await auth.client!.createInvite();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Invite code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                code,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Works once and expires in 7 days.\nServer: ${auth.serverUrl}',
                style: const TextStyle(color: Palette.muted),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              child: const Text('Copy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } on ApiException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final auth = context.watch<AuthState>();
    final p = app.profile;

    return Scaffold(
      appBar: AppBar(title: const Text('Profile and link sources')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Account
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Signed in as ${auth.username}${auth.isAdmin ? ' (admin)' : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    auth.serverUrl,
                    style: const TextStyle(fontSize: 12, color: Palette.muted),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    app.syncError != null
                        ? 'Not synced: ${app.syncError}'
                        : (app.syncing
                              ? 'Syncing...'
                              : 'Synced with the server'),
                    style: TextStyle(
                      fontSize: 12,
                      color: app.syncError != null
                          ? Palette.amber
                          : Palette.teal,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: app.syncing ? null : app.syncNow,
                        child: const Text('Sync now'),
                      ),
                      if (auth.isAdmin)
                        OutlinedButton(
                          onPressed: () => _invite(auth),
                          child: const Text('Invite a friend'),
                        ),
                      OutlinedButton(
                        onPressed: () => _changePassword(auth),
                        child: const Text('Change password'),
                      ),
                      OutlinedButton(
                        onPressed: () => _downloadInfo(auth),
                        child: const Text('Download my info'),
                      ),
                      TextButton(
                        onPressed: auth.signOut,
                        child: const Text('Sign out'),
                      ),
                      TextButton(
                        onPressed: () => _deleteAccount(auth),
                        style: TextButton.styleFrom(foregroundColor: const Color(0xFFE5645B)),
                        child: const Text('Delete account'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const _AniListCard(),
          const SizedBox(height: 12),
          const _SitesCard(),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: 'Display name',
              border: OutlineInputBorder(),
            ),
            onChanged: (v) =>
                app.updateProfile(p.copyWith(displayName: v.trim())),
          ),
          TextField(
            controller: _region,
            maxLength: 2,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Country code',
              helperText:
                  'Two letters, for example US or ZA. Used for streaming availability.',
              border: OutlineInputBorder(),
            ),
            // Only save once it is a complete two-letter code.
            onChanged: (v) {
              if (RegExp(r'^[A-Za-z]{2}$').hasMatch(v))
                app.updateProfile(p.copyWith(region: v.toUpperCase()));
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Link sources',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                onPressed: () => _editSource(app),
                icon: const Icon(Icons.add),
                label: const Text('Add site'),
              ),
            ],
          ),
          const Text(
            'Sites shown under "Find online" on your wishlist. Links open in your browser.',
            style: TextStyle(fontSize: 12, color: Palette.muted),
          ),
          const SizedBox(height: 8),
          for (final s in p.sources)
            Card(
              child: ListTile(
                title: Text(s.name),
                subtitle: Text(
                  s.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
                onTap: () => _editSource(app, existing: s),
                trailing: IconButton(
                  tooltip: 'Remove ${s.name}',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => app.updateProfile(
                    p.copyWith(
                      sources: p.sources.where((x) => x.id != s.id).toList(),
                    ),
                  ),
                ),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Let friends copy my sites'),
            subtitle: const Text(
              'Others on this server can import your list by your username.',
            ),
            value: p.shareSources,
            onChanged: (v) => app.updateProfile(p.copyWith(shareSources: v)),
          ),
          OutlinedButton.icon(
            onPressed: () => _importFromFriend(app),
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Import from a friend'),
          ),
        ],
      ),
    );
  }
}

// AniList link: enter your PUBLIC AniList user name (no login). Anime watching / plan to watch / watched on AniList
// is pulled into the app's watch status. Nothing is ever written to AniList. Runs on this device.
class _AniListCard extends StatefulWidget {
  const _AniListCard();

  @override
  State<_AniListCard> createState() => _AniListCardState();
}

class _AniListCardState extends State<_AniListCard> {
  static const _storage = FlutterSecureStorage();
  final _nameField = TextEditingController();
  bool _loaded = false;
  bool _linked = false;
  int? _userId;
  String? _name;
  String _message = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameField.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    var id = int.tryParse(await _storage.read(key: 'anilist_id') ?? '');
    var n = await _storage.read(key: 'anilist_name');
    // Connected on another device? The name travels with the profile, so look it up here too.
    final shared = context.read<AppState>().profile.anilistUser;
    if (id == null && shared.isNotEmpty) {
      try {
        final user = await aniListUser(shared);
        id = user['id'] as int?;
        n = '${user['name']}';
        await _storage.write(key: 'anilist_id', value: '$id');
        await _storage.write(key: 'anilist_name', value: n);
      } catch (_) {
        /* offline: shown as not linked until the next visit */
      }
    }
    if (!mounted) return;
    setState(() {
      _linked = id != null;
      _userId = id;
      _name = n;
      _loaded = true;
    });
  }

  // Looks the public profile up on AniList, then remembers the name on this device.
  Future<void> _link() async {
    final name = _nameField.text.trim();
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      final user = await aniListUser(name);
      await _storage.write(key: 'anilist_id', value: '${user['id']}');
      await _storage.write(key: 'anilist_name', value: '${user['name']}');
      if (mounted) {
        final app = context.read<AppState>();
        await app.updateProfile(
          app.profile.copyWith(anilistUser: '${user['name']}'),
        ); // shared with every device
      }
      _nameField.clear();
      await _load();
    } catch (e) {
      if (mounted)
        setState(() => _message = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      final r = await context.read<AppState>().syncAniList('', _userId!);
      if (!mounted) return;
      setState(
        () => _message =
            'Updated ${r.pulled} watch status${r.pulled == 1 ? '' : 'es'}${r.unmatched.isNotEmpty ? ', ${r.unmatched.length} not found on AniList' : ''}.',
      );
    } catch (e) {
      final text = '$e'.replaceFirst('Exception: ', '');
      if (mounted) setState(() => _message = 'Sync failed: $text');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    for (final k in ['anilist_id', 'anilist_name']) {
      await _storage.delete(key: k);
    }
    if (mounted) {
      final app = context.read<AppState>();
      await app.updateProfile(app.profile.copyWith(anilistUser: ''));
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'AniList',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              !_loaded
                  ? 'Checking...'
                  : _linked
                  ? 'Linked to the public list of ${_name ?? 'AniList user'}. Watching, plan to watch and watched anime are pulled into your watch status.'
                  : 'Not linked. Enter your AniList user name (your list must be public). No login needed.',
              style: const TextStyle(fontSize: 12, color: Palette.muted),
            ),
            if (_message.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _message,
                style: const TextStyle(fontSize: 12, color: Palette.teal),
              ),
            ],
            if (_loaded && !_linked) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _nameField,
                decoration: const InputDecoration(
                  labelText: 'AniList user name',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy ? null : _link,
                child: Text(_busy ? 'Checking...' : 'Connect AniList'),
              ),
            ],
            if (_linked) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : _sync,
                    child: Text(_busy ? 'Syncing...' : 'Update from AniList'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _disconnect,
                    child: const Text('Disconnect'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Linked sites: which of your Link sources the Download, Watch Movie/Series and Watch Anime buttons open.
class _SitesCard extends StatelessWidget {
  const _SitesCard();

  // One drop-down listing the Link sources by name ("" = not set).
  Widget _pick(
    AppState app,
    String label,
    String current,
    void Function(String) onPick,
  ) {
    final ids = app.profile.sources.map((s) => s.id).toSet();
    return DropdownButtonFormField<String>(
      // A source that was deleted no longer counts as chosen.
      value: ids.contains(current) ? current : '',
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: '', child: Text('Not set')),
        for (final s in app.profile.sources)
          DropdownMenuItem(value: s.id, child: Text(s.name)),
      ],
      onChanged: (v) => onPick(v ?? ''),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final p = app.profile;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Linked sites',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            const Text(
              'Pick which of your Link sources (below) the Download, Watch now and Watch anime buttons open. '
              'Add the sites under Link sources first.',
              style: TextStyle(fontSize: 12, color: Palette.muted),
            ),
            const SizedBox(height: 8),
            _pick(
              app,
              'Download',
              p.downloadSite,
              (v) => app.updateProfile(p.copyWith(downloadSite: v)),
            ),
            _pick(
              app,
              'Watch Movie/Series',
              p.watchSite,
              (v) => app.updateProfile(p.copyWith(watchSite: v)),
            ),
            _pick(
              app,
              'Watch Anime',
              p.animeSite,
              (v) => app.updateProfile(p.copyWith(animeSite: v)),
            ),
            // Which browser opens these sites (all platforms).
            const _BrowserPicker(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Let friends view my library'),
              subtitle: const Text(
                'Titles only, never file names. Hide single titles from their page.',
              ),
              value: p.shareLibrary,
              onChanged: (v) => app.updateProfile(p.copyWith(shareLibrary: v)),
            ),
          ],
        ),
      ),
    );
  }
}


/// "Open sites in": system default, a browser found on this device, or (desktop) any program the person picks.
class _BrowserPicker extends StatefulWidget {
  const _BrowserPicker();

  @override
  State<_BrowserPicker> createState() => _BrowserPickerState();
}

class _BrowserPickerState extends State<_BrowserPicker> {
  List<BrowserChoice> _found = const []; // browsers detected on this device
  static const _pickValue = '__pick__'; // menu entry that opens the file chooser

  @override
  void initState() {
    super.initState();
    // Detection can take a moment on Android, so it runs after the first build.
    BrowserLauncher.detect().then((list) {
      if (mounted) setState(() => _found = list);
    });
  }

  // Short label for a saved choice that is not in the detected list (a program the person picked).
  String _labelFor(String v) {
    final name = v.split(RegExp(r'[\\/]')).last;
    return name.isEmpty ? v : name;
  }

  Future<void> _choose(AppState app, String? v) async {
    if (v == _pickValue) {
      // Desktop only: let the person pick any browser program.
      final r = await FilePicker.platform.pickFiles(dialogTitle: 'Choose a browser program', type: FileType.any);
      final path = r?.files.single.path;
      if (path != null) app.updateSettings((x) => x.browser = path);
      return;
    }
    app.updateSettings((x) => x.browser = v ?? 'system');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final current = app.settings.browser;
    final desktop = Platform.isWindows || Platform.isLinux;
    final known = current == 'system' || _found.any((b) => b.path == current);
    return DropdownButtonFormField<String>(
      key: ValueKey('$current:${_found.length}'), // rebuild so the shown value follows the setting
      value: current,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Open sites in'),
      items: [
        const DropdownMenuItem(value: 'system', child: Text('System default browser')),
        for (final b in _found) DropdownMenuItem(value: b.path, child: Text(b.name)),
        // A program picked by hand that is not one of the detected browsers.
        if (!known && !current.startsWith('pkg:')) DropdownMenuItem(value: current, child: Text(_labelFor(current))),
        if (!known && current.startsWith('pkg:')) DropdownMenuItem(value: current, child: Text(current.substring(4))),
        if (desktop) const DropdownMenuItem(value: _pickValue, child: Text('Choose a program...')),
      ],
      onChanged: (v) => _choose(app, v),
    );
  }
}
