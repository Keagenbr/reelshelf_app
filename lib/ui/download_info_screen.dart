// Download info: everything about one download, opened from the Downloads tab.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'title_info_screen.dart';

/// Opens the Download info screen for [record].
void openDownloadInfo(BuildContext context, DownloadRecord record) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => DownloadInfoScreen(downloadId: record.id)),
  );
}

class DownloadInfoScreen extends StatelessWidget {
  const DownloadInfoScreen({super.key, required this.downloadId});

  // The id (not the record) is passed, so the screen follows live changes and removal.
  final int? downloadId;

  @override
  Widget build(BuildContext context) {
    final records = context.watch<AppState>().downloads.records;
    final matches = records.where((r) => r.id == downloadId);
    final r = matches.isEmpty ? null : matches.first;

    return Scaffold(
      appBar: AppBar(title: const Text('Download info')),
      body: r == null
          ? const Center(child: Text('This download is no longer in the list.'))
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // The full name: the list card cuts it off after two lines.
                Text(r.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                if (r.year != null) Text('${r.year}', style: const TextStyle(color: Palette.muted)),
                const SizedBox(height: 16),
                DownloadDetails(record: r),
              ],
            ),
    );
  }
}
