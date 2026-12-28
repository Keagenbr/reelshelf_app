// App entry point.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:media_kit/media_kit.dart';

import 'services/download_service.dart';
import 'services/link_intake.dart';
import 'state/app_state.dart';
import 'state/auth_state.dart';
import 'ui/auth_screen.dart';
import 'ui/home_shell.dart';
import 'ui/theme.dart';
import 'ui/video_player_screen.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Windows and Linux do not ship SQLite, so use the FFI version there.
  if (Platform.isWindows || Platform.isLinux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // In-app video player (Windows only). If its native library cannot start, Play uses VLC instead.
  if (Platform.isWindows) {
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
        return const HomeShell();
    }
  }
}
