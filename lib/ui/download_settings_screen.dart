// Download settings (Android): which networks may be used, speed limits, schedule, queue size,
// how long finished downloads are shared, and the default folder.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../services/settings_store.dart';
import '../state/app_state.dart';
import 'theme.dart';

class DownloadSettingsScreen extends StatelessWidget {
  const DownloadSettingsScreen({super.key});

  // Speed choices in KB/s; 0 is "no limit".
  static const _speeds = [0, 128, 256, 512, 1024, 2048, 5120, 10240];

  static String _speedLabel(int kb) => kb == 0 ? 'No limit' : (kb >= 1024 ? '${kb ~/ 1024} MB/s' : '$kb KB/s');

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
    child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.muted)),
  );

  // A row with a label and a drop-down list of values.
  Widget _pick<T>(String title, T value, List<T> options, String Function(T) label, ValueChanged<T> onChanged) {
    return ListTile(
      title: Text(title),
      trailing: DropdownButton<T>(
        value: options.contains(value) ? value : options.first,
        underline: const SizedBox.shrink(),
        items: [for (final o in options) DropdownMenuItem(value: o, child: Text(label(o)))],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  Future<void> _pickTime(BuildContext context, AppState app, bool start) async {
    final s = app.settings;
    final now = start ? s.dlStartMin : s.dlEndMin;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: now ~/ 60, minute: now % 60));
    if (t == null) return;
    app.updateDownloadSettings((x) => start ? x.dlStartMin = t.hour * 60 + t.minute : x.dlEndMin = t.hour * 60 + t.minute);
  }

  // Reads the name of the current Wi-Fi (this needs the location permission on Android) and saves it.
  Future<void> _addCurrentNetwork(BuildContext context, AppState app) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await Permission.locationWhenInUse.request().isGranted) {
      messenger.showSnackBar(const SnackBar(content: Text('Android only gives out the Wi-Fi name when location access is allowed.')));
      return;
    }
    final name = await app.downloads.currentWifiName();
    if (name == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Connect to the Wi-Fi first (and turn on location).')));
      return;
    }
    final list = [...app.settings.dlNetworks];
    if (!list.contains(name)) list.add(name);
    app.updateDownloadSettings((x) => x.dlNetworks = list);
    messenger.showSnackBar(SnackBar(content: Text('Added "$name"')));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    void set(void Function(SettingsStore x) f) => app.updateDownloadSettings(f);

    return Scaffold(
      appBar: AppBar(title: const Text('Download settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          _section('NETWORK'),
          Card(
            child: Column(children: [
              SwitchListTile(
                title: const Text('Wi-Fi only'),
                subtitle: const Text('Pause when the phone is on mobile data'),
                value: s.dlWifiOnly,
                onChanged: (v) => set((x) => x.dlWifiOnly = v),
              ),
              SwitchListTile(
                title: const Text('Only on chosen Wi-Fi networks'),
                subtitle: Text(s.dlNetworks.isEmpty ? 'Add at least one network below' : 'Other Wi-Fi networks pause downloads'),
                value: s.dlNamedOnly,
                onChanged: (v) => set((x) => x.dlNamedOnly = v),
              ),
              if (s.dlNamedOnly || s.dlNetworks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Wrap(spacing: 8, children: [
                      for (final n in s.dlNetworks)
                        InputChip(
                          label: Text(n),
                          onDeleted: () => set((x) => x.dlNetworks = [...x.dlNetworks]..remove(n)),
                        ),
                    ]),
                    TextButton.icon(
                      icon: const Icon(Icons.wifi_rounded),
                      label: const Text('Add the Wi-Fi I am on now'),
                      onPressed: () => _addCurrentNetwork(context, app),
                    ),
                  ]),
                ),
            ]),
          ),

          _section('SPEED LIMITS'),
          Card(
            child: Column(children: [
              _pick('Wi-Fi: download', s.dlDownKb, _speeds, _speedLabel, (v) => set((x) => x.dlDownKb = v)),
              _pick('Wi-Fi: upload', s.dlUpKb, _speeds, _speedLabel, (v) => set((x) => x.dlUpKb = v)),
              _pick('Mobile data: download', s.dlMobDownKb, _speeds, _speedLabel, (v) => set((x) => x.dlMobDownKb = v)),
              _pick('Mobile data: upload', s.dlMobUpKb, _speeds, _speedLabel, (v) => set((x) => x.dlMobUpKb = v)),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text('Mobile data limits only matter when Wi-Fi only is off.', style: TextStyle(fontSize: 12, color: Palette.muted)),
              ),
            ]),
          ),

          _section('SCHEDULE'),
          Card(
            child: Column(children: [
              SwitchListTile(
                title: const Text('Only download at certain times'),
                subtitle: const Text('For example overnight, when the line is free'),
                value: s.dlScheduleOn,
                onChanged: (v) => set((x) => x.dlScheduleOn = v),
              ),
              if (s.dlScheduleOn) ...[
                ListTile(
                  title: const Text('From'),
                  trailing: OutlinedButton(onPressed: () => _pickTime(context, app, true), child: Text(formatMinutes(s.dlStartMin))),
                ),
                ListTile(
                  title: const Text('Until'),
                  trailing: OutlinedButton(onPressed: () => _pickTime(context, app, false), child: Text(formatMinutes(s.dlEndMin))),
                ),
              ],
            ]),
          ),

          _section('QUEUE'),
          Card(
            child: _pick('Downloads at the same time', s.dlMaxActive, const [1, 2, 3, 4, 5], (v) => '$v', (v) => set((x) => x.dlMaxActive = v)),
          ),

          _section('SHARING AFTER A DOWNLOAD'),
          Card(
            child: RadioGroup<String>(
              groupValue: s.dlSeedMode,
              onChanged: (v) => set((x) => x.dlSeedMode = v ?? 'never'),
              child: Column(children: [
                const RadioListTile<String>(value: 'never', title: Text('Stop right away')),
                const RadioListTile<String>(value: 'ratio', title: Text('Stop at a share ratio')),
                if (s.dlSeedMode == 'ratio')
                  _pick('Ratio', s.dlSeedRatio, const [0.5, 1.0, 1.5, 2.0, 3.0], (v) => '$v', (v) => set((x) => x.dlSeedRatio = v)),
                const RadioListTile<String>(value: 'time', title: Text('Stop after some hours')),
                if (s.dlSeedMode == 'time')
                  _pick('Hours', s.dlSeedHours, const [1, 6, 12, 24, 48, 72], (v) => '$v h', (v) => set((x) => x.dlSeedHours = v)),
                const RadioListTile<String>(value: 'forever', title: Text('Keep sharing'), subtitle: Text('Until you remove it from the list')),
              ]),
            ),
          ),

          _section('FOLDER'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(s.dlFolder.isEmpty ? 'First video folder' : s.dlFolder),
              subtitle: const Text('Where new downloads are saved. The folder is scanned for the library.'),
              trailing: TextButton(
                child: const Text('Change'),
                onPressed: () async {
                  final path = await FilePicker.platform.getDirectoryPath();
                  if (path != null) set((x) => x.dlFolder = path);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
