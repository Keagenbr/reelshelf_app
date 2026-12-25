// Setup checklist: everything the person has to do once, in order, with a button for each step.
// Opened from the top of Settings. Each row shows a tick when it is done.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/player_launcher.dart';
import '../state/app_state.dart';
import '../state/auth_state.dart';
import '../state/download_manager.dart';
import 'download_settings_screen.dart';
import 'profile_screen.dart';
import 'theme.dart';

/// What the checklist found. Computed again each time the screen opens or an action finishes.
class SetupStatus {
  SetupStatus({required this.vlc});
  final bool vlc;
}

Future<SetupStatus> checkSetup() async =>
    SetupStatus(vlc: await PlayerLauncher.vlcDetected());

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late Future<SetupStatus> _status = checkSetup();
  final _key = TextEditingController();

  @override
  void initState() {
    super.initState();
    _key.text = context.read<AppState>().settings.tmdbKey;
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _recheck() => setState(() => _status = checkSetup());

  Future<void> _open(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final auth = context.watch<AuthState>();
    final s = app.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('Setup checklist')),
      body: FutureBuilder<SetupStatus>(
        future: _status,
        builder: (context, snap) {
          final st = snap.data;
          if (st == null)
            return const Center(child: CircularProgressIndicator());

          // Each step: done flag, title, what to do, and an optional button.
          final steps = <_Step>[
            _Step(
              done: auth.status == AuthStatus.signedIn,
              title: 'Private server',
              detail: auth.status == AuthStatus.signedIn
                  ? 'Signed in as ${auth.username} on ${auth.serverUrl}'
                  : 'Sign in on the first screen. Your server address ends in .workers.dev.',
            ),
            _Step(
              done: s.tmdbKey.isNotEmpty,
              title: 'TMDB API key',
              detail:
                  '1. Create a free account at themoviedb.org.\n'
                  '2. Open Settings > API and request a key (choose "Developer", personal use).\n'
                  '3. Copy the value called "API Key" (the short one, not the long "Read Access Token").\n'
                  '4. Paste it below.',
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _key,
                    decoration: const InputDecoration(
                      labelText: 'TMDB API key (v3)',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => app.updateSettings((x) => x.tmdbKey = v),
                  ),
                  TextButton(
                    onPressed: () =>
                        _open('https://www.themoviedb.org/settings/api'),
                    child: const Text('Open the TMDB key page'),
                  ),
                ],
              ),
            ),
            _Step(
              done: s.folders.isNotEmpty,
              title: 'Video folders',
              detail: s.folders.isEmpty
                  ? 'Choose the folders where your movies and series are.'
                  : s.folders.join('\n'),
              action: 'Add folder',
              onAction: () async {
                final path = await FilePicker.platform.getDirectoryPath();
                if (path != null) app.addFolder(path);
              },
            ),
            _Step(
              done: st.vlc,
              title: 'VLC player',
              detail: st.vlc
                  ? 'VLC was found on this device.'
                  : 'Install VLC to play files. Without it the app asks which player to use each time.',
              action: 'Get VLC',
              onAction: st.vlc
                  ? null
                  : () => _open('https://www.videolan.org/vlc/'),
            ),
            _Step(
              done: app.profile.region.isNotEmpty,
              title: 'Country and link sites',
              detail:
                  'Country: ${app.profile.region}. It decides which streaming services Find online shows. '
                  'Add your own search sites in the same place.',
              action: 'Open profile',
              onAction: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ProfileScreen()),
                );
                _recheck();
              },
            ),
            if (DownloadManager.supported)
              _Step(
                done: true,
                title: 'Downloads',
                detail:
                    'Wi-Fi only is ${s.dlWifiOnly ? 'on' : 'off'}. Files save to the default download folder unless you choose another one.',
                action: 'Download settings',
                onAction: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const DownloadSettingsScreen(),
                    ),
                  );
                  _recheck();
                },
              ),
          ];

          final doneCount = steps.where((x) => x.done).length;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                '$doneCount of ${steps.length} done',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(
                value: doneCount / steps.length,
                color: Palette.teal,
                backgroundColor: Palette.border,
              ),
              const SizedBox(height: 16),
              for (final step in steps) step,
            ],
          );
        },
      ),
    );
  }
}

// One row of the checklist.
class _Step extends StatelessWidget {
  const _Step({
    required this.done,
    required this.title,
    required this.detail,
    this.action,
    this.onAction,
    this.body,
  });

  final bool done;
  final String title;
  final String detail;
  final String? action;
  final VoidCallback? onAction;
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // A tick or an empty circle, with a word too, so colour is not the only clue.
                Icon(
                  done ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: done ? Palette.teal : Palette.amber,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  done ? 'Done' : 'To do',
                  style: TextStyle(
                    fontSize: 12,
                    color: done ? Palette.teal : Palette.amber,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              detail,
              style: const TextStyle(
                fontSize: 13,
                height: 1.5,
                color: Color(0xFFC9CDD6),
              ),
            ),
            if (body != null) ...[const SizedBox(height: 8), body!],
            if (action != null && onAction != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton(
                  onPressed: onAction,
                  child: Text(action!),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
