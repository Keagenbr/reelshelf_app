// The frame around the four main screens.
// Narrow windows (phones) get a bottom bar, wide windows (desktop) get a side rail.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/link_intake.dart';
import '../state/download_manager.dart';
import 'add_download_sheet.dart';
import 'library_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'wishlist_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  late final LinkIntake _intake;

  @override
  void initState() {
    super.initState();
    // Open the "Add download" sheet for magnet links that arrive from outside the app,
    // including ones that arrived before this screen existed.
    _intake = context.read<LinkIntake>()..addListener(_drainLinks);
    WidgetsBinding.instance.addPostFrameCallback((_) => _drainLinks());
  }

  @override
  void dispose() {
    _intake.removeListener(_drainLinks);
    super.dispose();
  }

  Future<void> _drainLinks() async {
    // iOS cannot download in the app, so links are dropped there.
    if (!DownloadManager.supported) {
      _intake.pending.clear();
      return;
    }
    while (mounted && _intake.pending.isNotEmpty) {
      final link = _intake.pending.removeAt(0);
      await showAddDownloadSheet(context, magnet: link);
    }
  }

  // Same order for the bottom bar and the side rail.
  static const _pages = <Widget>[
    LibraryScreen(),
    WishlistScreen(),
    ScanScreen(),
    SettingsScreen(),
  ];

  static const _labels = ['Library', 'Wishlist', 'Scan', 'Settings'];
  static const _icons = [
    Icons.grid_view_rounded,
    Icons.bookmark_border_rounded,
    Icons.document_scanner_outlined,
    Icons.tune_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    // IndexedStack keeps each screen alive so scroll positions are not lost.
    final body = IndexedStack(index: _index, children: _pages);

    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 800;
      if (wide) {
        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (var i = 0; i < _labels.length; i++)
                    NavigationRailDestination(icon: Icon(_icons[i]), label: Text(_labels[i])),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ],
          ),
        );
      }
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: [
            for (var i = 0; i < _labels.length; i++)
              NavigationDestination(icon: Icon(_icons[i]), label: _labels[i]),
          ],
        ),
      );
    });
  }
}
