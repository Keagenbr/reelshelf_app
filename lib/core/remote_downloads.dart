// What another of your devices is downloading, as reported to the private server. View only.

import 'download_models.dart';

/// The part of a download that is shared. No magnet link and no folder path.
Map<String, Object?> downloadReport(DownloadRecord r) => {
  'id': r.id,
  'title': r.title,
  'status': r.status.name,
  'progress': r.progress,
  'totalBytes': r.totalBytes,
  'doneBytes': r.doneBytes,
  'downRate': r.downRate,
  'upRate': r.upRate,
  'peers': r.peers,
};

/// One phone's list, with how old the report was when it was read.
class RemoteDownloads {
  const RemoteDownloads(this.deviceName, this.age, this.records);
  final String deviceName;
  final Duration age;
  final List<DownloadRecord> records;

  /// An active download reports at least every 30 seconds, so silence for longer than this
  /// means the phone is offline or the app was closed.
  bool get stale => age.inSeconds > 75 && records.any((r) => r.downloading);

  /// Reads the server's answer, leaving out [ownDeviceId] and devices with nothing to show.
  static List<RemoteDownloads> parse(Map<String, dynamic> data, String ownDeviceId) {
    final now = data['serverTime'] as int? ?? 0;
    return [
      for (final d in (data['devices'] as List? ?? const []))
        if ((d as Map)['deviceId'] != ownDeviceId && (d['items'] as List).isNotEmpty)
          RemoteDownloads(
            '${d['deviceName']}',
            Duration(milliseconds: now - (d['updatedAt'] as int? ?? now)),
            [for (final i in d['items'] as List) _record(i as Map)],
          ),
    ];
  }

  // Rebuilds a record so the same rules (finished, downloading ...) apply as on the phone.
  static DownloadRecord _record(Map m) => DownloadRecord(
    id: m['id'] as int?,
    title: '${m['title']}',
    magnet: '',
    savePath: '',
    status: DownloadStatus.values.firstWhere(
      (s) => s.name == m['status'],
      orElse: () => DownloadStatus.error,
    ),
    progress: (m['progress'] as num?)?.toDouble() ?? 0,
    totalBytes: m['totalBytes'] as int? ?? 0,
    doneBytes: m['doneBytes'] as int? ?? 0,
    createdAt: 0,
    updatedAt: 0,
  )
    ..downRate = m['downRate'] as int? ?? 0
    ..upRate = m['upRate'] as int? ?? 0
    ..peers = m['peers'] as int? ?? 0;
}
