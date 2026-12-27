// Posters for titles that live on your OTHER devices (view only): single titles and movie series.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api_client.dart';
import '../state/app_state.dart';
import 'app_icons.dart';
import 'status_pill.dart';
import 'theme.dart';
import 'title_popup.dart';

/// Films of one movie series that exist on another device (shown as ONE tile).
class RemoteSeries {
  RemoteSeries(this.id, this.name, this.films);
  final int id;
  final String name;
  final List<RemoteTitle> films;
}

/// Turns a flat list of remote titles into tiles: films that share a series become one [RemoteSeries].
List<Object> groupRemote(List<RemoteTitle> titles) {
  final byCol = <int, List<RemoteTitle>>{};
  for (final t in titles) {
    if (!t.isTv && t.collId != null) byCol.putIfAbsent(t.collId!, () => []).add(t);
  }
  final out = <Object>[];
  final done = <int>{};
  for (final t in titles) {
    final c = t.collId;
    if (t.isTv || c == null || byCol[c]!.length < 2) {
      out.add(t);
    } else if (done.add(c)) {
      // Oldest film first inside the series.
      final films = byCol[c]!..sort((a, b) => (a.year ?? 9999).compareTo(b.year ?? 9999));
      out.add(RemoteSeries(c, t.collName ?? 'Series', films));
    }
  }
  return out;
}

/// The poster of a remote title (public so the info popup can show it too).
Widget remotePoster(String? path, String title, bool isTv) =>
    _poster(path, title, isTv ? Icons.tv_rounded : AppIcons.film);

String _posterUrl(String path) => 'https://image.tmdb.org/t/p/w342$path';

// A poster image from TMDB with a coloured fallback while loading or when there is none.
Widget _poster(String? path, String title, IconData icon) {
  final fallback = Container(
    color: tintFor(title),
    alignment: Alignment.center,
    child: Icon(icon, size: 34, color: Colors.white24),
  );
  if (path == null) return fallback;
  return Image.network(
    _posterUrl(path),
    fit: BoxFit.cover,
    errorBuilder: (_, __, ___) => fallback,
    loadingBuilder: (_, child, p) => p == null ? child : fallback,
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.poster, required this.title, required this.caption, required this.badge, this.onTap, this.status = 0});
  final int status; // 0 = none; otherwise a small status icon at the bottom-right
  final Widget poster;
  final String title;
  final String caption;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    poster,
                    if (status != 0)
                      Positioned(
                        bottom: 8,
                        right: 8,
                        child: Icon(statusIcon(status), size: 22, color: statusColor(status), shadows: const [Shadow(blurRadius: 6)]),
                      ),
                    if (badge != null)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(999), border: Border.all(color: Colors.white24)),
                          child: Text(badge!, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Palette.muted)),
        ],
      ),
    );
  }
}

/// One title from another device.
class RemoteTile extends StatelessWidget {
  const RemoteTile({super.key, required this.title});
  final RemoteTitle title;

  @override
  Widget build(BuildContext context) {
    final t = title;
    // Watching on another device shows here too: the status comes from the synced flags.
    final status = context.watch<AppState>().remoteStatus(t);
    return _Card(
      poster: _poster(t.poster, t.title, t.isTv ? Icons.tv_rounded : AppIcons.film),
      title: t.title,
      caption: t.isTv ? '${t.count} episode${t.count == 1 ? '' : 's'}' : '${t.year ?? ''} · ${t.device}',
      badge: null,
      status: status,
      onTap: () => showRemotePopup(context, t), // info popup, same as for local titles
    );
  }
}

/// A movie series from another device; tap to see its films.
class RemoteSeriesTile extends StatelessWidget {
  const RemoteSeriesTile({super.key, required this.series});
  final RemoteSeries series;

  @override
  Widget build(BuildContext context) {
    final poster = series.films.map((f) => f.poster).whereType<String>().firstOrNull;
    return _Card(
      poster: _poster(poster, series.name, AppIcons.layers),
      title: series.name,
      caption: '${series.films.length} films',
      badge: '${series.films.length}',
      onTap: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(16),
              children: [
                Text(series.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final f in series.films)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: SizedBox(width: 40, height: 60, child: ClipRRect(borderRadius: BorderRadius.circular(6), child: _poster(f.poster, f.title, AppIcons.film))),
                    title: Text(f.title),
                    subtitle: Text('${f.year ?? ''} · ${f.device}'),
                    trailing: Builder(builder: (c) {
                      final st = c.watch<AppState>().remoteStatus(f);
                      return st == 0 ? const SizedBox.shrink() : Icon(statusIcon(st), color: statusColor(st));
                    }),
                    onTap: () {
                      Navigator.pop(ctx);
                      showRemotePopup(context, f);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
