// Download settings: Wi-Fi only, speed limits, default folder, seeding. All saved on this device only.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../state/app_state.dart';
import 'download_log_screen.dart';
import 'theme.dart';

// The choices on the speed sliders, in kilobytes per second. 0 means unlimited.
const _speedSteps = [0, 256, 512, 1024, 2048, 4096, 8192, 16384];

class DownloadSettingsScreen extends StatelessWidget {
  const DownloadSettingsScreen({super.key});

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

  // One slider that snaps to [_speedSteps]. [kb] is the current value, [onChanged] gets the new one.
  Widget _speedSlider(String label, int kb, void Function(int) onChanged) {
    final index = _speedSteps
        .indexOf(kb)
        .clamp(0, _speedSteps.length - 1)
        .toInt();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label),
              Text(
                formatLimit(_speedSteps[index]),
                style: const TextStyle(
                  color: Palette.amber,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          Slider(
            value: index.toDouble(),
            min: 0,
            max: (_speedSteps.length - 1).toDouble(),
            divisions: _speedSteps.length - 1,
            label: formatLimit(_speedSteps[index]),
            onChanged: (v) => onChanged(_speedSteps[v.round()]),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('Downloads')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _section('DATA USAGE'),
          Card(
            child: SwitchListTile(
              title: const Text('Only download on Wi-Fi'),
              subtitle: const Text(
                'Pauses on mobile data and resumes on Wi-Fi',
              ),
              value: s.dlWifiOnly,
              onChanged: (v) =>
                  app.updateDownloadSettings((x) => x.dlWifiOnly = v),
            ),
          ),

          _section('SPEED LIMITS'),
          Card(
            child: Column(
              children: [
                _speedSlider(
                  'Download limit',
                  s.dlDownKb,
                  (v) => app.updateDownloadSettings((x) => x.dlDownKb = v),
                ),
                _speedSlider(
                  'Upload limit',
                  s.dlUpKb,
                  (v) => app.updateDownloadSettings((x) => x.dlUpKb = v),
                ),
              ],
            ),
          ),

          _section('STORAGE'),
          Card(
            child: Column(
              children: [
                FutureBuilder<String>(
                  future: app.downloads.defaultFolder(),
                  builder: (context, snap) => ListTile(
                    title: const Text('Default download folder'),
                    subtitle: Text(snap.data ?? '...'),
                    trailing: TextButton(
                      child: const Text('Change'),
                      onPressed: () async {
                        final path = await FilePicker.platform
                            .getDirectoryPath();
                        if (path != null)
                          app.updateDownloadSettings((x) => x.dlFolder = path);
                      },
                    ),
                    // Long press goes back to the platform default.
                    onLongPress: () =>
                        app.updateDownloadSettings((x) => x.dlFolder = ''),
                  ),
                ),
                SwitchListTile(
                  title: const Text('Stop seeding when finished'),
                  subtitle: const Text('Saves upload data'),
                  value: s.dlStopSeeding,
                  onChanged: (v) =>
                      app.updateDownloadSettings((x) => x.dlStopSeeding = v),
                ),
              ],
            ),
          ),

          _section('HISTORY'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history_rounded),
              title: const Text('Download changelog'),
              subtitle: const Text('Started, finished, paused and failed downloads'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DownloadLogScreen())),
            ),
          ),

          _section('THIS DEVICE'),
          const Text(
            'Download progress, folders and limits are kept on this device only. Your wishlist still syncs.',
            style: TextStyle(height: 1.5, color: Color(0xFFC9CDD6)),
          ),
        ],
      ),
    );
  }
}
