// Screen 3: the wishlist.

import 'dart:async';

import 'dart:io';

import 'package:flutter/material.dart';
import 'app_icons.dart';
import 'package:provider/provider.dart';

import '../data/tmdb_client.dart';
import '../state/app_state.dart';
import '../core/download_models.dart';
import '../core/models.dart';
import 'find_online_sheet.dart';
import 'download_status.dart';
import 'status_chip.dart';
import 'theme.dart';
import 'title_info_screen.dart';

class WishlistScreen extends StatelessWidget {
  const WishlistScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final list = app.wishlist;
    // The three counters follow what is on THIS device, not the synced status.
    int count(TitleBadge b) => list.where((w) => app.badgeFor(w) == b).length;
    final onDevice = list.where((w) => app.badgeFor(w) == TitleBadge.downloaded).toList();
    final wanted = list.where((w) => app.badgeFor(w) != TitleBadge.downloaded).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addDialog(context),
        icon: const Icon(AppIcons.plus),
        label: const Text('Add title'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Wishlist',
            style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700),
          ),
          const Text(
            'Tap a title to see if it is in your library',
            style: TextStyle(color: Palette.muted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          // Three counters like the design.
          Row(
            children: [
              for (final b in TitleBadge.values)
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${count(b)}',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            BadgeStyle.of(b).label,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Nothing here yet. Tap "Add title" to start tracking something.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Palette.muted),
              ),
            ),
          // Titles still wanted or downloading come first.
          for (final w in wanted) _row(context, app, w),
          // Titles whose file is already on this device get their own section.
          if (onDevice.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              'On this device',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
                  ? 'Already in your library. Use the bin button to take a title off the wishlist.'
                  : 'Already in your library. Swipe a row to take it off the wishlist.',
              style: const TextStyle(color: Palette.muted, fontSize: 13),
            ),
            const SizedBox(height: 8),
            for (final w in onDevice) _row(context, app, w),
          ],
          const SizedBox(
            height: 80,
          ), // room so the button never covers the last row
        ],
      ),
    );
  }

  // One wishlist row, as in the design: poster, name, a note line, a thin progress bar and a status pill.
  // While a download runs there are pause / resume and cancel buttons on the right.
  Widget _row(BuildContext context, AppState app, WishlistEntry w) {
    final badge = app.badgeFor(w);
    final r = app.downloadForWish(w);
    final style = BadgeStyle.of(badge);
    // Desktop has no swipe: it gets a remove button. Touch screens get a swipe hint.
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final pillColor = switch (badge) {
      TitleBadge.want => Palette.amber,
      TitleBadge.downloading => Palette.sky,
      TitleBadge.downloaded => Palette.teal,
    };
    final note = r != null
        ? downloadStatusLine(r)
        : (badge == TitleBadge.downloaded ? 'Already in your library' : 'Not on this device yet');
    Widget round(IconData icon, String tip, VoidCallback onTap) => IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          style: IconButton.styleFrom(
            side: const BorderSide(color: Palette.border),
            backgroundColor: Palette.bg,
          ),
          icon: Icon(icon, size: 20),
          onPressed: onTap,
        );
    return Dismissible(
      key: ValueKey('wish-${w.uid}'),
      direction: DismissDirection.endToStart,
      background: Container(
        decoration: BoxDecoration(color: Colors.red.shade900, borderRadius: BorderRadius.circular(14)),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Icon(AppIcons.trash),
      ),
      onDismissed: (_) => app.deleteWish(w),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: Palette.surface,
          border: Border.all(color: Palette.border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          // Tapping opens the info screen.
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => TitleInfoScreen(wishUid: w.uid)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                _WishThumb(entry: w),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${w.title}${w.year != null ? ' (${w.year})' : ''}',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 3),
                      Text(note, style: const TextStyle(fontSize: 12, color: Palette.muted)),
                      if (r != null) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (r.status == DownloadStatus.fetchingInfo || r.progress <= 0)
                                ? null
                                : r.progress.clamp(0.0, 1.0),
                            minHeight: 4,
                            color: Palette.sky,
                            backgroundColor: Palette.border,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      // The status pill (icon and word, so colour is never the only clue).
                      Row(children: [Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: pillColor, borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(style.icon, size: 14, color: Palette.bg),
                            const SizedBox(width: 5),
                            Text(
                              r != null && isPausedDownload(r) ? 'Paused' : style.label,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Palette.bg),
                            ),
                          ],
                        ),
                      ),
                        if (!desktop) ...[
                          const Spacer(),
                          // Hint that the row can be swiped away.
                          const Icon(Icons.swipe_left_rounded, size: 14, color: Palette.muted),
                          const SizedBox(width: 4),
                          const Text('Swipe to remove', style: TextStyle(fontSize: 11, color: Palette.muted)),
                        ],
                      ]),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Controls: pause / resume and cancel while downloading; "Find online" for wanted titles.
                if (r != null)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      round(
                        isPausedDownload(r) ? Icons.play_arrow_rounded : Icons.pause_rounded,
                        isPausedDownload(r) ? 'Resume' : 'Pause',
                        () => togglePause(context, r),
                      ),
                      const SizedBox(height: 6),
                      round(Icons.close_rounded, 'Cancel download', () => confirmCancelDownload(context, r)),
                    ],
                  )
                else if (badge == TitleBadge.want)
                  round(AppIcons.findOnline, 'Find online', () => showFindOnline(context, w))
                else
                  const Icon(AppIcons.chevronRight, color: Palette.muted),
                if (desktop) ...[
                  const SizedBox(width: 6),
                  round(AppIcons.trash, 'Remove from wishlist', () => app.deleteWish(w)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Dialog with live TMDB search. With nothing typed it shows what is trending (recommended).
  Future<void> _addDialog(BuildContext context) async {
    final app = context.read<AppState>();
    final title = TextEditingController();
    final year = TextEditingController();
    final all =
        <
          TmdbSuggestion
        >[]; // filled when the person taps "Add all" on a movie series
    final ok = await showDialog<Object>(
      context: context,
      builder: (ctx) =>
          _AddWishDialog(title: title, year: year, app: app, addAll: all),
    );
    if (ok == 'all') {
      for (final f in all) {
        await app.addWish(f.title, f.year);
      }
      return;
    }
    if (ok == true && title.text.trim().isNotEmpty) {
      await app.addWish(title.text.trim(), int.tryParse(year.text.trim()));
    }
  }
}

class _AddWishDialog extends StatefulWidget {
  const _AddWishDialog({
    required this.title,
    required this.year,
    required this.app,
    required this.addAll,
  });
  final List<TmdbSuggestion>
  addAll; // out: the series to add when "Add all" is tapped
  final TextEditingController title;
  final TextEditingController year;
  final AppState app;

  @override
  State<_AddWishDialog> createState() => _AddWishDialogState();
}

class _AddWishDialogState extends State<_AddWishDialog> {
  List<TmdbSuggestion> _results = [];
  String? _seriesName; // set when the search found a movie series
  List<TmdbSuggestion> _series = []; // that series in release order
  int _seq = 0; // numbers each search so only the newest may show its results
  bool _loading = false;
  Timer?
  _debounce; // waits for a pause in typing so we do not call TMDB on every key

  @override
  void initState() {
    super.initState();
    _run(''); // show recommended (trending) right away
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _typed(String v) {
    widget.year
        .clear(); // typing again means the tapped suggestion no longer applies
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(v.trim()));
  }

  Future<void> _run(String q) async {
    final app = widget.app;
    if (!app.tmdbReady) return; // no key or offline: plain fields still work
    final my = ++_seq;
    setState(() => _loading = true);
    try {
      final key = app.settings.tmdbKey;
      final r = q.length < 2
          ? await app.tmdb.trending(key)
          : await app.tmdb.searchMulti(key, q);
      if (!mounted || my != _seq) return; // a newer search replaced this one
      setState(() {
        _results = r.take(8).toList();
        _seriesName = null;
        _series = [];
      });
      // Sequels arrive a moment later so the first results are not delayed.
      if (q.length >= 2) {
        final fr = await app.franchiseFor(r);
        if (!mounted || my != _seq) return;
        if (fr != null)
          setState(() {
            _seriesName = fr.name;
            _series = fr.parts;
          });
      }
    } catch (_) {
      if (mounted && my == _seq) setState(() => _results = []);
    } finally {
      if (mounted && my == _seq) setState(() => _loading = false);
    }
  }

  // One tappable result row: poster, title, type and year. Tapping fills in the title (and its year).
  Widget _row(TmdbSuggestion s) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: s.posterPath == null
          ? Container(width: 32, height: 48, color: tintFor(s.title))
          : Image.network(
              'https://image.tmdb.org/t/p/w92${s.posterPath}',
              width: 32,
              height: 48,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  Container(width: 32, height: 48, color: tintFor(s.title)),
            ),
    ),
    title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      '${s.isTv ? 'Series' : 'Movie'}${s.year != null ? ' · ${s.year}' : ''}',
    ),
    onTap: () => setState(() {
      widget.title.text = s.title;
      widget.year.text =
          s.year?.toString() ?? ''; // kept without a visible year box
    }),
  );

  @override
  Widget build(BuildContext context) {
    final typing = widget.title.text.trim().length >= 2;
    return AlertDialog(
      title: const Text('Add to wishlist'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: widget.title,
              autofocus: true,
              onChanged: _typed,
              decoration: const InputDecoration(
                labelText: 'Title',
                prefixIcon: Icon(AppIcons.search),
              ),
            ),
            if (_results.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    typing ? 'Results' : 'Recommended',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Palette.muted,
                    ),
                  ),
                  if (_loading) ...[
                    const SizedBox(width: 8),
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (_series.length > 1) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '$_seriesName · release order',
                                style: const TextStyle(color: Palette.muted),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                widget.addAll.addAll(_series);
                                Navigator.pop(context, 'all');
                              },
                              child: Text('Add all ${_series.length}'),
                            ),
                          ],
                        ),
                      ),
                      for (final s in _series) _row(s),
                      if (_results.any(
                        (r) => r.isTv || !_series.any((p) => p.id == r.id),
                      ))
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            'More results',
                            style: TextStyle(color: Palette.muted),
                          ),
                        ),
                    ],
                    for (final s in _results)
                      if (_series.isEmpty ||
                          s.isTv ||
                          !_series.any((p) => p.id == s.id))
                        _row(s),
                  ],
                ),
              ),
            ] else if (!widget.app.tmdbReady)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Add a TMDB key in Settings (and go online) for live suggestions.',
                  style: TextStyle(fontSize: 12, color: Palette.muted),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Add'),
        ),
      ],
    );
  }
}

// Poster for one wishlist row, looked up through the same poster service as the library.
class _WishThumb extends StatelessWidget {
  const _WishThumb({required this.entry});
  final WishlistEntry entry;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final placeholder = Container(
      width: 44,
      height: 64,
      color: tintFor(entry.title),
      child: const Icon(AppIcons.film, size: 20, color: Colors.white24),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 44,
        height: 64,
        child: FutureBuilder<String?>(
          future: app.posterForWish(entry),
          builder: (context, snap) {
            final path = snap.data;
            if (path == null) return placeholder;
            return Image.file(
              File(path),
              width: 44,
              height: 64,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => placeholder,
            );
          },
        ),
      ),
    );
  }
}
