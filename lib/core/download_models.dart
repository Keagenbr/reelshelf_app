// Data classes for in-app downloads. Downloads belong to ONE device: they are saved in the
// local database only and are never sent to the private server.

/// Where a download is in its life. Saved in the database as the enum name.
enum DownloadStatus {
  fetchingInfo, // waiting for the file list from peers (magnet links start here)
  downloading, // data is coming in
  paused, // the user paused it
  waitingForWifi, // "Wi-Fi only" is on and the device is on mobile data
  completed, // all files are on disk
  error, // could not start; [DownloadRecord.error] says why
}

/// The three states the title info screen shows, each with its own icon.
enum TitleBadge { want, downloading, downloaded }

class DownloadRecord {
  DownloadRecord({
    this.id,
    this.wishUid,
    required this.title,
    this.year,
    required this.magnet,
    required this.savePath,
    this.status = DownloadStatus.fetchingInfo,
    this.progress = 0,
    this.totalBytes = 0,
    this.doneBytes = 0,
    this.error,
    required this.createdAt,
    required this.updatedAt,
  });

  int? id;
  // The wishlist entry this download belongs to (null when it was started without one).
  final String? wishUid;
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
  String? error;
  final int createdAt;
  int updatedAt;

  // ---- Live values: shown while the app runs, not saved ----
  int? engineId; // id of this download inside the torrent engine
  int downRate = 0; // bytes per second
  int upRate = 0;
  int peers = 0;

  /// Still needs attention (not finished and not failed).
  bool get active => status != DownloadStatus.completed && status != DownloadStatus.error;

  /// Whether the engine should be moving data for this download right now.
  bool get running => status == DownloadStatus.fetchingInfo || status == DownloadStatus.downloading;

  Map<String, Object?> toMap() => {
        'id': id,
        'wish_uid': wishUid,
        'title': title,
        'year': year,
        'magnet': magnet,
        'save_path': savePath,
        'status': status.name,
        'progress': progress,
        'total_bytes': totalBytes,
        'done_bytes': doneBytes,
        'error': error,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory DownloadRecord.fromMap(Map<String, Object?> m) => DownloadRecord(
        id: m['id'] as int?,
        wishUid: m['wish_uid'] as String?,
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
        error: m['error'] as String?,
        createdAt: m['created_at'] as int? ?? 0,
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

/// Whether downloads may use the current network. Pure function so it is easy to test.
/// [wifiOnly] is the user's setting; [metered] is true when the device is on mobile data only.
bool downloadsAllowed({required bool wifiOnly, required bool metered}) => !wifiOnly || !metered;
