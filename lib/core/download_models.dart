// Data classes and rules for in-app torrent downloads (Android only).
// Downloads belong to ONE device and are saved in its local database. Only a status summary
// (no magnet link or folder) goes to the private server for your other devices to show.

/// The two states a wishlist title can be in on this device.
/// Want = the file is not on this device yet. Downloaded = the file is in the library
/// (the name is kept so saved data and screens that use it keep working).
enum TitleBadge { want, downloading, downloaded }

/// Where a download is in its life. Saved in the database as the enum name.
enum DownloadStatus {
  fetchingInfo, // waiting for the file list from peers (magnet links start here)
  downloading, // data is coming in
  queued, // waiting for a free slot (the "downloads at once" limit)
  waiting, // blocked by a network rule: Wi-Fi only, allowed networks or the schedule
  paused, // the user paused it
  seeding, // finished, still sharing until the seeding limit is reached
  completed, // all files are on disk and sharing has stopped
  error, // could not start; [DownloadRecord.error] says why
}

class DownloadRecord {
  DownloadRecord({
    this.id,
    required this.title,
    this.year,
    required this.magnet,
    required this.savePath,
    this.status = DownloadStatus.queued,
    this.progress = 0,
    this.totalBytes = 0,
    this.doneBytes = 0,
    this.uploadedBytes = 0,
    this.error,
    this.position = 0,
    this.finishedAt = 0,
    this.contentName = '',
    required this.createdAt,
    required this.updatedAt,
  });

  int? id;
  final String title;
  final int? year;
  // Every download is stored as a magnet link. A .torrent file is converted to one on import.
  final String magnet;
  // Folder the files are saved into.
  final String savePath;
  DownloadStatus status;
  double progress; // 0.0 to 1.0
  int totalBytes;
  int doneBytes;
  int uploadedBytes; // shared with other peers so far (for the seeding ratio)
  String? error;
  int position; // order in the queue: the smaller, the sooner it runs
  int finishedAt; // when the download finished (ms), 0 while it is still running
  // File or folder name the torrent creates inside [savePath]. Known once the file list arrives.
  String contentName;
  final int createdAt;
  int updatedAt;

  // ---- Live values: shown while the app runs, not saved ----
  int? engineId; // id of this download inside the torrent engine
  int downRate = 0; // bytes per second
  int upRate = 0;
  int peers = 0;
  bool held = false; // the engine copy is paused by us (queue or network rule)
  String? waitReason; // why a "waiting" download is not moving

  /// Not finished yet and not failed: it still needs the downloader's attention.
  bool get downloading =>
      status == DownloadStatus.fetchingInfo ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.queued ||
      status == DownloadStatus.waiting;

  /// All files are on disk (whether or not it is still being shared).
  bool get finished =>
      status == DownloadStatus.seeding || status == DownloadStatus.completed;

  /// True when the progress bar should animate: the download is actively running but has no
  /// percentage to show yet. Paused, queued and waiting downloads get a still bar.
  bool get indeterminate =>
      running && (status == DownloadStatus.fetchingInfo || progress <= 0);

  /// Whether the engine should be moving data for this download right now.
  bool get running =>
      (status == DownloadStatus.fetchingInfo ||
          status == DownloadStatus.downloading) &&
      !held;

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'year': year,
    'magnet': magnet,
    'save_path': savePath,
    'status': status.name,
    'progress': progress,
    'total_bytes': totalBytes,
    'done_bytes': doneBytes,
    'uploaded_bytes': uploadedBytes,
    'error': error,
    'position': position,
    'finished_at': finishedAt,
    'content_name': contentName,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  factory DownloadRecord.fromMap(Map<String, Object?> m) => DownloadRecord(
    id: m['id'] as int?,
    title: m['title'] as String,
    year: m['year'] as int?,
    magnet: m['magnet'] as String,
    savePath: m['save_path'] as String,
    status: DownloadStatus.values.firstWhere(
      (s) => s.name == m['status'],
      orElse: () => DownloadStatus.error,
    ),
    progress: (m['progress'] as num?)?.toDouble() ?? 0,
    totalBytes: m['total_bytes'] as int? ?? 0,
    doneBytes: m['done_bytes'] as int? ?? 0,
    uploadedBytes: m['uploaded_bytes'] as int? ?? 0,
    error: m['error'] as String?,
    position: m['position'] as int? ?? 0,
    finishedAt: m['finished_at'] as int? ?? 0,
    contentName: m['content_name'] as String? ?? '',
    createdAt: m['created_at'] as int? ?? 0,
    updatedAt: m['updated_at'] as int? ?? 0,
  );
}

/// Why downloads may NOT use the network right now, or null when they may.
/// A pure function so every rule is easy to test.
///  - [onWifi] is true on Wi-Fi or ethernet, [onMobile] on mobile data only.
///  - [ssid] is the name of the connected Wi-Fi (null when it cannot be read).
///  - The schedule runs from [startMin] to [endMin] (minutes after midnight); it may cross midnight.
String? downloadBlockReason({
  required bool wifiOnly,
  required bool onWifi,
  required bool onMobile,
  required bool onlyNamedNetworks,
  required List<String> allowedNetworks,
  required String? ssid,
  required bool scheduleOn,
  required int startMin,
  required int endMin,
  required int nowMin,
}) {
  if (!onWifi && !onMobile) return 'No connection';
  if (!onWifi && wifiOnly) return 'Waiting for Wi-Fi';
  if (onWifi && onlyNamedNetworks && allowedNetworks.isNotEmpty) {
    if (ssid == null) return 'Cannot read the Wi-Fi name (allow location access)';
    if (!allowedNetworks.contains(ssid)) return 'Not an allowed network ($ssid)';
  }
  if (scheduleOn && !inScheduleWindow(nowMin, startMin, endMin)) {
    return 'Outside the schedule (${formatMinutes(startMin)}-${formatMinutes(endMin)})';
  }
  return null;
}

/// True when [now] lies inside the window that starts at [start] and ends at [end] (minutes after midnight).
/// A window like 22:00 to 06:00 crosses midnight. Equal times mean "all day".
bool inScheduleWindow(int now, int start, int end) {
  if (start == end) return true;
  return start < end ? now >= start && now < end : now >= start || now < end;
}

/// 390 -> "06:30".
String formatMinutes(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

/// Whether a finished download should stop being shared.
/// [mode] is 'never' (stop at once), 'ratio', 'time' or 'forever'.
bool shouldStopSeeding({
  required String mode,
  required double ratioLimit,
  required int hoursLimit,
  required int uploaded,
  required int total,
  required int finishedAt,
  required int nowMs,
}) {
  switch (mode) {
    case 'forever':
      return false;
    case 'ratio':
      return total > 0 && uploaded / total >= ratioLimit;
    case 'time':
      return finishedAt > 0 && nowMs - finishedAt >= hoursLimit * 3600000;
    default: // 'never'
      return true;
  }
}
