// "Add download" sheet: paste a magnet link or pick a .torrent file, choose where to save, start.
// It also opens by itself when a magnet: link is opened from a browser or another app.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/torrent_link.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// Opens the sheet. [magnet] pre-fills the link (used when a link arrives from outside the app).
Future<void> showAddDownloadSheet(BuildContext context, {String? magnet}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AddDownloadSheet(initialMagnet: magnet),
  );
}

class _AddDownloadSheet extends StatefulWidget {
  const _AddDownloadSheet({this.initialMagnet});
  final String? initialMagnet;

  @override
  State<_AddDownloadSheet> createState() => _AddDownloadSheetState();
}

class _AddDownloadSheetState extends State<_AddDownloadSheet> {
  final _magnet = TextEditingController();
  final _title = TextEditingController();
  String? _folder; // null = use the default folder
  String? _defaultFolder;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final m = widget.initialMagnet;
    if (m != null) {
      _magnet.text = m;
      _title.text = magnetName(m) ?? '';
    }
    context.read<AppState>().downloads.defaultFolder().then((f) {
      if (mounted) setState(() => _defaultFolder = f);
    });
  }

  @override
  void dispose() {
    _magnet.dispose();
    _title.dispose();
    super.dispose();
  }

  // Fills the box from the clipboard when it holds a magnet link.
  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!isMagnet(text)) {
      setState(() => _error = 'The clipboard does not hold a magnet link.');
      return;
    }
    setState(() {
      _magnet.text = text;
      _error = null;
      if (_title.text.isEmpty) _title.text = magnetName(text) ?? '';
    });
  }

  // Reads a .torrent file and turns it into a magnet link in the text box.
  Future<void> _pickTorrent() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    final file = result?.files.single;
    if (file == null || file.path == null) return;
    try {
      final Uint8List bytes = await File(file.path!).readAsBytes();
      final magnet = magnetFromTorrentBytes(bytes);
      setState(() {
        _magnet.text = magnet;
        _error = null;
        if (_title.text.isEmpty) _title.text = magnetName(magnet) ?? '';
      });
    } on TorrentFormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _start() async {
    final app = context.read<AppState>();
    final magnet = _magnet.text.trim();
    if (!isMagnet(magnet)) {
      setState(() => _error = 'Paste a magnet link (it starts with magnet:?) or pick a .torrent file.');
      return;
    }
    final title = _title.text.trim().isEmpty ? (magnetName(magnet) ?? 'Download') : _title.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await app.startDownload(title, magnet, folder: _folder);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final folder = _folder ?? _defaultFolder ?? '...';
    return Padding(
      // Lifts the sheet above the keyboard.
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Add download', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            TextField(
              controller: _magnet,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Magnet link',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(tooltip: 'Paste', icon: const Icon(Icons.content_paste_rounded), onPressed: _paste),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.insert_drive_file_outlined),
              label: const Text('Or pick a .torrent file'),
              onPressed: _pickTorrent,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Name (optional)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            const Text('SAVE TO', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.muted)),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(folder, style: const TextStyle(fontSize: 14)),
              subtitle: const Text('This download only. The finished file is added to your library automatically.'),
              trailing: TextButton(
                child: const Text('Change'),
                onPressed: () async {
                  final path = await FilePicker.platform.getDirectoryPath();
                  if (path != null) setState(() => _folder = path);
                },
              ),
            ),
            if (_error != null) Text(_error!, style: TextStyle(color: Colors.red.shade300)),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              icon: const Icon(Icons.download_rounded),
              label: Text(_busy ? 'Starting...' : 'Start download'),
              onPressed: _busy ? null : _start,
            ),
            const SizedBox(height: 8),
            const Center(
              child: Text('Only download content you have the right to.', style: TextStyle(fontSize: 12, color: Palette.muted)),
            ),
          ],
        ),
      ),
    );
  }
}
