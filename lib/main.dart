// App entry point.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:media_kit/media_kit.dart';

import 'services/crash_log.dart';
import 'services/download_service.dart';
import 'services/link_intake.dart';
import 'state/app_state.dart';
import 'state/auth_state.dart';
import 'ui/auth_screen.dart';
import 'ui/home_shell.dart';
import 'ui/mini_player.dart';
import 'ui/theme.dart';
import 'ui/video_player_screen.dart';

// Android also hands the opened magnet: link to Flutter's page router, which has no page by that name and
// crashed ("Null check operator used on a null value"). This app has no named pages, and magnet links are
// handled by LinkIntake, so route information is simply swallowed here. Registered before the app's own
// observer, so it gets the message first.
class _SwallowRouteInfo with WidgetsBindingObserver {
  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async => true;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.addObserver(_SwallowRouteInfo());

  // Start the crash log first, so even start-up problems are recorded.
  await CrashLog.instance.init();

  // Windows and Linux do not ship SQLite, so use the FFI version there.
  if (Platform.isWindows || Platform.isLinux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // In-app video player (Windows and Android beta). If its native library cannot start, Play uses the default player instead.
  if (Platform.isWindows || Platform.isAndroid) {
    try {
      MediaKit.ensureInitialized();
      inAppPlayerReady = true;
    } catch (_) {
      inAppPlayerReady = false;
    }
  }

  // Android: the notification service channel, and magnet: links that open the app.
  final intake = LinkIntake();
  if (Platform.isAndroid) {
    DownloadService.openPort();
    await intake.start();
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: intake),
        // Who is signed in. Restores a saved login straight away.
        ChangeNotifierProvider(create: (_) => AuthState()..init()),
        // The library and sync logic. It follows the login: when the signed-in client
        // changes, AppState starts a sync (login) or wipes account data (sign-out).
        ChangeNotifierProxyProvider<AuthState, AppState>(
          create: (_) => AppState()..init(),
          update: (_, auth, app) => app!..setApi(auth.client),
        ),
      ],
      child: const ReelshelfApp(),
    ),
  );
}

class ReelshelfApp extends StatelessWidget {
  const ReelshelfApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Reelshelf',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      navigatorKey: rootNavigatorKey, // lets the mini-player open the full player
      builder: withMiniPlayer, // draws the floating mini-player above every screen
      home: const AuthGate(),
    );
  }
}

/// Shows the login screen until the user is signed in, and the app afterwards.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final status = context.watch<AuthState>().status;
    switch (status) {
      case AuthStatus.loading:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case AuthStatus.signedOut:
        // Signed out while a details page was open (for example the session expired):
        // close those pages so the login screen is what the user sees.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
        });
        return const AuthScreen();
      case AuthStatus.signedIn:
        // Wait until the app's settings and database have loaded. Without this, the tabs were built too
        // early and threw "LateInitializationError" (seen in the crash log on every start).
        final app = context.watch<AppState>();
        if (app.initError != null) return _StartupError(app: app); // explain instead of spinning forever
        if (!app.ready) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        return const HomeShell();
    }
  }
}

/// Shown when the library database or settings could not be opened at start-up.
class _StartupError extends StatelessWidget {
  const _StartupError({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Reelshelf could not start', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                const Text('The library database could not be opened. The details were saved to the crash log.'),
                const SizedBox(height: 12),
                SelectableText(app.initError ?? '', style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 16),
                FilledButton(onPressed: app.init, child: const Text('Try again')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
