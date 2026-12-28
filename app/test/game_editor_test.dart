// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:tsumige/main.dart';
import 'package:tsumige/src/core/covers.dart' as core;
import 'package:tsumige/src/core/model.dart' as core;
import 'package:tsumige/src/core/paths.dart' as core;
import 'package:tsumige/src/core/vndb.dart' as core;
import 'package:tsumige/src/core/store.dart';
import 'package:tsumige/src/features/library/data/library_repository.dart';
import 'package:tsumige/src/features/library/domain/cover_source.dart';
import 'package:tsumige/src/features/library/domain/game_editor.dart';
import 'package:tsumige/src/features/library/domain/selection.dart';
import 'package:tsumige/src/core/groups.dart' as groups;
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/library/presentation/widgets/game_detail_pane.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

Finder paneField(WidgetTester tester) => find.descendant(
      of: find.byType(GameDetailPane),
      matching: find.byWidgetPredicate((w) =>
          w is TextField && w.key != const ValueKey('notes-field')),
    );

class EditorFakeRepository implements LibraryRepository {
  EditorFakeRepository(this.games);

  final List<core.Game> games;
  int loads = 0;
  int saves = 0;
  Future<void> Function(core.LoadedLibrary)? onSave;

  @override
  Future<core.LoadedLibrary> load() async {
    loads++;
    return core.LoadedLibrary(library: core.Library(games: games));
  }

  @override
  Future<void> save(core.LoadedLibrary loaded) async {
    saves++;
    final hook = onSave;
    if (hook != null) await hook(loaded);
  }

  @override
  Future<core.VndbRefreshReport> refreshVndbData(core.LoadedLibrary loaded) async =>
      const core.VndbRefreshReport();

  @override
  Future<core.ThumbReport> ensureThumbnails(core.Library library) async =>
      core.ThumbReport();
}

Future<EditorFakeRepository> pumpEditorLibrary(
    WidgetTester tester, List<core.Game> games) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final temp = Directory.systemTemp.createTempSync('tsumige_editor_test_');
  addTearDown(() => temp.deleteSync(recursive: true));
  SharedPreferences.setMockInitialValues({});
  final fake = EditorFakeRepository(games);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
      dataDirProvider.overrideWithValue(core.DataDir(temp.path)),
      libraryRepositoryProvider.overrideWithValue(fake),
      coverExistsProvider.overrideWithValue((_) => false),
      umuRunPathProvider.overrideWithValue('/usr/bin/umu-run'),
    ],
    child: const TsumigeApp(),
  ));
  await tester.pump();
  await tester.pump();
  return fake;
}

BuildContext appContext(WidgetTester tester) =>
    tester.element(find.text('Alpha').first);

void main() {
  testWidgets('update saves through the repository', (tester) async {
    final fake = await pumpEditorLibrary(
        tester, [core.Game(id: 'g1', title: 'Alpha')]);
    final context = appContext(tester);
    await ProviderScope.containerOf(context)
        .read(gameEditorProvider)
        .update('g1', (g) => g.favourite = true, context: context);
    await tester.pumpAndSettle();
    expect(fake.saves, 1);
    expect(fake.games.single.favourite, isTrue);
  });

  testWidgets('ChangedOnDisk reloads and shows the toast', (tester) async {
    final fake = await pumpEditorLibrary(
        tester, [core.Game(id: 'g1', title: 'Alpha')]);
    fake.onSave = (_) async => throw const ChangedOnDisk('library.json');
    final context = appContext(tester);
    final loadsBefore = fake.loads;
    await ProviderScope.containerOf(context)
        .read(gameEditorProvider)
        .update('g1', (g) => g.favourite = true, context: context);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(fake.loads, greaterThan(loadsBefore));
    expect(find.text(changedOnDiskMessage), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a blur-save after switching games writes to the original game',
      (tester) async {
    await pumpEditorLibrary(tester, [
      core.Game(id: 'g1', title: 'Alpha', description: 'old words'),
      core.Game(id: 'g2', title: 'Beta', description: 'beta words'),
    ]);
    final container =
        ProviderScope.containerOf(tester.element(find.text('Alpha').first));
    await tester.tap(find.text('Alpha').first);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('Edit description'));
    await tester.pump();
    await tester.enterText(paneField(tester), 'new words');
    await tester.pump();
    await tester.tap(find.text('Beta').first);
    await tester.pumpAndSettle();
    final games = container.read(libraryProvider).value!.library.games;
    expect(games.firstWhere((g) => g.id == 'g1').description, 'new words');
    expect(games.firstWhere((g) => g.id == 'g2').description, 'beta words');
  });

  /// `splitGroup` through the real repository: `groups` leaves the file and
  /// stays gone on reload. Runs on a bare container (no widgets): with the
  /// app pumped, async file IO never completes, so persistence is proven
  /// here while the pane behaviour is proven in the group widget tests.
  test('splitGroup saves through the real repository', () async {
    final temp =
        Directory.systemTemp.createTempSync('tsumige_editor_split_');
    addTearDown(() => Directory(temp.path).deleteSync(recursive: true));
    resetBackupSessionForTest();
    final dir = core.DataDir(temp.path);
    final ep1 = const Uuid().v4();
    final ep2 = const Uuid().v4();
    final seed = core.LoadedLibrary(
      library: core.Library(games: [
        core.Game(id: ep1, title: 'Duo Episode 1'),
        core.Game(id: ep2, title: 'Duo Episode 2'),
      ]),
    );
    seed.library.groups.add(
      core.GameGroup(id: 'gr1', name: 'Duo', memberIds: [ep1, ep2]),
    );
    await saveLibrary(dir, seed);
    final container = ProviderContainer(overrides: [
      libraryRepositoryProvider.overrideWithValue(IoLibraryRepository(dir)),
    ]);
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    await container.read(gameEditorProvider).splitGroup('gr1');
    final saved = jsonDecode(await dir.libraryJson.readAsString())
        as Map<String, Object?>;
    expect(saved.containsKey('groups'), isFalse);
    final again = await loadLibrary(dir);
    expect(again.library.groups, isEmpty);
    expect(again.library.games, hasLength(2));
  });

  test('renameGroup saves through the real repository', () async {
    final temp =
        Directory.systemTemp.createTempSync('tsumige_editor_rename_');
    addTearDown(() => Directory(temp.path).deleteSync(recursive: true));
    resetBackupSessionForTest();
    final dir = core.DataDir(temp.path);
    final seed = core.LoadedLibrary(
      library: core.Library(games: [
        core.Game(id: const Uuid().v4(), title: 'Duo Episode 1'),
        core.Game(id: const Uuid().v4(), title: 'Duo Episode 2'),
      ]),
    );
    seed.library.groups.add(
      core.GameGroup(id: 'gr1', name: 'Duo', memberIds: [
        seed.library.games[0].id,
        seed.library.games[1].id,
      ]),
    );
    await saveLibrary(dir, seed);
    final container = ProviderContainer(overrides: [
      libraryRepositoryProvider.overrideWithValue(IoLibraryRepository(dir)),
    ]);
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    await container.read(gameEditorProvider).renameGroup('gr1', 'Renamed');
    final again = await loadLibrary(dir);
    expect(again.library.groups.single.name, 'Renamed');
  });

  test('combineTiles saves through the real repository', () async {
    final temp =
        Directory.systemTemp.createTempSync('tsumige_editor_combine_');
    addTearDown(() => Directory(temp.path).deleteSync(recursive: true));
    resetBackupSessionForTest();
    final dir = core.DataDir(temp.path);
    final ep1 = core.Game(id: const Uuid().v4(), title: 'Duo Episode 1');
    final ep2 = core.Game(id: const Uuid().v4(), title: 'Duo Episode 2');
    final solo = core.Game(id: const Uuid().v4(), title: 'Lone Wolf');
    final seed = core.LoadedLibrary(
      library: core.Library(games: [ep1, ep2, solo]),
    );
    seed.library.groups.add(
      core.GameGroup(id: 'gr1', name: 'Duo', memberIds: [ep1.id, ep2.id]),
    );
    await saveLibrary(dir, seed);
    final container = ProviderContainer(overrides: [
      libraryRepositoryProvider.overrideWithValue(IoLibraryRepository(dir)),
    ]);
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    final created = await container
        .read(gameEditorProvider)
        .combineTiles(name: 'Trio', tileIds: ['gr1', solo.id]);
    expect(created, isNotNull);
    final again = await loadLibrary(dir);
    expect(again.library.groups, hasLength(1));
    final group = again.library.groups.single;
    expect(group.id, isNot('gr1'));
    expect(group.name, 'Trio');
    expect(group.memberIds, groups.sortEpisodeIds([ep1, ep2, solo]));
    expect(again.library.games, hasLength(3));
  });

  test('select saves the group pick through the real repository', () async {
    final temp =
        Directory.systemTemp.createTempSync('tsumige_editor_pick_');
    addTearDown(() => Directory(temp.path).deleteSync(recursive: true));
    resetBackupSessionForTest();
    final dir = core.DataDir(temp.path);
    final ep1 = core.Game(id: const Uuid().v4(), title: 'Duo Episode 1');
    final ep2 = core.Game(id: const Uuid().v4(), title: 'Duo Episode 2');
    final seed = core.LoadedLibrary(
      library: core.Library(games: [ep1, ep2]),
    );
    seed.library.groups.add(
      core.GameGroup(
          id: 'gr1',
          name: 'Duo',
          memberIds: [ep1.id, ep2.id],
          lastPickedId: ep1.id),
    );
    await saveLibrary(dir, seed);
    final container = ProviderContainer(overrides: [
      libraryRepositoryProvider.overrideWithValue(IoLibraryRepository(dir)),
    ]);
    addTearDown(container.dispose);
    await container.read(libraryProvider.future);
    container.read(selectedGameIdProvider.notifier).select(ep2.id);
    expect(container.read(selectedGameIdProvider), 'gr1');
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    core.LoadedLibrary? again;
    do {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      again = await loadLibrary(dir);
    } while (again.library.groups.single.lastPickedId != ep2.id &&
        DateTime.now().isBefore(deadline));
    expect(again.library.groups.single.lastPickedId, ep2.id);
  });
}
