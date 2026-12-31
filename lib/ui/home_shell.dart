// The frame around the four main screens.
// Narrow windows (phones) get a bottom bar, wide windows (desktop) get a side rail.

import 'dart:ui';

import 'package:flutter/material.dart';
import 'app_icons.dart';
import 'package:provider/provider.dart';

import '../services/link_intake.dart';
import '../state/app_state.dart';
import '../state/download_manager.dart';
import 'changelog_ui.dart';
import 'update_ui.dart';
import 'add_download_sheet.dart';
import 'downloads_screen.dart';
import 'remote_downloads_screen.dart';
import 'library_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _drainLinks();
      // After an update, tell the person what changed (once per version).
      if (mounted) maybeShowWhatsNew(context);
    });
  }

  @override
  void dispose() {
    _intake.removeListener(_drainLinks);
    super.dispose();
  }

  Future<void> _drainLinks() async {
    // Systems that cannot download in the app drop the links.
    if (!DownloadManager.supported) {
      _intake.pending.clear();
      return;
    }
    while (mounted && _intake.pending.isNotEmpty) {
      final link = _intake.pending.removeAt(0);
      // Show the Downloads tab, then the sheet with the link filled in.
      setState(() => _index = _labels.indexOf('Downloads'));
      await showAddDownloadSheet(context, magnet: link);
    }
  }

  // Same order for the bottom bar and the side rail. Android downloads; computers show the
  // phone's download status in the same place.
  static final _pages = <Widget>[
    const LibraryScreen(),
    const WishlistScreen(),
    // On a computer build() swaps this for a copy that knows whether the tab is showing.
    DownloadManager.supported ? const DownloadsScreen() : const RemoteDownloadsScreen(active: false),
    const ScanScreen(),
    const SettingsScreen(),
  ];

  static final _labels = [
    'Library',
    'Wishlist',
    'Downloads',
    'Scan',
    'Settings',
  ];
  static final _icons = [
    AppIcons.library,
    AppIcons.bookmark,
    Icons.download_rounded,
    AppIcons.scan,
    AppIcons.settings,
  ];

  @override
  Widget build(BuildContext context) {
    // When the start-up check found a new version, show the "Update available" popup (once).
    final app = context.watch<AppState>();
    if (app.updatePromptPending && app.update != null) {
      app.updatePromptPending = false;
      final info = app.update!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showUpdateDialog(context, info);
      });
    }

    // IndexedStack keeps each screen alive so scroll positions are not lost.
    final downloadsTab = _labels.indexOf('Downloads');
    final body = IndexedStack(
      index: _index,
      children: [
        for (var i = 0; i < _pages.length; i++)
          i == downloadsTab && !DownloadManager.supported
              ? RemoteDownloadsScreen(active: _index == i)
              : _pages[i],
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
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
                      NavigationRailDestination(
                        icon: Icon(_icons[i]),
                        label: Text(_labels[i]),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ],
            ),
          );
        }
        // Phones: a floating glass pill over the content, the same bar the web app shows.
        return Scaffold(
          extendBody:
              false, // the pill sits below the content so nothing scrolls under it
          body: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 0),
              child: body,
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0x8C1E222C),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0x24FFFFFF)),
                    ),
                    child: Row(
                      children: [
                        for (var i = 0; i < _labels.length; i++)
                          Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () => setState(() => _index = i),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: _index == i
                                      ? const Color(0x29E5A93C)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _icons[i],
                                      size: 22,
                                      color: _index == i
                                          ? Palette.amber
                                          : Palette.muted,
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _labels[i],
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: _index == i
                                            ? Palette.amber
                                            : Palette.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
