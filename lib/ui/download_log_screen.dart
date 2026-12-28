// The download changelog: one line for every download that was started, paused, finished, failed or removed.
// Kept on this device only.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import 'theme.dart';

class DownloadLogScreen extends StatelessWidget {
  const DownloadLogScreen({super.key});

  // Icon and colour for each kind of entry.
  static (IconData, Color) _look(String event) {
    switch (event) {
      case 'Finished':
        return (Icons.check_circle_rounded, const Color(0xFF17B8A6));
      case 'Failed':
        return (Icons.error_rounded, const Color(0xFFE5645B));
      case 'Paused':
        return (Icons.pause_circle_rounded, Palette.muted);
      case 'Cancelled':
      case 'Removed':
        return (Icons.cancel_rounded, Palette.muted);
      default: // Started, Resumed
        return (Icons.download_rounded, Palette.amber);
    }
  }

  // "26 Dec 2026, 13:06"
  static String _when(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.day} ${months[d.month - 1]} ${d.year}, ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>(); // rebuilds when a download changes
    final log = app.downloads.history;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Download changelog'),
        actions: [
          if (log.isNotEmpty)
            TextButton(onPressed: app.downloads.clearHistory, child: const Text('Clear')),
        ],
      ),
      body: log.isEmpty
          ? const Center(child: Text('Nothing downloaded yet', style: TextStyle(color: Palette.muted)))
          : ListView.separated(
              padding: const EdgeInsets.all(20),
              itemCount: log.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final e = log[i];
                final (icon, color) = _look('${e['event']}');
                return ListTile(
                  leading: Icon(icon, color: color),
                  title: Text('${e['title']}'),
                  subtitle: Text(
                    [_when(e['t'] as int), '${e['event']}', if (e['detail'] != null) '${e['detail']}'].join(' · '),
                  ),
                );
              },
            ),
    );
  }
}
