// Profile and link sources: account info, sites for "Find online", sharing, and importing a friend's sites.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/link_sources.dart';
import '../data/api_client.dart';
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
  Future<void> _editSource(AppState app, {LinkSource? existing}) async {
    final name = TextEditingController(text: existing?.name ?? '');
    final url = TextEditingController(text: existing?.url ?? '');
    String? error;
    final saved = await showDialog<LinkSource>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? 'Add a site' : 'Edit site'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
              TextField(
                controller: url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Search link',
                  hintText: 'https://example.com/search?q={title}',
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Put {title} where the name goes. Also available: {title_plus}, {year}, {region}.',
                style: TextStyle(fontSize: 12, color: Palette.muted),
              ),
              if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final problem = LinkSource.validate(name.text, url.text.trim());
                if (problem != null) {
                  setLocal(() => error = problem);
                  return;
                }
                Navigator.pop(ctx, LinkSource(id: existing?.id ?? newSourceId(), name: name.text.trim(), url: url.text.trim()));
              },
              child: const Text('Save'),
            ),
          ],
        ),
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
        content: TextField(controller: username, autofocus: true, decoration: const InputDecoration(labelText: "Friend's username")),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, username.text.trim()), child: const Text('Look up')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;

    List<LinkSource> theirs;
    try {
      theirs = await api.friendSources(name);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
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
                          subtitle: Text(s.url, maxLines: 1, overflow: TextOverflow.ellipsis),
                          onChanged: (v) => setLocal(() => v == true ? picked.add(s.id) : picked.remove(s.id)),
                        ),
                    ],
                  ),
                ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            if (fresh.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, fresh.where((s) => picked.contains(s.id)).toList()),
                child: const Text('Add selected'),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen.isEmpty) return;
    // Give the copies new ids, so they belong to this user and can be edited freely.
    final copies = [for (final s in chosen) LinkSource(id: newSourceId(), name: s.name, url: s.url)];
    await app.updateProfile(app.profile.copyWith(sources: [...app.profile.sources, ...copies]));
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
              SelectableText(code, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
              const SizedBox(height: 8),
              Text('Works once and expires in 7 days.\nServer: ${auth.serverUrl}', style: const TextStyle(color: Palette.muted)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              child: const Text('Copy'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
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
                  Text('Signed in as ${auth.username}${auth.isAdmin ? ' (admin)' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(auth.serverUrl, style: const TextStyle(fontSize: 12, color: Palette.muted)),
                  const SizedBox(height: 4),
                  Text(
                    app.syncError != null
                        ? 'Not synced: ${app.syncError}'
                        : (app.syncing ? 'Syncing...' : 'Synced with the server'),
                    style: TextStyle(fontSize: 12, color: app.syncError != null ? Palette.amber : Palette.teal),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(onPressed: app.syncing ? null : app.syncNow, child: const Text('Sync now')),
                      if (auth.isAdmin) OutlinedButton(onPressed: () => _invite(auth), child: const Text('Invite a friend')),
                      TextButton(onPressed: auth.signOut, child: const Text('Sign out')),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            maxLength: 40,
            decoration: const InputDecoration(labelText: 'Display name', border: OutlineInputBorder()),
            onChanged: (v) => app.updateProfile(p.copyWith(displayName: v.trim())),
          ),
          TextField(
            controller: _region,
            maxLength: 2,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Country code',
              helperText: 'Two letters, for example US or ZA. Used for streaming availability.',
              border: OutlineInputBorder(),
            ),
            // Only save once it is a complete two-letter code.
            onChanged: (v) {
              if (RegExp(r'^[A-Za-z]{2}$').hasMatch(v)) app.updateProfile(p.copyWith(region: v.toUpperCase()));
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(child: Text('Link sources', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
              TextButton.icon(onPressed: () => _editSource(app), icon: const Icon(Icons.add), label: const Text('Add site')),
            ],
          ),
          const Text('Sites shown under "Find online" on your wishlist. Links open in your browser.',
              style: TextStyle(fontSize: 12, color: Palette.muted)),
          const SizedBox(height: 8),
          for (final s in p.sources)
            Card(
              child: ListTile(
                title: Text(s.name),
                subtitle: Text(s.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                onTap: () => _editSource(app, existing: s),
                trailing: IconButton(
                  tooltip: 'Remove ${s.name}',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => app.updateProfile(p.copyWith(sources: p.sources.where((x) => x.id != s.id).toList())),
                ),
              ),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Let friends copy my sites'),
            subtitle: const Text('Others on this server can import your list by your username.'),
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
