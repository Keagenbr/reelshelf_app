// Friends screen and shared-library viewer. Friend codes create mutual connections;
// shared-library access still depends on the owner's explicit sharing preference.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../data/api_client.dart';
import '../state/auth_state.dart';
import 'theme.dart';

/// Opens the Friends screen from the Library toolbar.
Future<void> openFriendLibrary(BuildContext context) async {
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const FriendsScreen()),
  );
}

class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key});

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  late final ApiClient? _client = context.read<AuthState>().client;
  late Future<List<FriendSummary>> _friends = _loadFriends();
  String? _friendCode;
  bool _loadingCode = false;

  Future<List<FriendSummary>> _loadFriends() => _client == null
      ? Future.error(ApiException('Sign in first'))
      : _client!.friends();

  // Generates a new code; old codes are invalidated by the server.
  Future<void> _showMyCode() async {
    if (_loadingCode) return;
    setState(() => _loadingCode = true);
    try {
      final code = await _client!.myFriendCode();
      if (mounted) setState(() => _friendCode = code);
    } on ApiException catch (e) {
      if (mounted) _message(e.message);
    } finally {
      if (mounted) setState(() => _loadingCode = false);
    }
  }

  // Lets a user connect by entering a code another user shared with them.
  Future<void> _connect() async {
    final input = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connect friend'),
        content: TextField(
          controller: input,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Friend code',
            hintText: 'ABCD-EFGH-JKLM',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input.text.trim()),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    input.dispose();
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final username = await _client!.connectFriend(code);
      if (!mounted) return;
      setState(() => _friends = _loadFriends());
      _message('Connected to @$username');
    } on ApiException catch (e) {
      if (mounted) _message(e.message);
    }
  }

  // Removes a connection only after the user confirms the action.
  Future<void> _remove(FriendSummary friend) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove @${friend.username}?'),
        content: const Text(
          'You will no longer be able to view each other’s shared libraries.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _client!.disconnectFriend(friend.username);
      if (mounted) setState(() => _friends = _loadFriends());
    } on ApiException catch (e) {
      if (mounted) _message(e.message);
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Friends')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your friend code',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 6),
                    const Text(
                      'Generate a code and share it with someone. Generating a new code invalidates the previous one.',
                    ),
                    const SizedBox(height: 12),
                    if (_friendCode == null)
                      FilledButton.icon(
                        onPressed: _loadingCode ? null : _showMyCode,
                        icon: _loadingCode
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.qr_code_2_rounded),
                        label: const Text('Generate friend code'),
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: SelectableText(
                              _friendCode!,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.5,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy code',
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: _friendCode!),
                              );
                              _message('Friend code copied');
                            },
                            icon: const Icon(Icons.copy_rounded),
                          ),
                          IconButton(
                            tooltip: 'Generate a new code',
                            onPressed: _showMyCode,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _connect,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Connect friend'),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: Text('Your friends',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                IconButton(
                  tooltip: 'Refresh friends',
                  onPressed: () => setState(() => _friends = _loadFriends()),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            FutureBuilder<List<FriendSummary>>(
              future: _friends,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(28),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  final message = error is ApiException
                      ? error.message
                      : 'Could not load friends';
                  return Text(message,
                      style: const TextStyle(color: Palette.amber));
                }
                final friends = snapshot.data ?? const <FriendSummary>[];
                if (friends.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'No friends connected yet. Share your code or connect using theirs.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Palette.muted),
                      ),
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final friend in friends)
                      Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            child: Text(
                              (friend.displayName.isNotEmpty
                                      ? friend.displayName
                                      : friend.username)
                                  .substring(0, 1)
                                  .toUpperCase(),
                            ),
                          ),
                          title: Text(friend.displayName.isEmpty
                              ? '@${friend.username}'
                              : friend.displayName),
                          subtitle: Text(
                            '@${friend.username} · ${friend.sharingLibrary ? 'Library shared' : 'Library not shared'}',
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'remove') _remove(friend);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'remove',
                                child: Text('Remove friend'),
                              ),
                            ],
                          ),
                          onTap: friend.sharingLibrary
                              ? () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => FriendLibraryScreen(
                                        username: friend.username,
                                      ),
                                    ),
                                  )
                              : null,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      );
}

class FriendLibraryScreen extends StatefulWidget {
  const FriendLibraryScreen({super.key, required this.username});
  final String username;

  @override
  State<FriendLibraryScreen> createState() => _FriendLibraryScreenState();
}

class _FriendLibraryScreenState extends State<FriendLibraryScreen> {
  late Future<List<FriendTitle>> _items;
  String _query = '';

  @override
  void initState() {
    super.initState();
    final client = context.read<AuthState>().client;
    _items = client == null
        ? Future.error(ApiException('Sign in first'))
        : client.friendLibrary(widget.username);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text("@${widget.username}'s library")),
        body: FutureBuilder<List<FriendTitle>>(
          future: _items,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              final error = snapshot.error;
              final message = error is ApiException
                  ? error.message
                  : 'Could not load the library';
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(message,
                      style: const TextStyle(color: Palette.amber)),
                ),
              );
            }
            final all = snapshot.data ?? const <FriendTitle>[];
            final shown = [
              for (final title in all)
                if (_query.isEmpty ||
                    title.title.toLowerCase().contains(_query))
                  title,
            ];
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => setState(
                      () => _query = value.trim().toLowerCase(),
                    ),
                  ),
                ),
                Expanded(
                  child: shown.isEmpty
                      ? const Center(
                          child: Text(
                            'Nothing shared yet.',
                            style: TextStyle(color: Palette.muted),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 16,
                            childAspectRatio: 0.58,
                          ),
                          itemCount: shown.length,
                          itemBuilder: (_, index) {
                            final title = shown[index];
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: SizedBox.expand(
                                      child: title.posterPath == null ||
                                              title.posterPath!.isEmpty
                                          ? _posterFallback(title)
                                          : Image.network(
                                              'https://image.tmdb.org/t/p/w342${title.posterPath}',
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, __, ___) =>
                                                  _posterFallback(title),
                                              loadingBuilder: (context, child,
                                                      progress) =>
                                                  progress == null
                                                      ? child
                                                      : _posterFallback(title,
                                                          loading: true),
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  title.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  title.isTv
                                      ? '${title.count} episode${title.count == 1 ? '' : 's'}'
                                      : '${title.year ?? ''}',
                                  style: const TextStyle(
                                      color: Palette.muted, fontSize: 12),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      );

  // A stable fallback is used when a shared title has no poster or the image fails.
  Widget _posterFallback(FriendTitle title, {bool loading = false}) =>
      Container(
        color: const Color(0xFF24262C),
        alignment: Alignment.center,
        child: loading
            ? const CircularProgressIndicator(strokeWidth: 2)
            : Icon(
                title.isTv ? Icons.tv_rounded : Icons.movie_rounded,
                size: 42,
                color: Palette.muted,
              ),
      );
}
