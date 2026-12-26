import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import 'app_state.dart';

/// One file in the playlist (enough to show and play it without the server listing).
class PlaylistEntry {
  const PlaylistEntry({required this.id, required this.name, required this.size});

  final int id;
  final String name;
  final int size;

  factory PlaylistEntry.of(Node node) => PlaylistEntry(id: node.id, name: node.name, size: node.size);

  factory PlaylistEntry.fromJson(Map<String, dynamic> j) =>
      PlaylistEntry(id: j['id'] as int, name: j['name'] as String, size: (j['size'] as num?)?.toInt() ?? 0);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'size': size};

  Node toNode() => Node(
    id: id,
    parentId: null,
    name: name,
    isDir: false,
    size: size,
    mimeType: null,
    kind: 'audio',
    updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );
}

/// What happens at the end of a file (and of the playlist).
enum Repeat {
  /// Stop after the last file.
  off,

  /// After the last file, start again from the first.
  all,

  /// Play the same file again.
  one,
}

/// One of the user's named audio playlists, with the file they were last on.
/// Kept on the device by [Playlists].
class Playlist extends ChangeNotifier {
  Playlist({
    required this.id,
    required String name,
    Repeat repeat = Repeat.off,
    Iterable<PlaylistEntry> entries = const [],
    int? current,
  }) : _name = name, // ignore: prefer_initializing_formals
       _repeat = repeat, // ignore: prefer_initializing_formals
       _currentId = current {
    _entries.addAll(entries);
  }

  final String id;
  String _name;
  Repeat _repeat;
  final _entries = <PlaylistEntry>[];
  int? _currentId;

  String get name => _name;
  Repeat get repeat => _repeat;
  List<PlaylistEntry> get entries => List.unmodifiable(_entries);
  bool get isEmpty => _entries.isEmpty;
  int get length => _entries.length;

  /// The file last played from the playlist (where "Play" continues from).
  PlaylistEntry? get current => _entries.where((e) => e.id == _currentId).firstOrNull ?? _entries.firstOrNull;
  int get currentIndex => current == null ? -1 : _entries.indexOf(current!);

  bool contains(int fileId) => _entries.any((e) => e.id == fileId);

  PlaylistEntry? after(int fileId) {
    final i = _entries.indexWhere((e) => e.id == fileId);
    return i >= 0 && i + 1 < _entries.length ? _entries[i + 1] : null;
  }

  PlaylistEntry? before(int fileId) {
    final i = _entries.indexWhere((e) => e.id == fileId);
    return i > 0 ? _entries[i - 1] : null;
  }

  /// Set by [Playlists]: saves all the playlists.
  Future<void> Function()? _save;

  Future<void> _changed() async {
    notifyListeners();
    await _save?.call();
  }

  /// Add audio [files] to the end, skipping ones already there. Returns how many were added.
  Future<int> add(Iterable<Node> files) async {
    var added = 0;
    for (final f in files) {
      if (f.isDir || f.kind != 'audio' || contains(f.id)) continue;
      _entries.add(PlaylistEntry.of(f));
      added++;
    }
    if (added > 0) await _changed();
    return added;
  }

  Future<void> setCurrent(int fileId) async {
    if (_currentId == fileId || !contains(fileId)) return;
    _currentId = fileId;
    await _changed();
  }

  Future<void> remove(int fileId) async {
    if (!contains(fileId)) return;
    _entries.removeWhere((e) => e.id == fileId);
    if (_currentId == fileId) _currentId = null;
    await _changed();
  }

  /// Move the entry at [from] so it ends up at index [to].
  Future<void> move(int from, int to) async {
    if (from == to) return;
    final entry = _entries.removeAt(from);
    _entries.insert(to.clamp(0, _entries.length), entry);
    await _changed();
  }

  /// Random order. The file you're on moves to the top, so playback carries on
  /// through the new order from there.
  Future<void> shuffle([Random? random]) async {
    final keep = current;
    _entries.shuffle(random);
    if (keep != null && _currentId != null) {
      _entries
        ..remove(keep)
        ..insert(0, keep);
    }
    await _changed();
  }

  Future<void> clear() async {
    _entries.clear();
    _currentId = null;
    await _changed();
  }

  Future<void> rename(String name) async {
    _name = name.trim();
    await _changed();
  }

  Future<void> setRepeat(Repeat repeat) async {
    _repeat = repeat;
    await _changed();
  }

  Map<String, dynamic> _toJson() => {
    'id': id,
    'name': _name,
    'repeat': _repeat.name,
    'entries': [for (final e in _entries) e.toJson()],
    'current': _currentId,
  };

  static Playlist _fromJson(Map<String, dynamic> j) => Playlist(
    id: j['id'] as String,
    name: j['name'] as String? ?? 'Playlist',
    repeat: Repeat.values.asNameMap()[j['repeat']] ?? Repeat.off,
    entries: [for (final e in j['entries'] as List? ?? const []) PlaylistEntry.fromJson(e as Map<String, dynamic>)],
    current: j['current'] as int?,
  );
}

/// All the user's playlists, kept on the device (per server and account), and
/// which one is playing (or was last played): the [active] one.
class Playlists extends ChangeNotifier {
  Playlists(this.storage, {required this.scope});

  final AppStorage storage;
  final String scope;

  final _lists = <Playlist>[];
  String? _activeId;

  String get _key => 'playlists:$scope';

  /// Where the single playlist of earlier versions was kept.
  String get _oldKey => 'playlist:$scope';

  /// In the order they were made.
  List<Playlist> get all => List.unmodifiable(_lists);
  bool get isEmpty => _lists.isEmpty;

  /// The playlist playing, or last played.
  Playlist? get active => byId(_activeId);

  Playlist? byId(String? id) => id == null ? null : _lists.where((p) => p.id == id).firstOrNull;

  /// The name of a playlist other than [except] that's called [name] (ignoring case), if any.
  bool nameTaken(String name, {Playlist? except}) =>
      _lists.any((p) => p != except && p.name.toLowerCase() == name.trim().toLowerCase());

  /// A name for a new playlist that isn't taken ("Playlist", "Playlist 2", ...).
  String suggestName() {
    if (!nameTaken('Playlist')) return 'Playlist';
    var n = 2;
    while (nameTaken('Playlist $n')) {
      n++;
    }
    return 'Playlist $n';
  }

  Future<void> load() async {
    final raw = await storage.read(_key);
    try {
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        for (final p in data['lists'] as List) {
          _adopt(Playlist._fromJson(p as Map<String, dynamic>));
        }
        _activeId = data['active'] as String?;
      } else {
        // The single playlist of earlier versions becomes one called "Playlist".
        final old = await storage.read(_oldKey);
        if (old != null) {
          final data = jsonDecode(old) as Map<String, dynamic>;
          final list = Playlist._fromJson({...data, 'id': _newId(), 'name': 'Playlist'});
          _adopt(list);
          _activeId = list.id;
          await _save();
          await storage.write(_oldKey, null);
        }
      }
    } catch (_) {
      // Unreadable: start again.
    }
    notifyListeners();
  }

  void _adopt(Playlist p) {
    p._save = _save;
    p.addListener(notifyListeners);
    _lists.add(p);
  }

  int _ids = 0;
  String _newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_ids++).toRadixString(36)}';

  Future<void> _save() => storage.write(
    _key,
    _lists.isEmpty
        ? null
        : jsonEncode({
            'active': _activeId,
            'lists': [for (final p in _lists) p._toJson()],
          }),
  );

  /// A new, empty playlist called [name].
  Future<Playlist> create(String name) async {
    final list = Playlist(id: _newId(), name: name.trim());
    _adopt(list);
    notifyListeners();
    await _save();
    return list;
  }

  /// Move the playlist at [from] so it ends up at index [to] (the order is kept).
  Future<void> move(int from, int to) async {
    if (from == to || from < 0 || from >= _lists.length) return;
    final list = _lists.removeAt(from);
    _lists.insert(to.clamp(0, _lists.length), list);
    notifyListeners();
    await _save();
  }

  /// Delete [list] (the files in it aren't touched).
  Future<void> delete(Playlist list) async {
    if (!_lists.remove(list)) return;
    list.removeListener(notifyListeners);
    if (_activeId == list.id) _activeId = null;
    notifyListeners();
    await _save();
  }

  /// [list] is the one playing.
  Future<void> setActive(Playlist? list) async {
    if (_activeId == list?.id) return;
    _activeId = list?.id;
    notifyListeners();
    await _save();
  }

  /// Take [fileId] out of every playlist (e.g. the file no longer exists).
  Future<void> removeFile(int fileId) => removeFiles([fileId]);

  /// Take the files [fileIds] out of every playlist (e.g. they were deleted).
  Future<void> removeFiles(Iterable<int> fileIds) async {
    for (final id in fileIds.toSet()) {
      for (final p in _lists) {
        await p.remove(id);
      }
    }
  }

  bool containsFile(int fileId) => _lists.any((p) => p.contains(fileId));
}
