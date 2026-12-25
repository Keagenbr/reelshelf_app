// Collects magnet links (and .torrent paths) that reach the app from outside:
//   - Desktop: the app is started with the link as a command-line argument
//     (what a registered "magnet:" handler does), or a link arrives while it runs.
// HomeShell watches this object and opens the "Add download" sheet for each link.

import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../core/torrent_link.dart';

class LinkIntake extends ChangeNotifier {
  /// Links waiting for the UI to deal with them. HomeShell empties this list.
  final List<String> pending = [];
  StreamSubscription<Uri>? _sub;

  /// Starts listening. [launchArgs] are the command-line arguments (empty when started normally).
  Future<void> start(List<String> launchArgs) async {
    // 1. Command-line arguments on desktop.
    for (final arg in launchArgs) {
      if (isMagnet(arg)) {
        _add(arg);
      } else if (arg.toLowerCase().endsWith('.torrent') &&
          await File(arg).exists()) {
        try {
          _add(magnetFromTorrentBytes(await File(arg).readAsBytes()));
        } on TorrentFormatException {
          // An unreadable file is ignored; the user can still add it from the sheet.
        }
      }
    }
    // 2. Links opened while the app is closed (initial link) or running (stream).
    final links = AppLinks();
    try {
      final initial = await links.getInitialLink();
      if (initial != null) _add(initial.toString());
    } catch (_) {
      // Platforms without an initial link simply have none.
    }
    try {
      _sub = links.uriLinkStream.listen(
        (uri) => _add(uri.toString()),
        onError: (_) {},
      );
    } catch (_) {
      // Platforms without link support simply never deliver links.
    }
  }

  void _add(String link) {
    if (!isMagnet(link)) return;
    pending.add(link);
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
