// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/covers.dart';
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/launch/game_runner.dart';
import 'package:tsumige/src/core/vndb.dart';
import 'package:tsumige/src/core/model.dart';
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/phone_play.dart';
import 'package:tsumige/src/features/library/data/library_repository.dart'
    hide Library;
import 'package:tsumige/src/features/library/domain/installed_state.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/library/domain/running_games.dart';
import 'package:tsumige/src/features/remote_play/remote_play_library.dart';
import 'package:tsumige/src/utils/platform/platform_runtime.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

class _FakeRepository implements LibraryRepository {
  _FakeRepository(this.library);

  final Library library;

  @override
  Future<LoadedLibrary> load() async =>
      LoadedLibrary(library: library);

  @override
  Future<void> save(LoadedLibrary loaded) async {}

  @override
  Future<VndbRefreshReport> refreshVndbData(LoadedLibrary loaded) async =>
      const VndbRefreshReport();

  @override
  Future<ThumbReport> ensureThumbnails(Library library) async => ThumbReport();
}

class _FakeLaunchActions implements LaunchActions {
  @override
  String? phoneGameId;
  int closes = 0;

  @override
  Future<bool> closePhoneGame() async {
    closes++;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Game _game(String id) => Game(id: id, title: 'Game $id');

Game _steamGame(String id) => Game(
  id: id,
  title: 'Game $id',
  launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 123),
);

Future<ProviderContainer> _container({
  required Directory temp,
  required Library library,
  Map<String, InstalledState> states = const {},
  _FakeLaunchActions? actions,
  PhoneScreenHost? screenHost,
}) async {
  SharedPreferences.setMockInitialValues({});
  final shared = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(shared),
      dataDirProvider.overrideWithValue(DataDir(temp.path)),
      libraryRepositoryProvider.overrideWithValue(_FakeRepository(library)),
      installedStateScannerProvider.overrideWithValue(
        (games, platform, cancelSignal) async => Map.of(states),
      ),
      hostPlatformProvider.overrideWithValue(
        const HostPlatform(HostOs.linux),
      ),
      phoneSelectionProvider.overrideWithValue(
        PhoneSelection(dir: DataDir(temp.path)),
      ),
      if (actions != null) launchActionsProvider.overrideWithValue(actions),
      if (screenHost != null)
        phoneScreenHostProvider.overrideWithValue(screenHost),
    ],
  );
  addTearDown(container.dispose);
  await container.read(installedStatesProvider.notifier).refresh(force: true);
  await container.read(libraryProvider.future);
  return container;
}

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('tsumige_remote_lib_');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('refusal matches the launch error text', () async {
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1'), _steamGame('g2')]),
    );
    final view = container.read(appPhoneLibraryProvider);

    expect(view.refusal(_game('g1')), isNull);
    expect(
      view.refusal(_steamGame('g2')),
      "Steam games can't be played from your phone yet",
    );
  });

  test('read reports running flags and install states', () async {
    final container = await _container(
      temp: temp,
      library: Library(
        games: [_game('g1'), _game('g2')],
        groups: [GameGroup(id: 'grp', name: 'Series', memberIds: ['g1'])],
      ),
      states: {'g2': InstalledState.notInstalled},
    );

    var data = await container.read(appPhoneLibraryProvider).read();
    expect(data.runningId, isNull);
    expect(data.runningOnPhone, isFalse);
    expect(data.installed, {'g1': true, 'g2': false});
    expect(data.groups.map((group) => group.id), ['grp']);

    container
        .read(runningGamesProvider.notifier)
        .setPhase('g1', LaunchPhase.running);
    data = await container.read(appPhoneLibraryProvider).read();
    expect(data.runningId, 'g1');
    expect(data.runningOnPhone, isFalse);
  });

  test('a phone game wins the running flag from start to end', () async {
    final actions = _FakeLaunchActions();
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1'), _game('g2')]),
      actions: actions,
    );
    container
        .read(runningGamesProvider.notifier)
        .setPhase('g1', LaunchPhase.running);

    final view = container.read(appPhoneLibraryProvider);
    expect((await view.read()).runningId, 'g1');

    actions.phoneGameId = 'g2';
    var data = await view.read();
    expect(data.runningId, 'g2');
    expect(data.runningOnPhone, isTrue);

    actions.phoneGameId = null;
    data = await view.read();
    expect(data.runningId, 'g1');
    expect(data.runningOnPhone, isFalse);
  });

  test('the answer is stable when nothing changed', () async {
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1')]),
    );
    final view = container.read(appPhoneLibraryProvider);

    final first = await view.read();
    final second = await view.read();
    expect(second.games.map((game) => game.id), first.games.map((g) => g.id));
    expect(second.installed, first.installed);
    expect(second.runningId, first.runningId);
    expect(second.groups.length, first.groups.length);
  });

  test('covers come from the thumbnail cache, never the originals', () async {
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1')]),
    );
    final view = container.read(appPhoneLibraryProvider);
    final game = Game(id: 'g1', title: 'G', cover: 'cover.webp');
    final thumb512 = File(
      p.join(temp.path, 'covers', 'thumb', 'v1', '512', 'g1.webp'),
    );
    await thumb512.parent.create(recursive: true);
    await thumb512.writeAsBytes([1, 2, 3]);
    final original = File(
      p.join(temp.path, 'covers', 'original', 'cover.webp'),
    );
    await original.parent.create(recursive: true);
    await original.writeAsBytes([4, 5, 6]);

    final near = await view.art(game, background: false, width: 256);
    expect(near?.path, thumb512.path);

    final exact = await view.art(game, background: false, width: 512);
    expect(exact?.path, thumb512.path);

    await thumb512.delete();
    final missing = await view.art(game, background: false, width: 256);
    expect(missing, isNull);
  });

  test('backgrounds use the cached file', () async {
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1')]),
    );
    final view = container.read(appPhoneLibraryProvider);
    final background = File(
      p.join(temp.path, 'covers', 'background', 'bg.webp'),
    );
    await background.parent.create(recursive: true);
    await background.writeAsBytes([7, 8, 9]);

    final found = await view.art(
      Game(id: 'g1', title: 'G', background: 'bg.webp'),
      background: true,
      width: 256,
    );
    expect(found?.path, background.path);

    final absent = await view.art(
      Game(id: 'g1', title: 'G', background: '../evil.webp'),
      background: true,
      width: 256,
    );
    expect(absent, isNull);

    final original = File(
      p.join(temp.path, 'covers', 'original', 'cover.webp'),
    );
    await original.parent.create(recursive: true);
    await original.writeAsBytes([4, 5, 6]);

    final fallback = await view.art(
      Game(id: 'g1', title: 'G', cover: 'cover.webp'),
      background: true,
      width: 256,
    );
    expect(fallback?.path, original.path);

    final unsafeBackground = await view.art(
      Game(
        id: 'g1',
        title: 'G',
        background: '../evil.webp',
        cover: 'cover.webp',
      ),
      background: true,
      width: 256,
    );
    expect(unsafeBackground?.path, original.path);

    final unsafeCover = await view.art(
      Game(id: 'g1', title: 'G', cover: '../evil.webp'),
      background: true,
      width: 256,
    );
    expect(unsafeCover, isNull);
  });

  test('choose writes the phone selection', () async {
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1')]),
    );

    await container.read(appPhoneLibraryProvider).choose('g1');

    final selection = PhoneSelection(dir: DataDir(temp.path));
    expect(await selection.take(), 'g1');
  });

  test('quit only closes the running phone game', () async {
    final actions = _FakeLaunchActions();
    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1'), _game('g2')]),
      actions: actions,
    );
    final view = container.read(appPhoneLibraryProvider);

    expect(await view.quit('g1'), isFalse);
    actions.phoneGameId = 'g1';
    expect(await view.quit('g2'), isFalse);
    expect(actions.closes, 0);
    expect(await view.quit('g1'), isTrue);
    expect(actions.closes, 1);
  });

  test('shown asks the screen script once per read', () async {
    final seen = <List<String>>[];
    var code = 0;
    Future<ProcessResult> fakeRunner(String exe, List<String> args) async {
      seen.add([exe, ...args]);
      return ProcessResult(0, code, '', '');
    }

    final container = await _container(
      temp: temp,
      library: Library(games: [_game('g1')]),
      screenHost: PhoneScreenHost(
        dir: DataDir(temp.path),
        runCommand: fakeRunner,
      ),
    );
    final view = container.read(appPhoneLibraryProvider);

    expect(await view.shown(), isTrue);
    code = 1;
    expect(await view.shown(), isFalse);
    expect(seen, [
      [p.join(temp.path, 'phone', phoneScreenScriptName), 'shown'],
      [p.join(temp.path, 'phone', phoneScreenScriptName), 'shown'],
    ]);
  });
}
