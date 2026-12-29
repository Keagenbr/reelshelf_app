// "Crash reports": every problem the app recorded, with Copy and Send buttons.
// The reports live on this device. They are only sent to your server when you tap Send
// or turn on automatic sending below (and are signed in).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/crash_log.dart';
import '../state/auth_state.dart';
import 'theme.dart';

class CrashLogScreen extends StatelessWidget {
  const CrashLogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final log = CrashLog.instance;
    final auth = context.watch<AuthState>();
    // Rebuild whenever a report is added, sent or removed.
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final reports = log.reports;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Crash reports'),
            actions: [
              if (reports.isNotEmpty)
                IconButton(
                  tooltip: 'Copy all',
                  icon: const Icon(Icons.copy_all_rounded),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: reports.map((r) => r.toText()).join('\n\n-----\n\n')));
                    if (context.mounted) _toast(context, 'Copied ${reports.length} reports');
                  },
                ),
              if (reports.isNotEmpty)
                IconButton(
                  tooltip: 'Clear all',
                  icon: const Icon(Icons.delete_sweep_rounded),
                  onPressed: () => _confirmClear(context, log),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              // Opt-in switch: nothing is sent unless this is on or Send is tapped.
              Card(
                child: SwitchListTile(
                  secondary: const Icon(Icons.cloud_upload_outlined, color: Palette.amber),
                  title: const Text('Send crash reports automatically'),
                  subtitle: Text(auth.client == null
                      ? 'Sign in to your server to use this.'
                      : 'Reports go to your own server, where an admin can read them. Off by default.'),
                  value: log.autoSend,
                  onChanged: auth.client == null
                      ? null
                      : (v) {
                          log.autoSend = v;
                          // Turning it on sends what is already waiting.
                          if (v) log.sendPending(auth.client!);
                        },
                ),
              ),
              const SizedBox(height: 8),
              if (reports.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      'No crashes recorded.\nIf the app closes by itself, reopen it and the reason appears here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Palette.muted),
                    ),
                  ),
                ),
              for (final r in reports) _ReportCard(report: r),
            ],
          ),
        );
      },
    );
  }

  static void _toast(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  static Future<void> _confirmClear(BuildContext context, CrashLog log) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all crash reports?'),
        content: const Text('This only removes them from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
        ],
      ),
    );
    if (yes == true) log.clear();
  }
}

// One expandable report with its buttons.
class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});
  final CrashReport report;

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthState>();
    final when = DateTime.fromMillisecondsSinceEpoch(report.occurredAt).toLocal();
    final stamp = '${when.year}-${_two(when.month)}-${_two(when.day)} ${_two(when.hour)}:${_two(when.minute)}';
    return Card(
      child: ExpansionTile(
        leading: Icon(
          report.kind.toLowerCase().contains('native') ? Icons.memory_rounded : Icons.bug_report_outlined,
          color: Palette.amber,
        ),
        title: Text(report.kind),
        subtitle: Text('$stamp · v${report.appVersion}${report.sent ? ' · sent' : ''}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(report.device, style: const TextStyle(color: Palette.muted, fontSize: 12)),
          const SizedBox(height: 8),
          SelectableText(report.message),
          if (report.stack.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            // Long traces scroll inside their own box instead of stretching the page.
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(
                child: SelectableText(
                  report.stack,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: report.toText()));
                  if (context.mounted) CrashLogScreen._toast(context, 'Copied');
                },
              ),
              if (auth.client != null && !report.sent)
                FilledButton.icon(
                  icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                  label: const Text('Send'),
                  onPressed: () async {
                    final err = await CrashLog.instance.send(auth.client!, report);
                    if (context.mounted) CrashLogScreen._toast(context, err ?? 'Sent to your server');
                  },
                ),
              TextButton(
                onPressed: () => CrashLog.instance.remove(report),
                child: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}
