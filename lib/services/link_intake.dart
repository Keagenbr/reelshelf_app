// Collects magnet links that reach the app from outside (Android):
//   - another app or a browser opens a magnet: link and picks Reelshelf ("Open with");
//   - the link arrives while the app is already running.
// HomeShell watches this object and opens the "Add download" sheet for each link.

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../core/torrent_link.dart';

class LinkIntake extends ChangeNotifier {
  /// Links waiting for the UI to deal with them. HomeShell empties this list.
  final List<String> pending = [];
  StreamSubscription<Uri>? _sub;

  Future<void> start() async {
    final links = AppLinks();
    try {
      // A link that started the app.
      final initial = await links.getInitialLink();
      if (initial != null) _add(initial.toString());
    } catch (_) {
      // No initial link simply means the app was opened normally.
    }
    try {
      // Links that arrive while the app runs.
      _sub = links.uriLinkStream.listen((uri) => _add(uri.toString()), onError: (_) {});
    } catch (_) {
      // Platforms without link support never deliver links.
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
