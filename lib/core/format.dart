// Small helpers that turn numbers into text for the screens ("5.1 GB", "3.4 MB/s", "15 min").

/// 8800000000 -> "8.2 GB". Uses 1024-based units, like most file managers.
String formatBytes(num bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  // Whole bytes and large numbers need no decimals; the rest get one.
  final text = (unit == 0 || value >= 100)
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

/// Bytes per second -> "3.4 MB/s".
String formatRate(num bytesPerSecond) => '${formatBytes(bytesPerSecond)}/s';

/// Seconds -> "15 min", "2 h 5 min" or "under 1 min". Null when the speed is zero (no estimate).
String? formatEta(num remainingBytes, num bytesPerSecond) {
  if (bytesPerSecond <= 0 || remainingBytes <= 0) return null;
  final seconds = (remainingBytes / bytesPerSecond).round();
  if (seconds < 60) return 'under 1 min';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours h' : '$hours h $rest min';
}

/// Kilobytes per second setting -> "Unlimited", "512 KB/s" or "4 MB/s". 0 means no limit.
String formatLimit(int kilobytesPerSecond) {
  if (kilobytesPerSecond <= 0) return 'Unlimited';
  if (kilobytesPerSecond >= 1024) {
    final mb = kilobytesPerSecond / 1024;
    return '${mb == mb.roundToDouble() ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1)} MB/s';
  }
  return '$kilobytesPerSecond KB/s';
}
