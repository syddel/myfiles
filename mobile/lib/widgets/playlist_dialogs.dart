import 'package:material_ui/material_ui.dart';

import '../state/playlist.dart';
import '../util/format.dart';

/// Ask for a playlist name: not empty, and not the name of another playlist.
Future<String?> askPlaylistName(
  BuildContext context,
  Playlists playlists, {
  required String title,
  required String confirmLabel,
  String? initial,
  Playlist? renaming,
}) {
  final controller = TextEditingController(text: initial ?? playlists.suggestName());
  controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length);
  String? problem;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        void submit() {
          final name = controller.text.trim();
          if (name.isEmpty) {
            setState(() => problem = 'Enter a name');
          } else if (playlists.nameTaken(name, except: renaming)) {
            setState(() => problem = 'There\'s already a playlist called "$name"');
          } else {
            Navigator.pop(ctx, name);
          }
        }

        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: 'Name', errorText: problem),
            onChanged: (_) {
              if (problem != null) setState(() => problem = null);
            },
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: submit, child: Text(confirmLabel)),
          ],
        );
      },
    ),
  );
}

/// Make a new playlist, asking for its name. Returns it (null if cancelled).
Future<Playlist?> createPlaylist(BuildContext context, Playlists playlists) async {
  final name = await askPlaylistName(context, playlists, title: 'New playlist', confirmLabel: 'Create');
  if (name == null) return null;
  return playlists.create(name);
}

/// Pick the playlist to add files to, or make a new one. With no playlists
/// yet, goes straight to making one.
Future<Playlist?> choosePlaylist(BuildContext context, Playlists playlists) async {
  if (playlists.isEmpty) return createPlaylist(context, playlists);
  const newOne = Object();
  final choice = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Add to playlist', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
            ),
            for (final p in playlists.all)
              ListTile(
                leading: const Icon(Icons.queue_music),
                title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(plural(p.length, 'file')),
                onTap: () => Navigator.pop(ctx, p),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('New playlist…'),
              onTap: () => Navigator.pop(ctx, newOne),
            ),
          ],
        ),
      ),
    ),
  );
  if (choice is Playlist) return choice;
  if (choice == newOne && context.mounted) return createPlaylist(context, playlists);
  return null;
}
