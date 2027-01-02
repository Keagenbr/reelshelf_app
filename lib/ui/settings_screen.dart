// Screen 5: folders, offline mode, TMDB key and the preferred player.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/auth_state.dart';
import '../services/crash_log.dart';
import 'changelog_ui.dart';
import 'crash_log_screen.dart';
import 'download_settings_screen.dart';
import 'profile_screen.dart';
import 'setup_screen.dart';
import 'update_ui.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _keyController = TextEditingController();
  final _introKeyController = TextEditingController(); // optional TheIntroDB key
  String? _introTest; // result of "Test connection"
  bool _introTesting = false;

  @override
  void initState() {
    super.initState();
    // Fill the API key box from saved settings.
    final app = context.read<AppState>();
    _keyController.text = app.settings.tmdbKey;
    _introKeyController.text = app.settings.introDbKey;
  }

  @override
  void dispose() {
    _keyController.dispose();
    _introKeyController.dispose();
    super.dispose();
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Palette.muted,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Settings',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700),
        ),

        // First-time steps in one place: server, TMDB key, folders, permissions.
        // Hidden once every step is done.
        if (!setupComplete(app: app, auth: context.watch<AuthState>()))
        Card(
          child: ListTile(
            leading: const Icon(Icons.checklist_rounded, color: Palette.amber),
            title: const Text('Setup checklist'),
            subtitle: const Text(
              'API key, folders, permissions and the player',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const SetupScreen())),
          ),
        ),

        _section('ACCOUNT'),
        Card(
          child: ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text('Profile and link sources'),
            subtitle: Text(
              'Signed in as ${context.watch<AuthState>().username}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const ProfileScreen())),
          ),
        ),

        // Shortcut to the download rules (Android only, where the Downloads tab exists).
        if (Platform.isAndroid) ...[
          _section('DOWNLOADS'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.download_rounded, color: Palette.amber),
              title: const Text('Download settings'),
              subtitle: Text(downloadSettingsSummary(s)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const DownloadSettingsScreen())),
            ),
          ),
        ],

        _section('VIDEO FOLDERS'),
        Card(
          child: Column(
            children: [
              for (final f in s.folders)
                ListTile(
                  title: Text(f, style: const TextStyle(fontSize: 14)),
                  trailing: IconButton(
                    tooltip: 'Remove folder',
                    icon: const Icon(Icons.close),
                    onPressed: () => app.removeFolder(f),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add, color: Palette.amber),
                title: const Text(
                  'Add folder',
                  style: TextStyle(
                    color: Palette.amber,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () async {
                  // Opens the system folder picker.
                  final path = await FilePicker.platform.getDirectoryPath();
                  if (path != null) app.addFolder(path);
                },
              ),
            ],
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Scan automatically when the app opens'),
          value: s.autoScan,
          onChanged: (v) => app.updateSettings((x) => x.autoScan = v),
        ),

        _section('DETAILS AND POSTERS'),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Look up titles on TMDB'),
                value: s.useTmdb,
                onChanged: (v) => app.updateSettings((x) => x.useTmdb = v),
              ),
              SwitchListTile(
                title: const Text('Offline mode'),
                subtitle: const Text(
                  'Cached details only, filename match on device',
                ),
                value: s.offlineMode,
                onChanged: (v) => app.updateSettings((x) => x.offlineMode = v),
              ),
              ListTile(
                title: const Text('Refresh all posters'),
                subtitle: Text(
                  app.postersRefreshing
                      ? 'Updating ${app.postersDone} of ${app.postersTotal}...'
                      : 'Download the current poster for every title. Posters you picked yourself stay.',
                ),
                trailing: app.postersRefreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                onTap: app.postersRefreshing ? null : app.refreshAllPosters,
              ),
              ListTile(
                title: const Text('Refresh cached data'),
                subtitle: Text(
                  app.cacheRefreshing
                      ? 'Looking up ${app.cacheDone} of ${app.cacheTotal}...'
                      : app.cacheRefreshMessage ??
                            'Forget all saved TMDB answers, look up unmatched titles again and update every poster. '
                                'Matches you confirmed or typed stay.',
                ),
                trailing: app.cacheRefreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cleaning_services_outlined),
                onTap: (app.cacheRefreshing || app.postersRefreshing)
                    ? null
                    : app.refreshCachedData,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: TextField(
                  controller: _keyController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'TMDB API key (v3)',
                    border: OutlineInputBorder(),
                  ),
                  // Save every change so nothing is lost when the user leaves the screen.
                  onChanged: (v) => s.tmdbKey = v,
                ),
              ),
            ],
          ),
        ),

        _section('SKIP INTRO AND CREDITS'),
        Card(
          child: Column(
            children: [
              // Timestamps come from TheIntroDB, a community database. Reading needs no account.
              SwitchListTile(
                title: const Text('Use TheIntroDB'),
                subtitle: const Text('Adds "Skip intro" and times the "Play next" card to the credits'),
                value: s.introDbEnabled,
                onChanged: (v) => app.updateSettings((x) => x.introDbEnabled = v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: TextField(
                  controller: _introKeyController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'TheIntroDB API key (optional)',
                    helperText: 'Not needed. A key from theintrodb.org allows more requests.',
                    border: OutlineInputBorder(),
                  ),
                  // Saved on every change, like the TMDB key.
                  onChanged: (v) => s.introDbKey = v,
                ),
              ),
              // Checks the connection (and the key) with one real request and says what came back.
              ListTile(
                leading: _introTesting
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.network_check_rounded),
                title: const Text('Test connection'),
                subtitle: _introTest == null ? null : Text(_introTest!),
                onTap: _introTesting
                    ? null
                    : () async {
                        setState(() {
                          _introTesting = true;
                          _introTest = null;
                        });
                        final r = await app.testIntroDb();
                        if (mounted) {
                          setState(() {
                            _introTesting = false;
                            _introTest = r.message;
                          });
                        }
                      },
              ),
            ],
          ),
        ),

        _section('APP'),
        Card(
          child: ListTile(
            leading: const Icon(Icons.system_update_alt_rounded),
            title: Text(
              app.update == null
                  ? 'Check for updates'
                  : (app.update!.available ? 'Update available: ${app.update!.latestVersion}' : 'You have the latest version (${app.update!.currentVersion})'),
            ),
            subtitle: Text(app.checkingUpdate
                ? 'Checking...'
                : ((app.update?.available ?? false) ? 'Update available' : 'No update available')),
            trailing: (app.update?.available ?? false)
                ? FilledButton(onPressed: () => showUpdateDialog(context, app.update!), child: const Text('Update'))
                : OutlinedButton(onPressed: app.checkingUpdate ? null : () => app.checkUpdate(manual: true), child: const Text('Check')),
          ),
        ),

        Card(
          child: ListTile(
            leading: const Icon(Icons.new_releases_outlined),
            title: const Text("What's new"),
            subtitle: const Text('Recent changes in Reelshelf'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showFullChangelog(context),
          ),
        ),

        // Problems the app recorded (also the reason it last closed by itself on Android).
        Card(
          child: ListenableBuilder(
            listenable: CrashLog.instance,
            builder: (context, _) {
              final n = CrashLog.instance.reports.length;
              return ListTile(
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('Crash reports'),
                subtitle: Text(n == 0 ? 'Nothing recorded' : '$n recorded'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CrashLogScreen())),
              );
            },
          ),
        ),

        _section('PLAYBACK'),
        Card(
          child: RadioGroup<String>(
            groupValue: s.player == 'ask'
                ? 'ask'
                : (s.player == 'inapp' && Platform.isWindows ? 'inapp' : 'system'),
            onChanged: (v) => app.updateSettings((x) => x.player = v ?? 'system'),
            child: Column(
              children: [
                // Windows only: play inside Reelshelf, with the default player as the fallback.
                if (Platform.isWindows)
                  const RadioListTile<String>(
                    value: 'inapp',
                    title: Text('Play in the app'),
                    subtitle: Text('Uses your default video player if a file cannot be played'),
                  ),
                // Any video player: whichever one the system opens videos with.
                const RadioListTile<String>(
                  value: 'system',
                  title: Text('Default video player'),
                  subtitle: Text('Opens files in the program your system uses for videos. Series open one file at a time.'),
                ),
                const RadioListTile<String>(
                  value: 'ask',
                  title: Text('Ask me which player each time'),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Autoplay next episode'),
                subtitle: const Text('When an episode ends, the next one starts by itself. Off: it opens paused.'),
                value: s.autoplayNext,
                onChanged: (v) => app.updateSettings((x) => x.autoplayNext = v),
              ),
              SwitchListTile(
                title: const Text('Autoplay when an episode opens'),
                subtitle: const Text('Off: it opens paused at its start or resume point.'),
                value: s.autoplayOpen,
                onChanged: (v) => app.updateSettings((x) => x.autoplayOpen = v),
              ),
            ],
          ),
        ),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Autoplay next episode'),
                subtitle: const Text('When an episode ends, the next one starts by itself. Off: it pauses just before the end and offers the next one.'),
                value: s.autoplayNext,
                onChanged: (v) => app.updateSettings((x) => x.autoplayNext = v),
              ),
              SwitchListTile(
                title: const Text('Autoplay when an episode opens'),
                subtitle: const Text('Off: it opens paused at its start or resume point.'),
                value: s.autoplayOpen,
                onChanged: (v) => app.updateSettings((x) => x.autoplayOpen = v),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
