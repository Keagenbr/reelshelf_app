# Turns on in-app torrent downloads (Windows). Run from the project root:
#   powershell -ExecutionPolicy Bypass -File tool\enable_torrents.ps1
# It (1) adds the libtorrent_flutter package, (2) copies the real engine into lib\services,
# (3) points DownloadManager at it. Safe to run twice.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

flutter pub add libtorrent_flutter:^2.0.0
Copy-Item optional\torrent\libtorrent_engine.dart lib\services\libtorrent_engine.dart -Force

$f = 'lib\state\download_manager.dart'
$text = Get-Content $f -Raw
if ($text -notmatch 'libtorrent_engine.dart') {
  # add the import right after the interface import, then use the real engine by default
  $text = $text.Replace("import '../services/torrent_engine.dart';", "import '../services/libtorrent_engine.dart';`nimport '../services/torrent_engine.dart';")
  $text = $text.Replace('engine ?? createTorrentEngine()', 'engine ?? createLibtorrentEngine()')
  Set-Content $f $text -NoNewline
}
Write-Host 'Torrents enabled. Now run: flutter run -d windows'
