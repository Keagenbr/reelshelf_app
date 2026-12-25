// A friend's library: titles only (never file names or paths). It only works when the friend turned
// on "Let friends view my library", and titles they hid are not sent by the server at all.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api_client.dart';
import '../state/auth_state.dart';
import 'theme.dart';

/// Asks for a friend's user name, then opens their library.
Future<void> openFriendLibrary(BuildContext context) async {
  final name = TextEditingController();
  final entered = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('View friend library'),
      content: TextField(
        controller: name,
        autofocus: true,
        decoration: const InputDecoration(labelText: "Friend's user name"),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, name.text.trim()),
          child: const Text('View'),
        ),
      ],
    ),
  );
  name.dispose();
  if (entered == null || entered.isEmpty || !context.mounted) return;
  if (!RegExp(r'^[A-Za-z0-9_.-]{3,32}$').hasMatch(entered)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('That is not a valid user name')),
    );
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => FriendLibraryScreen(username: entered)),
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
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text("${widget.username}'s library")),
      body: FutureBuilder<List<FriendTitle>>(
        future: _items,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          if (snap.hasError) {
            final e = snap.error;
            final msg = e is ApiException
                ? e.message
                : 'Could not load the library';
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(msg, style: const TextStyle(color: Palette.amber)),
              ),
            );
          }
          final all = snap.data ?? const <FriendTitle>[];
          final shown = [
            for (final t in all)
              if (_query.isEmpty || t.title.toLowerCase().contains(_query)) t,
          ];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) =>
                      setState(() => _query = v.trim().toLowerCase()),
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
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (_, n) {
                          final t = shown[n];
                          return ListTile(
                            leading: Icon(
                              t.isTv ? Icons.tv_rounded : Icons.movie_rounded,
                            ),
                            title: Text(t.title),
                            subtitle: Text(
                              t.isTv
                                  ? '${t.count} episode${t.count == 1 ? '' : 's'}'
                                  : '${t.year ?? ''}',
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
