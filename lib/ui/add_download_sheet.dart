// "Add download" sheet: paste a magnet link or pick a .torrent file, choose where to save, start.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/torrent_link.dart';
import '../state/app_state.dart';
import 'find_online_sheet.dart';
import 'theme.dart';

/// Opens the sheet. Pass [wish] when it is opened from a title's info screen. Without it, the sheet
/// asks for a title (used when a magnet link is opened from a browser). [magnet] pre-fills the field.
Future<void> showAddDownloadSheet(
  BuildContext context, {
  WishlistEntry? wish,
  String? magnet,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AddDownloadSheet(wish: wish, initialMagnet: magnet),
  );
}

class _AddDownloadSheet extends StatefulWidget {
  const _AddDownloadSheet({this.wish, this.initialMagnet});
  final WishlistEntry? wish;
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

  // Reads a .torrent file and turns it into a magnet link in the text box.
  Future<void> _pickTorrent() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
    );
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

  // Search the user's saved sites for this title.
  void _searchOnline() {
    final name = widget.wish?.title ?? _title.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Type the title first, then search.');
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry =
        widget.wish ??
        WishlistEntry(
          uid: 'search-only',
          title: name,
          createdAt: now,
          updatedAt: now,
        ); // never saved
    showFindOnline(context, entry);
  }

  Future<void> _start() async {
    final app = context.read<AppState>();
    final magnet = _magnet.text.trim();
    if (!isMagnet(magnet)) {
      setState(
        () => _error =
            'Paste a magnet link (it starts with magnet:?) or pick a .torrent file.',
      );
      return;
    }
    if (widget.wish == null && _title.text.trim().isEmpty) {
      setState(() => _error = 'Give the title a name so it can be tracked.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.wish != null) {
        await app.startDownload(widget.wish!, magnet, folder: _folder);
      } else {
        await app.startDownloadForTitle(
          _title.text.trim(),
          null,
          magnet,
          folder: _folder,
        );
      }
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
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Add download',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            if (widget.wish == null) ...[
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
            ],
            // Opens the user's own saved sites (Profile > link sources) with the title filled in.
            // Copy the magnet link from the site, then paste it below.
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.travel_explore_rounded),
              label: const Text('Search for download'),
              onPressed: _searchOnline,
            ),
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 12),
              child: Text(
                'Opens your saved sites. Copy the magnet link there and paste it below.',
                style: TextStyle(fontSize: 12, color: Palette.muted),
              ),
            ),
            TextField(
              controller: _magnet,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Magnet link',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.insert_drive_file_outlined),
              label: const Text('Or pick a .torrent file'),
              onPressed: _pickTorrent,
            ),
            const SizedBox(height: 16),
            const Text(
              'SAVE TO',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Palette.muted,
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: Text(folder, style: const TextStyle(fontSize: 14)),
              subtitle: const Text(
                'This download only. Set the default in Settings.',
              ),
              trailing: TextButton(
                child: const Text('Change'),
                onPressed: () async {
                  final path = await FilePicker.platform.getDirectoryPath();
                  if (path != null) setState(() => _folder = path);
                },
              ),
            ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Colors.red.shade300)),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              icon: const Icon(Icons.download_rounded),
              label: Text(_busy ? 'Starting...' : 'Start download'),
              onPressed: _busy ? null : _start,
            ),
            const SizedBox(height: 8),
            const Center(
              child: Text(
                'Only download content you have the right to.',
                style: TextStyle(fontSize: 12, color: Palette.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
