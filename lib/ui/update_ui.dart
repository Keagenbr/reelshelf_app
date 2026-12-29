// The "Update available" banner (Library) and the update dialog (banner and Settings).

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/update_installer.dart';
import '../services/update_service.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// Shows what is new and installs it when the person taps Update now.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) {
  return showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _UpdateDialog(info: info));
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info});
  final UpdateInfo info;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _busy = false;
  double _progress = 0;
  String? _message;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? msg;
    try {
      msg = await UpdateInstaller.install(widget.info, (p) {
        if (mounted) setState(() => _progress = p);
      });
    } catch (error) {
      // Keep the dialog usable and show download or platform-installer errors.
      msg = 'Could not install the update: $error';
    }
    if (mounted) setState(() {
      _busy = false;
      _message = msg;
    });
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.info;
    return AlertDialog(
      title: Text('Version ${i.latestVersion} is available'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('You have ${i.currentVersion}.'),
          // What changed, from the GitHub release description (scrolls when long).
          if (i.notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text("What's new", style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: SingleChildScrollView(child: Text(i.notes, style: const TextStyle(fontSize: 13))),
            ),
          ],
          const SizedBox(height: 8),
          const Text('The app closes, installs the new version and opens again.', style: TextStyle(color: Palette.muted, fontSize: 12)),
          if (_busy) ...[const SizedBox(height: 12), LinearProgressIndicator(value: _progress > 0 ? _progress : null)],
          if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Later')),
        FilledButton(onPressed: _busy ? null : _go, child: const Text('Update now')),
      ],
    );
  }
}

/// A slim banner at the top of the Library when a newer version exists.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final info = app.update;
    if (info == null || !info.available || app.updateDismissed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Material(
        color: Palette.amber.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(children: [
            const Icon(Icons.system_update_alt_rounded, color: Palette.amber),
            const SizedBox(width: 10),
            Expanded(child: Text('Update available: version ${info.latestVersion}')),
            TextButton(onPressed: () => showUpdateDialog(context, info), child: const Text('Update')),
            IconButton(tooltip: 'Hide', icon: const Icon(Icons.close_rounded, size: 18), onPressed: app.dismissUpdate),
          ]),
        ),
      ),
    );
  }
}
