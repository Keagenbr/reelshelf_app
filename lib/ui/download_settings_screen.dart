// Download settings (Android): which networks may be used, speed limits, schedule, queue size,
// how long finished downloads are shared, and the default folder.
//
// Layout follows the "Download settings" artboard in the design canvas: a summary card on top,
// then grouped cards. Every row is an icon, a title with a short explanation, and one control on
// the right. Lists of values open in a bottom sheet instead of a small drop-down.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../services/settings_store.dart';
import '../state/app_state.dart';
import 'theme.dart';

// Speed choices in KB/s; 0 is "no limit".
const _speeds = [0, 128, 256, 512, 1024, 2048, 5120, 10240];

String _speedLabel(int kb) => kb == 0 ? 'No limit' : (kb >= 1024 ? '${kb ~/ 1024} MB/s' : '$kb KB/s');

/// One line that sums up the settings, for example "Wi-Fi only · No speed limit · Anytime".
/// Shown on the summary card here and on the shortcut in the main Settings page.
String downloadSettingsSummary(SettingsStore s) {
  final net = s.dlWifiOnly ? (s.dlNamedOnly ? 'Chosen Wi-Fi only' : 'Wi-Fi only') : 'Any network';
  final speed = s.dlDownKb == 0 ? 'No speed limit' : 'Up to ${_speedLabel(s.dlDownKb)}';
  final when = s.dlScheduleOn ? '${formatMinutes(s.dlStartMin)}–${formatMinutes(s.dlEndMin)}' : 'Anytime';
  return '$net  ·  $speed  ·  $when';
}

class DownloadSettingsScreen extends StatelessWidget {
  const DownloadSettingsScreen({super.key});

  // ---- small building blocks -------------------------------------------------------------------

  // A section title with a small icon, for example "NETWORK".
  Widget _section(IconData icon, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 24, 6, 10),
    child: Row(children: [
      Icon(icon, size: 16, color: Palette.amber),
      const SizedBox(width: 8),
      Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: Palette.muted)),
    ]),
  );

  // A rounded group of rows with thin dividers between them.
  Widget _group(List<Widget> rows) {
    final children = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) children.add(const Divider(height: 1, indent: 68, color: Palette.border));
      children.add(rows[i]);
    }
    return Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Column(children: children));
  }

  // The tinted rounded square behind a row icon.
  Widget _iconBox(IconData icon) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(color: Palette.amber.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
    child: Icon(icon, size: 21, color: Palette.amber),
  );

  // One row: icon, title, optional explanation, and a control on the right. Tapping it runs [onTap].
  Widget _row({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            _iconBox(icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle, style: const TextStyle(fontSize: 12.5, height: 1.3, color: Palette.muted)),
                  ),
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing],
          ]),
        ),
      ),
    );
  }

  Widget _switchRow(IconData icon, String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    return _row(
      icon: icon,
      title: title,
      subtitle: subtitle,
      trailing: Switch(value: value, onChanged: onChanged),
      onTap: () => onChanged(!value),
    );
  }

  // A value shown as a small pill with a chevron, for rows that open a list.
  Widget _valuePill(String text) => Container(
    padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(20)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text(text, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      const Icon(Icons.expand_more_rounded, size: 18, color: Palette.muted),
    ]),
  );

  // A row that shows its current value and opens a bottom sheet with all the choices.
  Widget _pickRow<T>(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    required T value,
    required List<T> options,
    required String Function(T) label,
    required ValueChanged<T> onChanged,
  }) {
    return _row(
      icon: icon,
      title: title,
      subtitle: subtitle,
      trailing: _valuePill(label(value)),
      onTap: () async {
        final picked = await showModalBottomSheet<T>(
          context: context,
          showDragHandle: true,
          backgroundColor: Palette.surface,
          builder: (ctx) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final o in options)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                      title: Text(label(o), style: TextStyle(fontWeight: o == value ? FontWeight.w700 : FontWeight.w400)),
                      trailing: o == value ? const Icon(Icons.check_rounded, color: Palette.amber) : null,
                      onTap: () => Navigator.pop(ctx, o),
                    ),
                ]),
              ),
            ]),
          ),
        );
        if (picked != null) onChanged(picked);
      },
    );
  }

  // A small label above a speed row group: "Wi-Fi" or "Mobile data".
  Widget _subHeading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
    child: Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Palette.muted)),
  );

  // ---- actions ------------------------------------------------------------------------------------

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

  // ---- screen --------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = app.settings;
    void set(void Function(SettingsStore x) f) => app.updateDownloadSettings(f);

    return Scaffold(
      appBar: AppBar(title: const Text('Download settings', style: TextStyle(fontWeight: FontWeight.w700))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          // Summary card: the rules that are in force right now, in one line.
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Palette.amber.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Palette.amber.withValues(alpha: 0.35)),
            ),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: Palette.amber, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.download_rounded, color: Palette.bg),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Downloads right now', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(downloadSettingsSummary(s), style: const TextStyle(fontSize: 12.5, height: 1.35, color: Palette.muted)),
                ]),
              ),
            ]),
          ),

          // NETWORK
          _section(Icons.wifi_rounded, 'NETWORK'),
          _group([
            _switchRow(Icons.wifi_rounded, 'Wi-Fi only', 'Pause when the phone is on mobile data', s.dlWifiOnly,
                (v) => set((x) => x.dlWifiOnly = v)),
            _switchRow(
              Icons.router_outlined,
              'Only on chosen networks',
              s.dlNetworks.isEmpty ? 'Add at least one network below' : 'Other Wi-Fi networks pause downloads',
              s.dlNamedOnly,
              (v) => set((x) => x.dlNamedOnly = v),
            ),
            if (s.dlNamedOnly || s.dlNetworks.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (s.dlNetworks.isNotEmpty)
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      for (final n in s.dlNetworks)
                        InputChip(
                          avatar: const Icon(Icons.wifi_rounded, size: 16, color: Palette.amber),
                          label: Text(n),
                          onDeleted: () => set((x) => x.dlNetworks = [...x.dlNetworks]..remove(n)),
                        ),
                    ]),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add the Wi-Fi I am on now'),
                      onPressed: () => _addCurrentNetwork(context, app),
                    ),
                  ),
                ]),
              ),
          ]),

          // SPEED LIMITS
          _section(Icons.speed_rounded, 'SPEED LIMITS'),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _subHeading('ON WI-FI'),
              _pickRow<int>(context, icon: Icons.arrow_downward_rounded, title: 'Download', value: s.dlDownKb, options: _speeds,
                  label: _speedLabel, onChanged: (v) => set((x) => x.dlDownKb = v)),
              const Divider(height: 1, indent: 68, color: Palette.border),
              _pickRow<int>(context, icon: Icons.arrow_upward_rounded, title: 'Upload', value: s.dlUpKb, options: _speeds,
                  label: _speedLabel, onChanged: (v) => set((x) => x.dlUpKb = v)),
              const Divider(height: 1, color: Palette.border),
              _subHeading('ON MOBILE DATA'),
              _pickRow<int>(context, icon: Icons.arrow_downward_rounded, title: 'Download', value: s.dlMobDownKb, options: _speeds,
                  label: _speedLabel, onChanged: (v) => set((x) => x.dlMobDownKb = v)),
              const Divider(height: 1, indent: 68, color: Palette.border),
              _pickRow<int>(context, icon: Icons.arrow_upward_rounded, title: 'Upload', value: s.dlMobUpKb, options: _speeds,
                  label: _speedLabel, onChanged: (v) => set((x) => x.dlMobUpKb = v)),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Text('Mobile data limits only matter when Wi-Fi only is off.', style: TextStyle(fontSize: 12, color: Palette.muted)),
              ),
            ]),
          ),

          // STATUS ON OTHER DEVICES
          _section(Icons.sync_rounded, 'STATUS ON OTHER DEVICES'),
          _group([
            _switchRow(
              Icons.battery_saver_rounded,
              'Saver',
              'Update your other devices once a minute instead of every 10 seconds. Starting, pausing and finishing a download are still sent at once.',
              s.dlStatusSaver,
              (v) => set((x) => x.dlStatusSaver = v),
            ),
          ]),

          // SCHEDULE
          _section(Icons.schedule_rounded, 'SCHEDULE'),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              _switchRow(Icons.bedtime_outlined, 'Only download at certain times', 'For example overnight, when the line is free',
                  s.dlScheduleOn, (v) => set((x) => x.dlScheduleOn = v)),
              if (s.dlScheduleOn)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Row(children: [
                    Expanded(child: _timeTile(context, 'From', formatMinutes(s.dlStartMin), () => _pickTime(context, app, true))),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Icon(Icons.arrow_forward_rounded, size: 18, color: Palette.muted)),
                    Expanded(child: _timeTile(context, 'Until', formatMinutes(s.dlEndMin), () => _pickTime(context, app, false))),
                  ]),
                ),
            ]),
          ),

          // QUEUE
          _section(Icons.format_list_numbered_rounded, 'QUEUE'),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Downloads at the same time', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                const Text('The rest wait in line', style: TextStyle(fontSize: 12.5, color: Palette.muted)),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [for (final n in const [1, 2, 3, 4, 5]) ButtonSegment(value: n, label: Text('$n'))],
                    selected: {s.dlMaxActive},
                    onSelectionChanged: (v) => set((x) => x.dlMaxActive = v.first),
                  ),
                ),
              ]),
            ),
          ),

          // SHARING
          _section(Icons.share_outlined, 'SHARING AFTER A DOWNLOAD'),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                _choice(s.dlSeedMode == 'never', 'Stop right away', 'Saves upload data', () => set((x) => x.dlSeedMode = 'never')),
                _choice(s.dlSeedMode == 'ratio', 'Stop at a share ratio', 'Share back as much as you took', () => set((x) => x.dlSeedMode = 'ratio'),
                    extra: s.dlSeedMode == 'ratio'
                        ? _chips<double>(const [0.5, 1.0, 1.5, 2.0, 3.0], s.dlSeedRatio, (v) => '$v', (v) => set((x) => x.dlSeedRatio = v))
                        : null),
                _choice(s.dlSeedMode == 'time', 'Stop after some hours', 'Keep sharing for a set time', () => set((x) => x.dlSeedMode = 'time'),
                    extra: s.dlSeedMode == 'time'
                        ? _chips<int>(const [1, 6, 12, 24, 48, 72], s.dlSeedHours, (v) => '$v h', (v) => set((x) => x.dlSeedHours = v))
                        : null),
                _choice(s.dlSeedMode == 'forever', 'Keep sharing', 'Until you remove it from the list', () => set((x) => x.dlSeedMode = 'forever')),
              ]),
            ),
          ),

          // FOLDER
          _section(Icons.folder_outlined, 'FOLDER'),
          _group([
            _row(
              icon: Icons.folder_outlined,
              title: s.dlFolder.isEmpty ? 'First video folder' : s.dlFolder,
              subtitle: 'New downloads are saved here, and the library scans it.',
              trailing: TextButton(
                child: const Text('Change'),
                onPressed: () async {
                  final path = await FilePicker.platform.getDirectoryPath();
                  if (path != null) set((x) => x.dlFolder = path);
                },
              ),
            ),
          ]),
        ],
      ),
    );
  }

  // The tappable "From 23:00" / "Until 06:00" tiles.
  Widget _timeTile(BuildContext context, String label, String time, VoidCallback onTap) {
    return Material(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12, color: Palette.muted)),
            const SizedBox(height: 2),
            Text(time, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Palette.amber)),
          ]),
        ),
      ),
    );
  }

  // One selectable option card with a radio dot. [extra] is shown under it when it is selected.
  Widget _choice(bool selected, String title, String subtitle, VoidCallback onTap, {Widget? extra}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: selected ? Palette.amber.withValues(alpha: 0.10) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: selected ? Palette.amber : Palette.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: selected ? Palette.amber : Palette.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: const TextStyle(fontSize: 12.5, color: Palette.muted)),
                  ]),
                ),
              ]),
              if (extra != null) Padding(padding: const EdgeInsets.only(top: 12, left: 36), child: extra),
            ]),
          ),
        ),
      ),
    );
  }

  // A row of small choice chips (for the ratio and the hours).
  Widget _chips<T>(List<T> options, T value, String Function(T) label, ValueChanged<T> onChanged) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final o in options)
        ChoiceChip(label: Text(label(o)), selected: o == value, onSelected: (_) => onChanged(o)),
    ]);
  }
}
