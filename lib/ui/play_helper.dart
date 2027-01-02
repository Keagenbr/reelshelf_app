// One function every screen uses to play a file.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../services/player_launcher.dart';
import '../state/app_state.dart';
import 'playback_session.dart';
import 'video_player_screen.dart';

/// True when the in-app player can be used on this device (Windows or Android, library loaded).
bool get _inAppAvailable => (Platform.isWindows || Platform.isAndroid) && inAppPlayerReady;

/// Opens the in-app player for [items]. Returns false when it could not play them, so the caller
/// can fall back to the default player. The player marks the files Watching / Watched itself.
Future<bool> _playInApp(BuildContext context, List<LibraryItem> items, [int start = 0]) async {
  try {
    // One session owns the player; it replaces any video that is still playing in the mini-player.
    final session = PlaybackSession(context.read<AppState>(), items, start);
    replaceSession(session);
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => VideoPlayerScreen(session: session)),
    );
    return ok ?? true; // closed with the system back gesture: it did play
  } catch (_) {
    return false;
  }
}

/// Plays [item] using the player the user prefers.
/// In-app player first on Windows; the system's default player if it cannot play the file. If the preference
/// is "ask", or the default player cannot be started, we ask which player to use.
Future<void> playItem(BuildContext context, LibraryItem item) async {
  final app = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);

  var choice = app.settings.player; // 'inapp', 'system', 'ask' or 'custom:...'
  if (choice == 'ask') {
    final picked = await _askWhichPlayer(context);
    if (picked == null) return; // user cancelled
    choice = picked;
  }
  if (choice == 'inapp') {
    // The in-app player gets the whole series / film collection as a playlist, starting at this file.
    final queue = app.queueFor(item);
    if (_inAppAvailable && await _playInApp(context, queue.items, queue.start)) return;
    if (_inAppAvailable) {
      messenger.showSnackBar(
        const SnackBar(content: Text('The in-app player could not play this file. Opening your default video player.')),
      );
    }
    choice = 'system'; // fallback: the system's default video player
    if (!context.mounted) return;
  }

  var error = await PlayerLauncher.play(item.path, choice);

  // The default player failed: let the user pick another player instead of giving up.
  if (error != null && choice == 'system' && context.mounted) {
    messenger.showSnackBar(
      SnackBar(content: Text('$error Choose another player.')),
    );
    final picked = await _askWhichPlayer(context);
    if (picked != null) error = await PlayerLauncher.play(item.path, picked);
  }
  if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
}

/// Plays the next unwatched episode of [g] and queues the ones after it as a playlist.
/// The first episode is marked "Watching" so it shows in Continue Watching until it is marked watched.
Future<void> playContinue(BuildContext context, TitleGroup g) async {
  final app = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final list = app.playlistFrom(g);
  if (list.isEmpty) return;
  var choice = app.settings.player;
  if (choice == 'ask') {
    final picked = await _askWhichPlayer(context);
    if (picked == null) return;
    choice = picked;
  }
  if (choice == 'inapp') {
    // Whole series in the playlist, starting at the next unwatched episode.
    final queue = app.queueFromNext(g);
    if (_inAppAvailable && await _playInApp(context, queue.items, queue.start)) return;
    if (_inAppAvailable) {
      messenger.showSnackBar(
        const SnackBar(content: Text('The in-app player could not play this file. Opening your default video player.')),
      );
    }
    choice = 'system'; // fallback: the system's default video player
  }
  final error = await PlayerLauncher.playMany([for (final i in list) i.path], choice);
  if (error != null) {
    messenger.showSnackBar(SnackBar(content: Text(error)));
    return;
  }
  await app.markStarted(list.first);
}

// A small dialog listing the players the user can pick.
Future<String?> _askWhichPlayer(BuildContext context) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Open with'),
      children: [
        if (_inAppAvailable)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'inapp'),
            child: const Text('In-app player'),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, 'system'),
          child: Text(Platform.isAndroid ? "Phone's video player" : 'Default video player'),
        ),
        if (Platform.isWindows || Platform.isLinux)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'browse'),
            child: const Text('Choose a program...'),
          ),
      ],
    ),
  );
  if (choice != 'browse') return choice;
  // Desktop only: let the user pick any player executable.
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: 'Choose a video player',
  );
  final path = result?.files.single.path;
  return path == null ? null : 'custom:$path';
}
