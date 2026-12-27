// App entry point.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'state/app_state.dart';
import 'ui/home_shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Windows and Linux do not ship SQLite, so use the FFI version there.
  if (Platform.isWindows || Platform.isLinux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // The library lives on this device only: no login and no server.
  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState()..init(),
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
      home: const HomeShell(),
    );
  }
}
