// One function every screen uses to play a file.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../services/player_launcher.dart';
import '../state/app_state.dart';

/// Plays [item] using the player the user prefers.
/// If the preference is "ask", or VLC cannot be started, we ask which player to use.
Future<void> playItem(BuildContext context, LibraryItem item) async {
  final app = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);

  var choice = app.settings.player; // 'vlc', 'ask' or 'custom:...'
  if (choice == 'ask') {
    final picked = await _askWhichPlayer(context);
    if (picked == null) return; // user cancelled
    choice = picked;
  }

  var error = await PlayerLauncher.play(item.path, choice);

  // VLC failed: let the user pick another player instead of giving up.
  if (error != null && choice == 'vlc' && context.mounted) {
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
        SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, 'vlc'),
          child: const Text('VLC'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, 'system'),
          child: const Text('System default player'),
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
