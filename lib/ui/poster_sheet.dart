// "Change poster" sheet: the four ways to update a thumbnail.

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/tmdb_client.dart';
import '../services/poster_service.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// Opens the sheet for [target]. Returns when it closes, so the caller can reload its poster.
Future<void> showPosterSheet(BuildContext context, PosterTarget target) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => _PosterSheet(target: target, parentContext: context),
  );
}

class _PosterSheet extends StatelessWidget {
  const _PosterSheet({required this.target, required this.parentContext});

  final PosterTarget target;
  final BuildContext
  parentContext; // the screen below, used for snack bars after the sheet closes

  // Shows the result of an update as a snack bar: the error text, or a success message.
  void _report(String? error, String success) {
    ScaffoldMessenger.of(
      parentContext,
    ).showSnackBar(SnackBar(content: Text(error ?? success)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('Refresh from TMDB'),
            subtitle: const Text('Download the current poster again'),
            onTap: () async {
              Navigator.pop(context);
              _report(await app.refreshPoster(target), 'Poster refreshed');
            },
          ),
          ListTile(
            leading: const Icon(Icons.grid_view_rounded),
            title: const Text('Choose another from TMDB'),
            onTap: () async {
              Navigator.pop(context);
              await showModalBottomSheet<void>(
                context: parentContext,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => _ChoiceGrid(target: target, onResult: _report),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('Pick an image from this device'),
            onTap: () async {
              Navigator.pop(context);
              final result = await FilePicker.platform.pickFiles(
                type: FileType.image,
              );
              final path = result?.files.single.path;
              if (path != null)
                _report(
                  await app.pickPosterFile(target, path),
                  'Poster updated',
                );
            },
          ),
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: const Text('Reset to default'),
            onTap: () async {
              Navigator.pop(context);
              await app.resetPoster(target);
              _report(null, 'Poster reset');
            },
          ),
        ],
      ),
    );
  }
}

// A grid of the posters TMDB has for the title. Tap one to use it.
class _ChoiceGrid extends StatefulWidget {
  const _ChoiceGrid({required this.target, required this.onResult});

  final PosterTarget target;
  final void Function(String? error, String success) onResult;

  @override
  State<_ChoiceGrid> createState() => _ChoiceGridState();
}

class _ChoiceGridState extends State<_ChoiceGrid> {
  late final Future<List<String>> _choices;

  @override
  void initState() {
    super.initState();
    _choices = context.read<AppState>().posterChoices(widget.target);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: FutureBuilder<List<String>>(
        future: _choices,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return const Center(
              child: Text(
                'Could not reach TMDB. Try again when you are online.',
              ),
            );
          }
          final posters = snap.data ?? const <String>[];
          if (posters.isEmpty)
            return const Center(
              child: Text('TMDB has no other posters for this title.'),
            );
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 130,
              childAspectRatio: 2 / 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
            ),
            itemCount: posters.length,
            itemBuilder: (context, i) => InkWell(
              onTap: () async {
                Navigator.pop(context);
                widget.onResult(
                  await app.choosePoster(widget.target, posters[i]),
                  'Poster updated',
                );
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  TmdbClient.thumbUrl(posters[i]),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      Container(color: Palette.surface),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
