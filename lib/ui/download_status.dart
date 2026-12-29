// A small live "Downloading" block: progress bar plus size, speed and peers.
// Shared by the wishlist rows, the "view more" sheet, the title info screen and the series sheet.

import 'package:flutter/material.dart';

import '../core/download_models.dart';
import 'theme.dart';

/// "1.2 GB" / "340 MB" for a byte count.
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final gb = bytes / 1073741824;
  return gb >= 1
      ? '${gb.toStringAsFixed(2)} GB'
      : '${(bytes / 1048576).toStringAsFixed(0)} MB';
}

/// "1.2 MB/s" / "340 KB/s" for a bytes-per-second rate.
String formatRate(int bps) {
  final mb = bps / 1048576;
  return mb >= 1
      ? '${mb.toStringAsFixed(1)} MB/s'
      : '${(bps / 1024).round()} KB/s';
}

/// One line that says what a download is doing right now.
String downloadStatusLine(DownloadRecord r) {
  switch (r.status) {
    case DownloadStatus.fetchingInfo:
      return 'Finding the file…';
    case DownloadStatus.queued:
      return 'Queued';
    case DownloadStatus.waiting:
      return r.waitReason ?? 'Waiting for network';
    case DownloadStatus.paused:
      return 'Paused at ${(r.progress * 100).round()}%';
    case DownloadStatus.downloading:
      final size = r.totalBytes > 0
          ? '${formatBytes(r.doneBytes)} of ${formatBytes(r.totalBytes)}'
          : '${(r.progress * 100).round()}%';
      return r.held
          ? '$size · paused'
          : '$size · ${formatRate(r.downRate)} · ${r.peers} peers';
    default:
      return '';
  }
}

/// Progress bar with the status line under it.
class DownloadProgress extends StatelessWidget {
  const DownloadProgress(this.record, {super.key, this.compact = false});
  final DownloadRecord record;
  final bool compact; // smaller text, for list rows

  @override
  Widget build(BuildContext context) {
    final r = record;
    final indeterminate =
        r.status == DownloadStatus.fetchingInfo || r.progress <= 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: indeterminate ? null : r.progress.clamp(0.0, 1.0),
            minHeight: compact ? 4 : 6,
            color: Palette.sky,
            backgroundColor: Palette.border,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          downloadStatusLine(r),
          style: TextStyle(
            fontSize: compact ? 11 : 12,
            color: Palette.muted,
          ),
        ),
      ],
    );
  }
}
