// The Downloads tab on a computer: what your phone is downloading, view only.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/download_models.dart';
import '../core/remote_downloads.dart';
import '../state/app_state.dart';
import 'download_status.dart';
import 'theme.dart';

class RemoteDownloadsScreen extends StatefulWidget {
  const RemoteDownloadsScreen({super.key, required this.active});

  /// True while this tab is on screen. The server is only asked then.
  final bool active;

  @override
  State<RemoteDownloadsScreen> createState() => _RemoteDownloadsScreenState();
}

class _RemoteDownloadsScreenState extends State<RemoteDownloadsScreen> {
  Timer? _timer;
  List<RemoteDownloads>? _devices;
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(RemoteDownloadsScreen old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _watch();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // Starts or stops the 10 second refresh with the tab.
  void _watch() {
    _timer?.cancel();
    if (!widget.active) return;
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _refresh());
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final devices = await context.read<AppState>().loadRemoteDownloads();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e'); // keep showing the last list
    }
  }

  String _age(Duration d) {
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }

  String _line(DownloadRecord r, bool stale) {
    if (r.finished) return 'Finished';
    if (r.status == DownloadStatus.error) return 'Failed';
    if (stale && r.downloading) return 'Last seen at ${(r.progress * 100).round()}%';
    return downloadStatusLine(r);
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Downloads', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
        const Text('What your phone is downloading', style: TextStyle(color: Palette.muted, fontSize: 13)),
        const SizedBox(height: 16),
        if (_error != null) Text(_error!, style: const TextStyle(color: Palette.amber)),
        if (!_loaded && _error == null)
          const Center(child: CircularProgressIndicator())
        else if (_loaded && devices == null)
          const Text('Sign in (and turn offline mode off) to see your phone\'s downloads.', style: TextStyle(color: Palette.muted))
        else if (devices != null && devices.isEmpty)
          const Text('Nothing is downloading on your phone.', style: TextStyle(color: Palette.muted)),
        for (final d in devices ?? const <RemoteDownloads>[]) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: Text(
              '${d.deviceName}  ·  updated ${_age(d.age)}${d.stale ? '  ·  phone not reporting' : ''}',
              style: TextStyle(fontSize: 13, color: d.stale ? Palette.amber : Palette.muted),
            ),
          ),
          for (final r in d.records) _card(r, d.stale),
        ],
      ],
    );
  }

  Widget _card(DownloadRecord r, bool stale) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (!r.finished && r.status != DownloadStatus.error) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                // A quiet phone or a paused download gets a still bar.
                value: r.indeterminate && !stale ? null : r.progress,
                minHeight: 5,
                color: Palette.sky,
                backgroundColor: Palette.border,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(_line(r, stale), style: const TextStyle(fontSize: 12, color: Palette.muted)),
        ],
      ),
    ),
  );
}
