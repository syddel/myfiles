import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../state/now_playing.dart';
import '../state/playlist.dart';
import '../util/format.dart';
import '../widgets/audio_player_view.dart' show formatTime;
import '../widgets/dialogs.dart';
import '../widgets/playlist_dialogs.dart';
import '../widgets/toast.dart';
import 'now_playing_screen.dart';

/// All the user's playlists: open one, make one, rename or delete one.
class PlaylistsScreen extends StatelessWidget {
  const PlaylistsScreen({super.key});

  static void open(BuildContext context, Playlist playlist) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlaylistScreen(playlist: playlist)));

  Future<void> _create(BuildContext context, Playlists playlists) async {
    final list = await createPlaylist(context, playlists);
    if (list != null && context.mounted) open(context, list);
  }

  @override
  Widget build(BuildContext context) {
    final playlists = context.watch<Playlists>();
    final player = context.watch<NowPlaying>();
    final theme = Theme.of(context);
    final lists = playlists.all;
    return Scaffold(
      appBar: AppBar(title: const Text('Playlists')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, playlists),
        icon: const Icon(Icons.add),
        label: const Text('New playlist'),
      ),
      body: lists.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.queue_music, size: 56),
                    SizedBox(height: 12),
                    Text('No playlists yet', textAlign: TextAlign.center),
                    SizedBox(height: 4),
                    Text(
                      'Make one with "New playlist", or use "Add to playlist" in an audio file\'s or folder\'s ⋮ menu.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : ReorderableListView(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 96),
              onReorderItem: playlists.move,
              children: [
                for (final (i, p) in lists.indexed)
                  ListTile(
                    key: ValueKey(p.id),
                    leading: Icon(
                      playlists.active == p && player.inPlaylist
                          ? (player.playing ? Icons.graphic_eq : Icons.pause)
                          : Icons.queue_music,
                      color: playlists.active == p && player.inPlaylist ? theme.colorScheme.primary : null,
                    ),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        plural(p.length, 'file'),
                        if (p.repeat == Repeat.all) 'repeat',
                        if (p.repeat == Repeat.one) 'repeat one',
                        if (playlists.active == p && player.inPlaylist) player.playing ? 'playing' : 'paused',
                      ].join(' · '),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PlaylistMenu(playlist: p),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
                        ),
                      ],
                    ),
                    onTap: () => open(context, p),
                  ),
              ],
            ),
    );
  }
}

/// Rename / delete a playlist.
class _PlaylistMenu extends StatelessWidget {
  const _PlaylistMenu({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Playlist actions',
      onSelected: (action) async {
        final playlists = context.read<Playlists>();
        if (action == 'rename') {
          final name = await askPlaylistName(
            context,
            playlists,
            title: 'Rename playlist',
            confirmLabel: 'Rename',
            initial: playlist.name,
            renaming: playlist,
          );
          if (name != null) await playlist.rename(name);
        } else if (action == 'delete') {
          final ok = await confirm(
            context,
            title: 'Delete "${playlist.name}"?',
            message: 'The playlist is deleted. The files in it aren\'t.',
            confirmLabel: 'Delete',
            destructive: true,
          );
          if (!ok) return;
          await playlists.delete(playlist);
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: 'rename',
          child: ListTile(
            leading: Icon(Icons.drive_file_rename_outline),
            title: Text('Rename'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          child: ListTile(
            leading: Icon(Icons.delete_outline),
            title: Text('Delete playlist'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
  }
}

/// What the repeat button does next, its icon and its label.
(Repeat, IconData, String) repeatButton(Repeat repeat) => switch (repeat) {
  Repeat.off => (Repeat.all, Icons.repeat, 'Repeat: off'),
  Repeat.all => (Repeat.one, Icons.repeat_on, 'Repeat: the whole playlist'),
  Repeat.one => (Repeat.off, Icons.repeat_one_on, 'Repeat: this file'),
};

const repeatMessages = {
  Repeat.off: 'Repeat off',
  Repeat.all: 'Repeating the playlist',
  Repeat.one: 'Repeating the same file',
};

/// One playlist: play, reorder (drag), shuffle, repeat, remove (swipe), clear,
/// rename and delete.
class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.playlist});

  final Playlist playlist;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  /// Saved positions, read once per file (refreshed when the playing file changes).
  final _saved = <int, Future<Duration?>>{};
  int? _savedFor;

  @override
  void initState() {
    super.initState();
    _removeMissing();
  }

  /// Opening a playlist removes the files in it that no longer exist
  /// (nothing happens if the server can't be reached).
  Future<void> _removeMissing() async {
    final api = context.read<AppState>().api;
    final playlists = context.read<Playlists>();
    final ids = [for (final e in widget.playlist.entries) e.id];
    if (api == null || ids.isEmpty) return;
    final Set<int> found;
    try {
      found = await api.existingFiles(ids);
    } on Object {
      return;
    }
    await playlists.removeFiles(ids.where((id) => !found.contains(id)));
  }

  /// Play the playlist (from [entry]) without opening the full player: the row
  /// is highlighted, and the mini player or "Now playing" opens the player.
  Future<void> _play(PlaylistEntry? entry) async {
    final app = context.read<AppState>();
    await app.nowPlaying!.playPlaylist(app.api!, list: widget.playlist, entry: entry);
  }

  void _openPlayer() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NowPlayingScreen()));

  Future<void> _startAllFromBeginning(Playlist playlist) async {
    // The file in the player (playing or paused) is left alone.
    final inPlayer = context.read<NowPlaying>().node;
    final keepsOne = inPlayer != null && playlist.contains(inPlayer.id);
    final ok = await confirm(
      context,
      title: 'Start all from the beginning?',
      message:
          'This forgets where you stopped in each of the ${plural(playlist.length, 'file')} in the playlist, '
          'so they all play from the start.'
          '${keepsOne ? ' The file that\'s playing isn\'t changed.' : ''}',
      confirmLabel: 'Start from the beginning',
    );
    if (!ok || !mounted) return;
    await context.read<NowPlaying>().forgetPositions(playlist.entries.map((e) => e.id));
    if (!mounted) return;
    setState(_saved.clear); // re-read the (now forgotten) positions
    showToast(
      context,
      keepsOne ? 'All other files will start from the beginning' : 'All files will start from the beginning',
      icon: Icons.restart_alt,
    );
  }

  Future<void> _clear(Playlist playlist) async {
    final ok = await confirm(
      context,
      title: 'Clear the playlist?',
      message:
          'This removes all ${plural(playlist.length, 'file')} from "${playlist.name}". '
          'The files themselves aren\'t deleted.',
      confirmLabel: 'Clear',
      destructive: true,
    );
    if (ok) await playlist.clear();
  }

  @override
  Widget build(BuildContext context) {
    final playlists = context.watch<Playlists>();
    final playlist = widget.playlist;
    final player = context.watch<NowPlaying>();
    final theme = Theme.of(context);
    final entries = playlist.entries;
    final current = playlist.current;
    // Playing from this playlist (the same file may be in others too).
    final playingThis = playlists.active == playlist && player.inPlaylist;
    // Played to the end: the button starts it again from the first file.
    final finished = playingThis && player.playlistFinished;
    final (nextRepeat, repeatIcon, repeatLabel) = repeatButton(playlist.repeat);
    if (_savedFor != player.node?.id) {
      _saved.clear();
      _savedFor = player.node?.id;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: repeatLabel,
            isSelected: playlist.repeat != Repeat.off,
            icon: Icon(repeatIcon),
            onPressed: () async {
              await playlist.setRepeat(nextRepeat);
              if (context.mounted) showToast(context, repeatMessages[nextRepeat]!, icon: repeatButton(nextRepeat).$2);
            },
          ),
          IconButton(
            tooltip: 'Shuffle',
            icon: const Icon(Icons.shuffle),
            onPressed: entries.length < 2
                ? null
                : () async {
                    await playlist.shuffle();
                    if (context.mounted) showToast(context, 'Shuffled', icon: Icons.shuffle);
                  },
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (action) async {
              switch (action) {
                case 'restart':
                  _startAllFromBeginning(playlist);
                case 'clear':
                  _clear(playlist);
                case 'rename':
                  final name = await askPlaylistName(
                    context,
                    playlists,
                    title: 'Rename playlist',
                    confirmLabel: 'Rename',
                    initial: playlist.name,
                    renaming: playlist,
                  );
                  if (name != null) await playlist.rename(name);
                case 'delete':
                  final navigator = Navigator.of(context);
                  final ok = await confirm(
                    context,
                    title: 'Delete "${playlist.name}"?',
                    message: 'The playlist is deleted. The files in it aren\'t.',
                    confirmLabel: 'Delete',
                    destructive: true,
                  );
                  if (!ok) return;
                  await playlists.delete(playlist);
                  navigator.pop();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'rename',
                child: ListTile(
                  leading: Icon(Icons.drive_file_rename_outline),
                  title: Text('Rename'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'restart',
                enabled: entries.isNotEmpty,
                child: const ListTile(
                  leading: Icon(Icons.restart_alt),
                  title: Text('Start all from the beginning'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'clear',
                enabled: entries.isNotEmpty,
                child: const ListTile(
                  leading: Icon(Icons.delete_sweep_outlined),
                  title: Text('Clear playlist'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(Icons.delete_outline),
                  title: Text('Delete playlist'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: entries.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: playingThis && !finished ? _openPlayer : () => _play(null),
              icon: Icon(playingThis && !finished ? Icons.graphic_eq : Icons.play_arrow),
              label: Text(
                finished
                    ? 'Play from the start'
                    : playingThis
                    ? 'Now playing'
                    : (current == entries.first ? 'Play' : 'Continue'),
              ),
            ),
      body: entries.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.queue_music, size: 56),
                    SizedBox(height: 12),
                    Text('This playlist is empty', textAlign: TextAlign.center),
                    SizedBox(height: 4),
                    Text(
                      'Add audio files with "Add to playlist" in a file\'s or folder\'s ⋮ menu.',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            )
          : ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: entries.length,
              onReorderItem: playlist.move,
              itemBuilder: (context, i) {
                final e = entries[i];
                final isPlaying = playingThis && player.node?.id == e.id;
                final isCurrent = current?.id == e.id;
                final saved = _saved.putIfAbsent(e.id, () => player.savedPosition(e.id));
                return Dismissible(
                  key: ValueKey(e.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: theme.colorScheme.errorContainer,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 24),
                    child: Icon(Icons.remove_circle_outline, color: theme.colorScheme.onErrorContainer),
                  ),
                  onDismissed: (_) {
                    playlist.remove(e.id);
                    // The row is gone by now, so use the screen's context.
                    showToast(this.context, 'Removed "${e.name}" from the playlist', icon: Icons.playlist_remove);
                  },
                  child: ListTile(
                    selected: isCurrent,
                    leading: SizedBox(
                      width: 32,
                      child: Center(
                        child: isPlaying
                            ? Icon(player.playing ? Icons.graphic_eq : Icons.pause, color: theme.colorScheme.primary)
                            : Text('${i + 1}', style: theme.textTheme.titleSmall),
                      ),
                    ),
                    title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: isPlaying
                        ? Text('${player.playing ? 'Playing' : 'Paused'} · ${formatTime(player.position)}')
                        : FutureBuilder<Duration?>(
                            future: saved,
                            builder: (_, snap) => Text(
                              snap.data != null ? 'Continue from ${formatTime(snap.data!)}' : formatSize(e.size),
                            ),
                          ),
                    trailing: ReorderableDragStartListener(
                      index: i,
                      child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
                    ),
                    onTap: () => _play(e),
                  ),
                );
              },
            ),
    );
  }
}
