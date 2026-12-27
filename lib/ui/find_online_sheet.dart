// "Find online" sheet for a wishlist title:
//   1. legal streaming, rental and purchase options in the user's country (TMDB / JustWatch data)
//   2. the sites the user saved in their profile, each opened with the title filled in

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/link_sources.dart';
import '../core/models.dart';
import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import 'linked_sites.dart';
import 'theme.dart';

Future<void> showFindOnline(BuildContext context, WishlistEntry entry) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _FindOnlineSheet(entry: entry),
  );
}

class _FindOnlineSheet extends StatefulWidget {
  const _FindOnlineSheet({required this.entry});
  final WishlistEntry entry;

  @override
  State<_FindOnlineSheet> createState() => _FindOnlineSheetState();
}

class _FindOnlineSheetState extends State<_FindOnlineSheet> {
  Future<WatchInfo?>? _availability;
  String? _note; // why availability is not being looked up

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    final s = app.settings;
    // Decide once whether we may ask TMDB, and say why not when we may not.
    if (s.offlineMode) {
      _note = 'Offline mode is on, so streaming availability is not checked.';
    } else if (!app.tmdbReady) {
      _note =
          'Sign in (or add a TMDB key in Settings) to see where this can be streamed legally.';
    } else {
      _availability = app.tmdb.availability(
        s.tmdbKey,
        widget.entry.title,
        widget.entry.year,
        app.profile.region,
      );
    }
  }

  Future<void> _open(LinkSource source) async {
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final uri = source.build(
      widget.entry.title,
      widget.entry.year,
      app.profile.region,
    );
    // The link opens in the user's own browser. This app never loads these sites itself.
    final ok = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok)
      messenger.showSnackBar(
        SnackBar(content: Text('Could not open ${source.name}')),
      );
  }

  Widget _chips(String label, List<String> names) {
    if (names.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: Palette.muted),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final n in names) Chip(label: Text(n))],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final region = app.profile.region;
    final entry = widget.entry;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          shrinkWrap: true,
          children: [
            Text(
              '${entry.title}${entry.year != null ? ' (${entry.year})' : ''}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            // Buttons for the linked sites chosen in Profile.
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Watch now'),
                  onPressed: () => openLinkedSite(
                    context,
                    app,
                    SiteKind.watch,
                    entry.title,
                    entry.year,
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  label: const Text('Watch anime'),
                  onPressed: () => openLinkedSite(
                    context,
                    app,
                    SiteKind.anime,
                    entry.title,
                    entry.year,
                  ),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Download'),
                  onPressed: () => openLinkedSite(
                    context,
                    app,
                    SiteKind.download,
                    entry.title,
                    entry.year,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Where to watch legally ($region)',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _note!,
                  style: const TextStyle(color: Palette.muted),
                ),
              )
            else
              FutureBuilder<WatchInfo?>(
                future: _availability,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(12),
                      child: LinearProgressIndicator(),
                    );
                  }
                  if (snap.hasError) {
                    return const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Could not load availability. Check your connection and key.',
                        style: TextStyle(color: Palette.muted),
                      ),
                    );
                  }
                  final info = snap.data;
                  if (info == null) {
                    return const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'TMDB does not know this title.',
                        style: TextStyle(color: Palette.muted),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (info.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'No streaming, rental or purchase options listed for $region.',
                            style: const TextStyle(color: Palette.muted),
                          ),
                        ),
                      _chips('Included with a subscription', info.stream),
                      _chips('Rent', info.rent),
                      _chips('Buy', info.buy),
                      if (info.link != null)
                        TextButton(
                          onPressed: () => launchUrl(
                            Uri.parse(info.link!),
                            mode: LaunchMode.externalApplication,
                          ),
                          child: const Text('See all options on JustWatch'),
                        ),
                      // TMDB requires crediting JustWatch for this data.
                      const Text(
                        'Availability data by JustWatch, via TMDB.',
                        style: TextStyle(fontSize: 11, color: Palette.muted),
                      ),
                    ],
                  );
                },
              ),
            const SizedBox(height: 20),
            const Text(
              'Your sites',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            if (app.profile.sources.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Add sites in Settings > Profile and link sources.',
                  style: TextStyle(color: Palette.muted),
                ),
              ),
            for (final s in app.profile.sources)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.name),
                subtitle: Text(
                  Uri.tryParse(
                        s.url.replaceAll('{', '').replaceAll('}', ''),
                      )?.host ??
                      '',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.open_in_new),
                onTap: () => _open(s),
              ),
          ],
        ),
      ),
    );
  }
}
