// Chooses the torrent engine: the real one on Android, a stand-in everywhere else.

import 'dart:io' show Platform;

import 'native_torrent_engine.dart';
import 'torrent_engine.dart';

TorrentEngine createTorrentEngine() => Platform.isAndroid ? NativeTorrentEngine() : UnavailableEngine();
