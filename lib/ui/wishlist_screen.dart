// Screen 3: the wishlist / download tracker.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../core/download_models.dart';
import 'find_online_sheet.dart';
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

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addDialog(context),
        icon: const Icon(Icons.add),
        label: const Text('Add title'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Wishlist', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
          const Text('Tap a title for its download state on this device',
              style: TextStyle(color: Palette.muted, fontSize: 13)),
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
                          Text('${count(b)}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                          Text(BadgeStyle.of(b).label, style: const TextStyle(fontSize: 12, color: Palette.muted)),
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
              child: Text('Nothing here yet. Tap "Add title" to start tracking something.',
                  textAlign: TextAlign.center, style: TextStyle(color: Palette.muted)),
            ),
          for (final w in list)
            // Swipe a row away to delete it.
            Dismissible(
              key: ValueKey('wish-${w.uid}'),
              direction: DismissDirection.endToStart,
              background: Container(
                color: Colors.red.shade900,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                child: const Icon(Icons.delete_outline),
              ),
              onDismissed: (_) => app.deleteWish(w),
              child: Card(
                child: ListTile(
                  title: Text('${w.title}${w.year != null ? ' (${w.year})' : ''}'),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(alignment: Alignment.centerLeft, child: TitleStatusChip(app.badgeFor(w))),
                  ),
                  // Tapping opens the info screen with the download controls.
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => TitleInfoScreen(wishUid: w.uid))),
                  // Streaming options and the user's own sites, for titles not on the device yet.
                  trailing: app.badgeFor(w) == TitleBadge.downloaded
                      ? const Icon(Icons.chevron_right)
                      : IconButton(
                          tooltip: 'Find online',
                          icon: const Icon(Icons.travel_explore),
                          onPressed: () => showFindOnline(context, w),
                        ),
                ),
              ),
            ),
          const SizedBox(height: 80), // room so the button never covers the last row
        ],
      ),
    );
  }

  // Dialog with a title field and an optional year.
  Future<void> _addDialog(BuildContext context) async {
    final app = context.read<AppState>();
    final title = TextEditingController();
    final year = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add to wishlist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: title, autofocus: true, decoration: const InputDecoration(labelText: 'Title')),
            TextField(
              controller: year,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Year (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && title.text.trim().isNotEmpty) {
      await app.addWish(title.text.trim(), int.tryParse(year.text.trim()));
    }
  }
}
