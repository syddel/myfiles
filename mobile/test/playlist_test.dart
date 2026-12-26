import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:myfiles_mobile/api/api_client.dart';
import 'package:myfiles_mobile/api/models.dart';
import 'package:myfiles_mobile/main.dart';
import 'package:myfiles_mobile/state/app_state.dart';
import 'package:myfiles_mobile/state/now_playing.dart';
import 'package:myfiles_mobile/state/playlist.dart';

import 'fake_audio.dart';
import 'fake_server.dart';

Map<String, dynamic> _file(int id, String name, String kind, {int parent = 1}) => {
  'id': id,
  'parent_id': parent,
  'name': name,
  'is_dir': false,
  'size': 1000000,
  'mime_type': null,
  'kind': kind,
  'updated_at': '2026-11-01T10:00:00',
};

Node _audio(int id) => Node.fromJson(_file(id, 'ep$id.mp3', 'audio'));

void main() {
  late MemoryStorage storage;
  late FakeAudioBackend audio;

  setUp(() {
    storage = MemoryStorage();
    audio = FakeAudioBackend();
  });

  group('Playlists', () {
    late Playlists playlists;
    setUp(() => playlists = Playlists(storage, scope: 's|1'));

    test('playlists can be reordered, and the order is kept', () async {
      for (final name in ['A', 'B', 'C']) {
        await playlists.create(name);
      }
      await playlists.move(0, 2);
      expect([for (final p in playlists.all) p.name], ['B', 'C', 'A']);
      final again = Playlists(storage, scope: 's|1');
      await again.load();
      expect([for (final p in again.all) p.name], ['B', 'C', 'A']);
    });

    test('removeFiles takes files out of every playlist', () async {
      final a = await playlists.create('A');
      final b = await playlists.create('B');
      await a.add([_audio(1), _audio(2), _audio(3)]);
      await b.add([_audio(3), _audio(4)]);
      await playlists.removeFiles([3, 1, 99]);
      expect([for (final e in a.entries) e.id], [2]);
      expect([for (final e in b.entries) e.id], [4]);
      expect(playlists.containsFile(3), isFalse);
    });

    List<int> ids(Playlist p) => [for (final e in p.entries) e.id];

    test('several named playlists, kept between launches', () async {
      final podcasts = await playlists.create('Podcasts');
      final music = await playlists.create('  Music ');
      final text = Node.fromJson(_file(5, 'notes.txt', 'text'));
      expect(await podcasts.add([_audio(1), _audio(2), text, _audio(1)]), 2);
      expect(await music.add([_audio(2), _audio(3)]), 2); // a file can be in several
      await podcasts.setCurrent(2);
      await music.setRepeat(Repeat.all);
      await playlists.setActive(music);

      final again = Playlists(storage, scope: 's|1');
      await again.load();
      expect([for (final p in again.all) p.name], ['Podcasts', 'Music']);
      expect(ids(again.all[0]), [1, 2]);
      expect(again.all[0].current!.id, 2);
      expect(again.all[1].repeat, Repeat.all);
      expect(again.active!.name, 'Music');

      // Another account has its own.
      final other = Playlists(storage, scope: 's|2');
      await other.load();
      expect(other.isEmpty, isTrue);
    });

    test('rename and delete', () async {
      final a = await playlists.create('A');
      final b = await playlists.create('B');
      await playlists.setActive(b);
      await a.rename('Road trip');
      expect(playlists.nameTaken('road TRIP'), isTrue);
      expect(playlists.nameTaken('Road trip', except: a), isFalse);
      await playlists.delete(b);
      expect([for (final p in playlists.all) p.name], ['Road trip']);
      expect(playlists.active, isNull);
      await playlists.delete(a);
      expect(storage.values.containsKey('playlists:s|1'), isFalse);
    });

    test('suggested names for new playlists', () async {
      expect(playlists.suggestName(), 'Playlist');
      await playlists.create('Playlist');
      await playlists.create('Playlist 2');
      expect(playlists.suggestName(), 'Playlist 3');
    });

    test('the single playlist of earlier versions becomes one called "Playlist"', () async {
      storage.values['playlist:s|1'] = jsonEncode({
        'entries': [
          {'id': 1, 'name': 'ep1.mp3', 'size': 10},
          {'id': 2, 'name': 'ep2.mp3', 'size': 20},
        ],
        'current': 2,
      });
      await playlists.load();
      expect(playlists.all, hasLength(1));
      final list = playlists.all.single;
      expect(list.name, 'Playlist');
      expect(ids(list), [1, 2]);
      expect(list.current!.id, 2);
      expect(playlists.active, list); // carries on where it was
      expect(storage.values.containsKey('playlist:s|1'), isFalse);
      expect(storage.values.containsKey('playlists:s|1'), isTrue);
    });

    test('remove, clear, move and shuffle (the current file goes to the top)', () async {
      final list = await playlists.create('Mix');
      await list.add([_audio(3), _audio(4), _audio(5)]);
      await list.remove(4);
      expect(ids(list), [3, 5]);
      await list.clear();
      expect(list.isEmpty, isTrue);

      await list.add([for (var i = 1; i <= 6; i++) _audio(i)]);
      await list.move(0, 3);
      expect(ids(list), [2, 3, 4, 1, 5, 6]);
      await list.move(5, 0);
      expect(ids(list), [6, 2, 3, 4, 1, 5]);
      await list.setCurrent(4);
      await list.shuffle(Random(1));
      expect(ids(list).first, 4);
      expect(ids(list).toSet(), {1, 2, 3, 4, 5, 6});
      expect(list.current!.id, 4);
    });

    test('a file can be taken out of every playlist', () async {
      final a = await playlists.create('A');
      final b = await playlists.create('B');
      await a.add([_audio(1), _audio(2)]);
      await b.add([_audio(2), _audio(3)]);
      await playlists.removeFile(2);
      expect(ids(a), [1]);
      expect(ids(b), [3]);
    });
  });

  group('playing a playlist', () {
    late NowPlaying player;
    final api = FakeServer().client(Uri.parse('https://files.test/'), 'tok');

    setUp(() async {
      player = NowPlaying(audio, storage, scope: 's|1');
      final list = await player.playlists.create('Mix');
      await player.playlists.setActive(list);
      await list.add([_audio(1), _audio(2), _audio(3)]);
    });
    tearDown(() => player.dispose());

    test('plays on to the next file, and stops after the last', () async {
      await player.playPlaylist(api);
      expect(player.node!.id, 1);
      audio.advanceTo(const Duration(minutes: 10)); // end of file 1
      await pumpEventQueue();
      expect(player.node!.id, 2);
      expect(audio.playing, isTrue);
      expect(player.playlist.current!.id, 2);

      await player.playFile(api, _audio(3));
      audio.advanceTo(const Duration(minutes: 10));
      await pumpEventQueue();
      expect(player.node!.id, 3); // last one: stays there
      expect(audio.playing, isFalse);
    });

    test('after a file finishes, the next one loads once and plays (no skipping ahead)', () async {
      audio.realisticOpen = true;
      await player.playPlaylist(api);
      await pumpEventQueue();
      expect(player.node!.id, 1);
      audio.advanceTo(const Duration(minutes: 10)); // file 1 finishes
      await pumpEventQueue();
      expect(audio.log.where((l) => l.startsWith('open')), ['open ep1.mp3 at 0s', 'open ep2.mp3 at 0s']);
      expect(player.node!.id, 2);
      expect(player.error, isNull);
      expect(audio.playing, isTrue);

      // And again from 2 to 3.
      audio.advanceTo(const Duration(minutes: 10));
      await pumpEventQueue();
      expect(audio.opens, 3);
      expect(player.node!.id, 3);
      expect(audio.playing, isTrue);
    });

    test('skipping ahead mid-file doesn\'t save the old file\'s position for the new one', () async {
      audio.realisticOpen = true;
      await player.playPlaylist(api);
      await pumpEventQueue();
      audio.advanceTo(const Duration(minutes: 4));
      audio.loadGate = Completer<void>();
      final skip = player.next();
      await pumpEventQueue();
      expect(player.node!.id, 2); // switched; file 2 still loading, the player still says 4:00
      await player.pause(); // a save while it loads
      audio.loadGate!.complete();
      await skip;
      await pumpEventQueue();
      expect(storage.values['audio_pos:s|1:1'], '240000'); // file 1 keeps its place
      expect(storage.values.containsKey('audio_pos:s|1:2'), isFalse);
    });

    test('continues the playlist at the file and position you were at', () async {
      await player.playPlaylist(api);
      await player.next();
      audio.advanceTo(const Duration(minutes: 4));
      await player.pause();
      await player.stop();

      // Next launch.
      final later = NowPlaying(audio, storage, scope: 's|1');
      await later.playlists.load();
      await later.playPlaylist(api);
      expect(later.node!.id, 2);
      expect(audio.log.last, 'play');
      expect(audio.log, contains('open ep2.mp3 at 240s'));
      later.dispose();
    });

    test('next and previous (previous restarts a file that\'s been playing a while)', () async {
      await player.playPlaylist(api, entry: player.playlist.entries[1]);
      expect(audio.hasPrevious && audio.hasNext, isTrue);
      await player.next();
      expect(player.node!.id, 3);
      expect(audio.hasNext, isFalse);

      audio.advanceTo(const Duration(seconds: 30));
      await player.previous();
      expect(player.node!.id, 3);
      expect(audio.position, Duration.zero);
      await player.previous();
      expect(player.node!.id, 2);
    });

    test('the notification\'s next / previous buttons work', () async {
      await player.playPlaylist(api);
      audio.pressNext();
      await pumpEventQueue();
      expect(player.node!.id, 2);
      audio.pressPrevious();
      await pumpEventQueue();
      expect(player.node!.id, 1);
    });

    test('the car stereo sees the whole playlist and which file is playing', () async {
      await player.playPlaylist(api, entry: player.playlist.entries[1]);
      expect(audio.tracks.map((t) => t.title), ['ep1.mp3', 'ep2.mp3', 'ep3.mp3']);
      expect(audio.tracks.map((t) => t.id), ['1', '2', '3']);
      expect(audio.index, 1);
      await player.next();
      expect(audio.index, 2);

      await player.playlist.move(2, 0); // reordered: the list follows
      expect(audio.tracks.first.title, 'ep3.mp3');
      expect(audio.index, 0);
    });

    test('picking a track on the car stereo plays it', () async {
      await player.playPlaylist(api);
      audio.pickTrack(2);
      await pumpEventQueue();
      expect(player.node!.id, 3);
      expect(audio.playing, isTrue);
      audio.pickTrack(7); // not there (the list changed meanwhile): ignored
      await pumpEventQueue();
      expect(player.node!.id, 3);
    });

    test('previous on the first file goes back to its start', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(seconds: 3));
      audio.pressPrevious();
      await pumpEventQueue();
      expect(player.node!.id, 1);
      expect(audio.position, Duration.zero);
    });

    test('a file outside the playlist shares no playlist', () async {
      await player.playFile(api, _audio(9));
      expect(audio.tracks, isEmpty);
      expect(audio.index, isNull);
      expect(audio.hasPrevious, isFalse);
    });

    test('start all from the beginning forgets every saved position except the file playing', () async {
      storage.values['audio_pos:s|1:1'] = '100000';
      storage.values['audio_pos:s|1:3'] = '200000';
      storage.values['audio_pos:s|1:9'] = '300000'; // not in the playlist: kept
      await player.playPlaylist(api, entry: player.playlist.entries[2]);
      expect(audio.position, const Duration(seconds: 200));

      await player.forgetPositions(player.playlist.entries.map((e) => e.id));
      expect(storage.values.containsKey('audio_pos:s|1:1'), isFalse);
      expect(storage.values['audio_pos:s|1:3'], isNotNull); // the file playing: left alone
      expect(storage.values['audio_pos:s|1:9'], '300000');
      expect(audio.position, const Duration(seconds: 200)); // not rewound
      expect(audio.playing, isTrue);

      // Paused, it's still left alone.
      await player.pause();
      await player.forgetPositions(player.playlist.entries.map((e) => e.id));
      expect(storage.values['audio_pos:s|1:3'], isNotNull);
      expect(audio.position, const Duration(seconds: 200));
    });

    test('a file that isn\'t in the playlist doesn\'t move on', () async {
      await player.playFile(api, _audio(9));
      expect(player.inPlaylist, isFalse);
      expect(audio.hasNext, isFalse);
      audio.advanceTo(const Duration(minutes: 10));
      await pumpEventQueue();
      expect(player.node!.id, 9);
    });

    test('clearing the playlist keeps the current file playing, without moving on', () async {
      await player.playPlaylist(api);
      await player.playlist.clear();
      expect(player.node!.id, 1);
      expect(audio.playing, isTrue);
      expect(audio.hasNext, isFalse);
    });
  });

  group('repeat, and files that no longer exist', () {
    late NowPlaying player;
    late Playlist list;
    late FakeServer server;
    late ApiClient api;

    setUp(() async {
      server = FakeServer()..signedIn = true;
      api = server.client(Uri.parse('https://files.test/'), 'tok');
      player = NowPlaying(audio, storage, scope: 's|1', retryDelays: const [Duration(seconds: 30)]);
      list = await player.playlists.create('Mix');
      await list.add([_audio(1), _audio(2), _audio(3)]);
    });
    tearDown(() => player.dispose());

    Future<void> finish() async {
      audio.advanceTo(const Duration(minutes: 10));
      await pumpEventQueue();
    }

    test('repeat the playlist: after the last file, the first', () async {
      await list.setRepeat(Repeat.all);
      await player.playPlaylist(api, list: list, entry: list.entries[2]);
      expect(player.nextInPlaylist!.id, 1);
      await finish();
      expect(player.node!.id, 1);
      expect(audio.playing, isTrue);
      // Previous from the first file (just started): the last one.
      await player.previous();
      expect(player.node!.id, 3);
    });

    test('repeat one: the same file again', () async {
      await list.setRepeat(Repeat.one);
      await player.playPlaylist(api, list: list, entry: list.entries[1]);
      await finish();
      expect(player.node!.id, 2);
      expect(audio.playing, isTrue);
      expect(audio.position, Duration.zero);
      expect(audio.opens, 1); // not reloaded
      await player.next(); // next still goes to the next one
      expect(player.node!.id, 3);
    });

    test('repeat off: stops after the last file', () async {
      await player.playPlaylist(api, list: list, entry: list.entries[2]);
      expect(player.nextInPlaylist, isNull);
      await finish();
      expect(player.node!.id, 3);
      expect(audio.playing, isFalse);
    });

    test('after the playlist has played to the end, play starts it again from the first file', () async {
      await player.playPlaylist(api, list: list, entry: list.entries[2]);
      await finish();
      expect(player.node!.id, 3);
      expect(player.playlistFinished, isTrue);
      await player.playPlaylist(api, list: list); // the playlist screen's button
      expect(player.node!.id, 1);
      expect(audio.playing, isTrue);
      expect(audio.log, contains('open ep1.mp3 at 0s'));
      expect(player.playlistFinished, isFalse);

      // The player's own play button (mini player, notification) too.
      await player.playPlaylist(api, list: list, entry: list.entries[2]);
      await finish();
      await player.play();
      expect(player.node!.id, 1);
      expect(audio.playing, isTrue);
    });

    test('a file played to the end outside the playlist just plays again', () async {
      await player.playFile(api, _audio(9));
      await finish();
      expect(player.playlistFinished, isFalse);
      await player.play();
      expect(player.node!.id, 9);
      expect(audio.position, Duration.zero);
    });

    test('playing a playlist makes it the active one; each has its own order and repeat', () async {
      final other = await player.playlists.create('Other');
      await other.add([_audio(3), _audio(1)]);
      await player.playPlaylist(api, list: other);
      expect(player.playlists.active, other);
      expect(player.node!.id, 3);
      expect(player.nextInPlaylist!.id, 1);
      await player.playPlaylist(api, list: list, entry: list.entries[2]);
      expect(player.playlists.active, list);
      expect(player.nextInPlaylist, isNull);
    });

    test('deleting the playlist that\'s playing: the file plays on, on its own', () async {
      await player.playPlaylist(api, list: list);
      await player.playlists.delete(list);
      expect(player.node!.id, 1);
      expect(player.inPlaylist, isFalse);
      expect(audio.hasNext, isFalse);
      await finish();
      expect(player.node!.id, 1);
    });

    test('a file that no longer exists is taken out, and the playlist carries on', () async {
      final other = await player.playlists.create('Other');
      await other.add([_audio(2)]);
      server.missing.add(2);
      audio.unplayable.add('ep2.mp3');
      await player.playPlaylist(api, list: list);
      await finish(); // on to file 2, which is gone
      await pumpEventQueue();
      expect(player.node!.id, 3);
      expect(audio.playing, isTrue);
      expect([for (final e in list.entries) e.id], [1, 3]);
      expect(other.isEmpty, isTrue); // gone from every playlist
      expect(player.error, isNull);
    });

    test('choosing a file that no longer exists: taken out, and the player says why', () async {
      server.missing.add(2);
      audio.unplayable.add('ep2.mp3');
      await player.playPlaylist(api, list: list, entry: list.entries[1]);
      await pumpEventQueue();
      expect(player.node!.id, 2);
      expect(player.error, NowPlaying.missingMessage);
      expect([for (final e in list.entries) e.id], [1, 3]);
    });

    test('a file that fails but still exists stays in the playlist', () async {
      audio.unplayable.add('ep2.mp3');
      await player.playPlaylist(api, list: list, entry: list.entries[1]);
      await pumpEventQueue();
      expect(player.error, startsWith('This file can\'t be played'));
      expect(list.length, 3);
    });
  });

  group('when playback breaks off (e.g. the network drops with the screen off)', () {
    late NowPlaying player;
    final server = FakeServer()..signedIn = true;
    final api = server.client(Uri.parse('https://files.test/'), 'tok');
    const quick = [Duration(milliseconds: 1), Duration(milliseconds: 1), Duration(milliseconds: 1)];
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

    setUp(() async {
      player = NowPlaying(audio, storage, scope: 's|1', retryDelays: quick);
      final list = await player.playlists.create('Mix');
      await player.playlists.setActive(list);
      await list.add([_audio(1), _audio(2)]);
    });
    tearDown(() => player.dispose());

    test('reconnects and carries on from the same place', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      player.notifyListeners(); // (a tick)
      await settle();
      storage.values['audio_pos:s|1:1'] = '180000';
      audio.interrupt();
      expect(player.reconnecting, isTrue);
      expect(player.loading, isTrue);
      await settle();
      expect(audio.retryOpens, ['ep1.mp3 at 180s']);
      expect(audio.log.last, 'play');
      expect(player.reconnecting, isFalse);
      expect(player.error, isNull);
      expect(audio.playing, isTrue);
      expect(storage.values['audio_pos:s|1:1'], '180000'); // not overwritten while it was down
    });

    test('keeps trying while the server can\'t be reached, then plays on', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await settle();
      audio.failReopens = 2;
      audio.interrupt();
      await settle();
      expect(audio.retryOpens, List.filled(3, 'ep1.mp3 at 180s'));
      expect(audio.playing, isTrue);
      expect(player.error, isNull);
    });

    test('gives up after the last try, and says why', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await settle();
      audio.failReopens = 99;
      audio.interrupt();
      await settle();
      expect(audio.retryOpens, hasLength(quick.length));
      expect(audio.log.last, 'give up: ${NowPlaying.connectionLostMessage}');
      expect(player.error, startsWith(NowPlaying.connectionLostMessage));
      expect(player.node!.id, 1); // doesn't skip ahead in the playlist
    });

    test('an interruption doesn\'t count as finishing the file', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await settle();
      audio.failReopens = 99;
      audio.interrupt();
      await settle();
      expect(audio.log.any((l) => l.contains('ep2')), isFalse); // never moved on to ep2
    });

    test('when the playlist moves on and the next file fails to load, it keeps trying', () async {
      await player.playPlaylist(api);
      audio.failReopens = 2; // the next file can't be loaded at first ("Source error")
      audio.advanceTo(const Duration(minutes: 10)); // ep1 finishes
      await settle();
      expect(player.node!.id, 2);
      expect(audio.retryOpens, List.filled(3, 'ep2.mp3 at 0s'));
      expect(player.error, isNull);
      expect(audio.playing, isTrue);
    });

    test('the notification\'s next button also keeps trying', () async {
      await player.playPlaylist(api);
      audio.failReopens = 1;
      audio.pressNext();
      await settle();
      expect(player.node!.id, 2);
      expect(audio.retryOpens, hasLength(2));
      expect(audio.playing, isTrue);
    });

    test('a file you choose that can\'t be played says so at once, with what the server says', () async {
      audio.failWith = 'This file can\'t be played (Source error)';
      await player.playFile(api, _audio(2));
      expect(audio.retryOpens, isEmpty);
      await settle();
      expect(player.error, startsWith('This file can\'t be played (Source error)\n'));
      expect(player.error, contains('The server is sending the file normally'));
    });

    test('a session the server no longer accepts shows up in the message', () async {
      final signedOut = FakeServer().client(Uri.parse('https://files.test/'), 'tok');
      audio.failWith = 'This file can\'t be played (Source error)';
      await player.playFile(signedOut, _audio(2));
      await settle();
      expect(player.error, contains('The server answered 401'));
    });

    test('giving up also says what the server says', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await settle();
      audio.failReopens = 99;
      audio.interrupt();
      await settle();
      expect(player.error, startsWith(NowPlaying.connectionLostMessage));
      expect(player.error, contains('The server is sending the file normally'));
    });

    test('a long pause releases the background service; play loads it again where it was', () async {
      player.dispose();
      player = NowPlaying(audio, storage, scope: 's|1', pauseRelease: const Duration(milliseconds: 20));
      await player.playlists.load();
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await player.pause();
      await settle();
      expect(audio.log.last, 'stop'); // service released
      expect(player.node!.id, 1); // still the current file (mini player stays)
      await player.play();
      expect(audio.log, contains('open ep1.mp3 at 180s'));
      expect(audio.playing, isTrue);
    });

    test('a short pause keeps the background service', () async {
      player.dispose();
      player = NowPlaying(audio, storage, scope: 's|1', pauseRelease: const Duration(seconds: 30));
      await player.playlists.load();
      await player.playPlaylist(api);
      await player.pause();
      await settle();
      await player.play();
      expect(audio.log, isNot(contains('stop')));
      expect(audio.log.where((l) => l.startsWith('open')), hasLength(1));
    });

    test('off screen, the position isn\'t redrawn twice a second', () async {
      await player.playPlaylist(api);
      var updates = 0;
      player.addListener(() => updates++);
      player.setVisible(false);
      for (var i = 1; i <= 4; i++) {
        audio.position = Duration(seconds: i); // moves on without other events
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      expect(updates, 0);
      player.setVisible(true);
      expect(updates, 1); // shown at once when back on screen
      audio.position = const Duration(seconds: 9);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(updates, greaterThan(1));
    });

    test('pausing while reconnecting stops trying; play loads it again where it was', () async {
      player.dispose();
      player = NowPlaying(audio, storage, scope: 's|1', retryDelays: const [Duration(seconds: 30)]);
      await player.playlists.load();
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await settle();
      audio.interrupt();
      await player.pause();
      await settle();
      expect(player.reconnecting, isFalse);
      expect(audio.log.last, 'give up');
      await player.play();
      expect(audio.log, contains('open ep1.mp3 at 180s'));
      expect(audio.playing, isTrue);
    });

    test('after it plays on, a later drop gets the full set of tries again', () async {
      await player.playPlaylist(api);
      audio.advanceTo(const Duration(minutes: 3));
      await settle();
      audio.failReopens = 2;
      audio.interrupt();
      await settle();
      audio.advanceTo(const Duration(minutes: 5)); // played on well past it
      await settle();
      audio.failReopens = 2;
      audio.interrupt();
      await settle();
      expect(player.error, isNull);
      expect(audio.playing, isTrue);
      expect(audio.log.last, 'play');
    });
  });

  group('in the app', () {
    late FakeServer server;

    Future<AppState> launch(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      server = FakeServer()..signedIn = true;
      server.nodes[10] = {..._file(10, 'Podcasts', 'folder'), 'is_dir': true};
      server.nodes[11] = _file(11, 'b-episode.mp3', 'audio', parent: 10);
      server.nodes[12] = _file(12, 'a-episode.mp3', 'audio', parent: 10);
      server.nodes[13] = _file(13, 'cover.jpg', 'image', parent: 10);
      server.nodes[14] = _file(14, 'song.mp3', 'audio');
      storage.values.addAll({'server': 'https://files.test/', 'session': 'tok'});
      final app = AppState(storage, makeClient: server.client, audio: audio);
      await tester.pumpWidget(MyFilesApp(state: app));
      await tester.runAsync(app.start);
      await tester.pumpAndSettle();
      return app;
    }

    Future<void> menu(WidgetTester tester, String name, String action) async {
      await tester.tap(find.descendant(of: find.widgetWithText(ListTile, name), matching: find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    List<String> playlistNames(AppState app, [String? name]) {
      final playlists = app.nowPlaying!.playlists;
      final list = name == null
          ? playlists.active ?? playlists.all.last
          : playlists.all.firstWhere((p) => p.name == name);
      return [for (final e in list.entries) e.name];
    }

    Future<void> createNamed(WidgetTester tester, [String? name]) async {
      expect(find.widgetWithText(AlertDialog, 'New playlist'), findsOneWidget);
      if (name != null) await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
    }

    Future<void> closeToast(WidgetTester tester, String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    testWidgets('add to playlist: the first time makes one, then you pick (or make) one', (tester) async {
      final app = await launch(tester);
      await menu(tester, 'Podcasts', 'Add its audio to playlist');
      await createNamed(tester); // suggested name: "Playlist"
      expect(playlistNames(app, 'Playlist'), ['a-episode.mp3', 'b-episode.mp3']); // audio only, by name
      await closeToast(tester, 'Added 2 files to "Playlist"');

      await menu(tester, 'song.mp3', 'Add to playlist');
      expect(find.text('Add to playlist'), findsOneWidget); // the picker
      await tester.tap(find.text('Playlist'));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Playlist'), ['a-episode.mp3', 'b-episode.mp3', 'song.mp3']);
      await closeToast(tester, 'Added 1 file to "Playlist"');

      // A new one from the picker; names must differ.
      await menu(tester, 'song.mp3', 'Add to playlist');
      await tester.tap(find.text('New playlist…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'playlist');
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect(find.text('There\'s already a playlist called "playlist"'), findsOneWidget);
      await createNamed(tester, 'Songs');
      expect(playlistNames(app, 'Songs'), ['song.mp3']);
      expect(find.text('Added 1 file to "Songs"'), findsOneWidget);

      // Only audio files and folders offer it.
      await closeToast(tester, 'Added 1 file to "Songs"');
      await tester.tap(
        find.descendant(of: find.widgetWithText(ListTile, 'notes.txt'), matching: find.byTooltip('More')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add to playlist'), findsNothing);
    });

    testWidgets('the result shows as a message that closes when tapped, or by itself', (tester) async {
      await launch(tester);
      await menu(tester, 'song.mp3', 'Add to playlist');
      await createNamed(tester);
      expect(find.byType(SnackBar), findsNothing);
      await closeToast(tester, 'Added 1 file to "Playlist"');
      expect(find.text('Added 1 file to "Playlist"'), findsNothing);

      // Adding it again: says so, then goes away on its own.
      await menu(tester, 'song.mp3', 'Add to playlist');
      await tester.tap(find.text('Playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Already in "Playlist"'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Already in "Playlist"'), findsNothing);
    });

    testWidgets('add several selected items', (tester) async {
      final app = await launch(tester);
      await tester.longPress(find.text('song.mp3'));
      await tester.tap(find.text('notes.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to playlist'));
      await tester.pumpAndSettle();
      await createNamed(tester);
      expect(playlistNames(app, 'Playlist'), ['song.mp3']);
      expect(find.text('2 selected'), findsNothing); // selection ends
    });

    testWidgets('playlists screen: make, open, rename and delete playlists', (tester) async {
      final app = await launch(tester);
      final playlists = app.nowPlaying!.playlists;
      await tester.tap(find.byTooltip('Playlist'));
      await tester.pumpAndSettle();
      expect(find.text('No playlists yet'), findsOneWidget);

      await tester.tap(find.text('New playlist'));
      await tester.pumpAndSettle();
      await createNamed(tester, 'Morning');
      expect(find.text('This playlist is empty'), findsOneWidget); // opened it
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('New playlist'));
      await tester.pumpAndSettle();
      await createNamed(tester, 'Evening');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Morning'), findsOneWidget);
      expect(find.text('Evening'), findsOneWidget);
      expect(find.text('0 files'), findsNWidgets(2));

      // Rename one from its menu.
      await tester.tap(
        find.descendant(of: find.widgetWithText(ListTile, 'Morning'), matching: find.byTooltip('Playlist actions')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Commute');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Commute'), findsOneWidget);

      // Delete one from inside it.
      await tester.tap(find.text('Evening'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Delete "Evening"?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Playlists'), findsOneWidget); // back on the list
      expect(find.text('Evening'), findsNothing);
      expect([for (final p in playlists.all) p.name], ['Commute']);
    });

    testWidgets('deleting files takes them out of every playlist, including files in a deleted folder', (tester) async {
      final app = await launch(tester);
      final playlists = app.nowPlaying!.playlists;
      final mix = await playlists.create('Mix');
      await mix.add([
        for (final id in [11, 12, 14]) Node.fromJson(server.nodes[id]!),
      ]);
      final other = await playlists.create('Other');
      await other.add([
        for (final id in [14, 11]) Node.fromJson(server.nodes[id]!),
      ]);

      await menu(tester, 'song.mp3', 'Delete');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Mix'), ['b-episode.mp3', 'a-episode.mp3']);
      expect(playlistNames(app, 'Other'), ['b-episode.mp3']);

      await menu(tester, 'Podcasts', 'Delete');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Mix'), isEmpty);
      expect(playlistNames(app, 'Other'), isEmpty);
      expect([for (final p in playlists.all) p.name], ['Mix', 'Other']); // the playlists themselves stay
    });

    testWidgets('opening a playlist removes the files that no longer exist', (tester) async {
      final app = await launch(tester);
      final list = await app.nowPlaying!.playlists.create('Mix');
      await list.add([
        for (final id in [11, 12, 14]) Node.fromJson(server.nodes[id]!),
      ]);
      // Deleted elsewhere (e.g. in the browser).
      server.nodes.remove(12);
      server.missing.add(12);

      // Can't reach the server: nothing is removed.
      server.offline = true;
      await tester.tap(find.byTooltip('Playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mix'));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Mix'), ['b-episode.mp3', 'a-episode.mp3', 'song.mp3']);
      await tester.pageBack();
      await tester.pumpAndSettle();

      server.offline = false;
      await tester.tap(find.text('Mix'));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Mix'), ['b-episode.mp3', 'song.mp3']);
      expect(find.text('a-episode.mp3'), findsNothing);
    });

    testWidgets('playlists screen: drag to reorder the playlists', (tester) async {
      final app = await launch(tester);
      final playlists = app.nowPlaying!.playlists;
      for (final name in ['Morning', 'Evening', 'Commute']) {
        await playlists.create(name);
      }
      await tester.tap(find.byTooltip('Playlist'));
      await tester.pumpAndSettle();
      // Drag the first one to the bottom.
      await tester.drag(find.byIcon(Icons.drag_handle).first, const Offset(0, 300));
      await tester.pumpAndSettle();
      expect([for (final p in playlists.all) p.name], ['Evening', 'Commute', 'Morning']);
      final tops = [
        for (final name in ['Evening', 'Commute', 'Morning']) tester.getTopLeft(find.text(name)).dy,
      ];
      expect(tops, orderedEquals([...tops]..sort()));
    });

    testWidgets('playlist screen: play, reorder, remove, shuffle, repeat, clear', (tester) async {
      final app = await launch(tester);
      final list = await app.nowPlaying!.playlists.create('Mix');
      await list.add([
        for (final id in [11, 12, 14]) Node.fromJson(server.nodes[id]!),
      ]);
      storage.values['audio_pos:https://files.test/|7:12'] = '95000';
      await tester.tap(find.byTooltip('Playlist'));
      await tester.pumpAndSettle();
      expect(find.text('3 files'), findsOneWidget);
      await tester.tap(find.text('Mix'));
      await tester.pumpAndSettle();
      expect(find.text('Continue from 1:35'), findsOneWidget);

      // Drag the first one to the bottom.
      await tester.drag(find.byIcon(Icons.drag_handle).first, const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Mix'), ['a-episode.mp3', 'song.mp3', 'b-episode.mp3']);

      // Swipe one away.
      await tester.drag(find.text('song.mp3'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(playlistNames(app, 'Mix'), ['a-episode.mp3', 'b-episode.mp3']);
      await tester.pump(const Duration(seconds: 5)); // let the "Removed" message go
      await tester.pumpAndSettle();

      // Repeat: off → the whole playlist → this file → off.
      await tester.tap(find.byTooltip('Repeat: off'));
      await tester.pumpAndSettle();
      expect(list.repeat, Repeat.all);
      await tester.tap(find.byTooltip('Repeat: the whole playlist'));
      await tester.pumpAndSettle();
      expect(list.repeat, Repeat.one);
      await tester.tap(find.byTooltip('Repeat: this file'));
      await tester.pumpAndSettle();
      expect(list.repeat, Repeat.off);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Play from an entry: it plays and is highlighted, without opening the player.
      await tester.tap(find.text('a-episode.mp3'));
      await tester.pumpAndSettle();
      expect(audio.log, contains('open a-episode.mp3 at 95s'));
      expect(find.text('1 of 2 in "Mix"'), findsNothing); // (the full player's line)
      final row = find.widgetWithText(ListTile, 'a-episode.mp3');
      expect(tester.widget<ListTile>(row).selected, isTrue);
      expect(find.descendant(of: row, matching: find.byIcon(Icons.graphic_eq)), findsOneWidget);
      // "Now playing" opens the player, which follows the playlist.
      await tester.tap(find.text('Now playing'));
      await tester.pumpAndSettle();
      expect(find.text('1 of 2 in "Mix"'), findsOneWidget);
      await tester.tap(find.byTooltip('Next in playlist'));
      await tester.pumpAndSettle();
      expect(find.text('b-episode.mp3'), findsOneWidget);
      expect(find.text('2 of 2 in "Mix"'), findsOneWidget);

      // Repeat from the player too.
      await tester.tap(find.byTooltip('Repeat: off'));
      await tester.pumpAndSettle();
      expect(list.repeat, Repeat.all);

      // When a file finishes, the player shows the next one (here: back to the first).
      audio.advanceTo(const Duration(minutes: 10));
      // The player was created in real time (app.start ran in runAsync), so let real time run.
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(app.nowPlaying!.node!.name, 'a-episode.mp3');
      expect(find.text('1 of 2 in "Mix"'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Shuffle'));
      await tester.pumpAndSettle();
      expect(find.text('Shuffled'), findsOneWidget);
      expect(playlistNames(app, 'Mix').first, 'a-episode.mp3'); // the one playing stays on top

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
      await tester.pumpAndSettle();
      expect(find.text('This playlist is empty'), findsOneWidget);
      expect(app.nowPlaying!.node!.name, 'a-episode.mp3'); // still playing
    });

    testWidgets('menu: start all from the beginning', (tester) async {
      final app = await launch(tester);
      final list = await app.nowPlaying!.playlists.create('Mix');
      await list.add([
        for (final id in [11, 12]) Node.fromJson(server.nodes[id]!),
      ]);
      storage.values['audio_pos:https://files.test/|7:11'] = '95000';
      storage.values['audio_pos:https://files.test/|7:12'] = '65000';
      await tester.tap(find.byTooltip('Playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mix'));
      await tester.pumpAndSettle();
      expect(find.text('Continue from 1:35'), findsOneWidget);
      expect(find.text('Continue from 1:05'), findsOneWidget);

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start all from the beginning'));
      await tester.pumpAndSettle();
      expect(find.text('Start all from the beginning?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Start from the beginning'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Continue from'), findsNothing);
      expect(find.text('All files will start from the beginning'), findsOneWidget);
      expect(storage.values.keys.where((k) => k.startsWith('audio_pos:')), isEmpty);
      await tester.tap(find.text('All files will start from the beginning')); // close the message
      await tester.pumpAndSettle();

      await tester.tap(find.text('b-episode.mp3'));
      await tester.pumpAndSettle();
      expect(audio.log, contains('open b-episode.mp3 at 0s'));
      expect(find.textContaining('Continuing from'), findsNothing);
    });

    testWidgets('adding the file that\'s playing to a playlist: it follows on into it', (tester) async {
      final app = await launch(tester);
      await tester.tap(find.text('song.mp3'));
      await tester.pumpAndSettle();
      // Open the full player from the mini player.
      final mini = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'MiniPlayer');
      await tester.tap(find.descendant(of: mini, matching: find.text('song.mp3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to playlist'));
      await tester.pumpAndSettle();
      await createNamed(tester);
      expect(playlistNames(app, 'Playlist'), ['song.mp3']);
      expect(find.text('1 of 1 in "Playlist"'), findsOneWidget);
    });
  });
}
