#!/usr/bin/env bash
# Turns on in-app torrent downloads (Linux). Run from the project root: ./tool/enable_torrents.sh
# It (1) adds the libtorrent_flutter package, (2) copies the real engine into lib/services,
# (3) points DownloadManager at it. Safe to run twice.
set -euo pipefail
cd "$(dirname "$0")/.."

flutter pub add libtorrent_flutter:^2.0.0
cp optional/torrent/libtorrent_engine.dart lib/services/libtorrent_engine.dart

f=lib/state/download_manager.dart
if ! grep -q "libtorrent_engine.dart" "$f"; then
  # add the import right after the interface import
  sed -i "s#^import '../services/torrent_engine.dart';#import '../services/libtorrent_engine.dart';\nimport '../services/torrent_engine.dart';#" "$f"
  # use the real engine by default
  sed -i "s#engine ?? createTorrentEngine()#engine ?? createLibtorrentEngine()#" "$f"
fi
echo "Torrents enabled. Now run: flutter run -d linux"
