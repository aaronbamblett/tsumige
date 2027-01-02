// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige_phone/src/library/cover_image.dart';
import 'package:tsumige_phone/src/library/library_preferences.dart';
import 'package:tsumige_phone/src/library/library_query.dart';
import 'package:tsumige_phone/src/library/play_blocked.dart';
import 'package:tsumige_phone/src/link/link_error.dart';
import 'package:tsumige_phone/src/link/link_models.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/player/player.dart';

import 'test_support.dart';

LinkGame _filteredGame({
  required String id,
  String? title,
  List<String> tags = const [],
  List<String> userTags = const [],
  List<String> vndbTags = const [],
  String? status,
  bool favourite = false,
  bool adult = false,
  bool installed = true,
  List<String> developers = const ['Dev One'],
}) => LinkGame(
  id: id,
  title: title ?? 'Game $id',
  originalTitle: null,
  cover: 'cover-v1',
  coverAlignment: const ArtAlignment(0.5, 0.25),
  background: 'bg-v1',
  backgroundAlignment: const ArtAlignment(0.5, 0.12),
  rating: 8.0,
  votes: 12,
  released: '2021-08-26',
  lengthMinutes: 600,
  developers: developers,
  language: 'English',
  description: 'A tale.',
  tags: tags,
  userTags: userTags,
  vndbTags: vndbTags,
  status: status,
  favourite: favourite,
  adult: adult,
  installed: installed,
  playtimeSeconds: 0,
  lastPlayedAt: null,
  addedAt: '2026-01-01T00:00:00Z',
  refusal: null,
);

LinkLibrary _filteredLibrary({
  required List<LinkGame> games,
  List<(String, int)> vndbTags = const [],
}) => LinkLibrary(
  pcName: 'My PC',
  running: null,
  games: games,
  groups: const [],
  vndbTags: vndbTags,
);

class SlowQuitPlay extends FakePlay {
  Completer<void>? quitGate;

  @override
  Future<void> quit(String gameId) async {
    quitIds.add(gameId);
    final gate = quitGate;
    if (gate != null) await gate.future;
    if (quitError != null) throw quitError!;
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUpAll(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the app widget builds with the shared test overrides', (
    tester,
  ) async {
    await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
    );
    expect(find.text('Tsumige'), findsOneWidget);
    expect(find.text('Tsukihime'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library online shows header, hero and grid', (tester) async {
    final now = DateTime.now();
    final yesterday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(hours: 12));
    await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(
              id: 'tsu',
              title: 'Tsukihime',
              rating: 9.4,
              playtimeSeconds: 91080,
              lastPlayedAt: yesterday.toIso8601String(),
            ),
            game(id: 'umi', title: 'Umineko', rating: 9.6),
          ],
        ),
        online: true,
      ),
    );
    expect(find.text('Tsumige'), findsOneWidget);
    expect(find.text('My PC'), findsOneWidget);
    expect(find.text('My PC · Offline'), findsNothing);
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('Tsukihime'), findsNWidgets(2));
    expect(find.text('Umineko'), findsOneWidget);
    expect(find.text('Added'), findsOneWidget);
    expect(find.byIcon(FluentIcons.search_24_regular), findsOneWidget);
    expect(find.byIcon(FluentIcons.filter_24_regular), findsOneWidget);
    expect(find.byIcon(FluentIcons.settings_24_regular), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library offline keeps the cache and switches play off', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final now = DateTime.now();
    final yesterday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(hours: 12));
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(
              id: 'tsu',
              title: 'Tsukihime',
              lastPlayedAt: yesterday.toIso8601String(),
            ),
          ],
        ),
        online: false,
      ),
      play: fakePlay,
    );
    expect(find.text('My PC · Offline'), findsOneWidget);
    expect(find.text('Tsukihime'), findsNWidgets(2));
    expect(find.byType(RoundPlayButton), findsOneWidget);
    await tester.tap(find.byType(RoundPlayButton));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, isEmpty);
    expect(phone.library.refreshes, 0);
  });

  testWidgets('offline library retries until the pc answers', (tester) async {
    final games = [game(id: 'tsu', title: 'Tsukihime')];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(games: games),
        online: false,
      ),
    );
    expect(find.text('My PC · Offline'), findsOneWidget);
    expect(phone.library.refreshes, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 10));
    expect(phone.library.refreshes, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(phone.library.refreshes, 1);
    expect(find.text('My PC · Offline'), findsOneWidget);
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(phone.library.refreshes, 2);
    expect(find.text('My PC'), findsOneWidget);
    expect(find.text('My PC · Offline'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library empty shows headers and no tiles', (tester) async {
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: library(), online: true),
    );
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Recently played'), findsNothing);
  });

  testWidgets('group tile opens its games in group order', (tester) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(id: 'g1', title: 'G One', rating: 9.0),
            game(id: 'g2', title: 'G Two', rating: 8.0),
          ],
          groups: const [
            LinkGroup(id: 'grp', name: 'Group', memberIds: ['g2', 'g1']),
          ],
        ),
        online: true,
      ),
    );
    expect(find.text('Group'), findsOneWidget);
    await tester.tap(find.text('Group'));
    await tester.pumpAndSettle();
    expect(find.text('G Two'), findsOneWidget);
    expect(find.text('G One'), findsOneWidget);
    final leftTwo = tester.getTopLeft(find.text('G Two'));
    final leftOne = tester.getTopLeft(find.text('G One'));
    expect(leftTwo.dx, lessThan(leftOne.dx));
    expect(phone.router.state.uri.toString(), '/group/grp');
  });

  testWidgets('sort and direction are remembered', (tester) async {
    const titles = ['Aardvark', 'Mango', 'Kiwi', 'Zebra'];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(
              id: 'a',
              title: 'Aardvark',
              rating: 7.0,
              addedAt: '2026-01-01T00:00:00Z',
            ),
            game(
              id: 'm',
              title: 'Mango',
              rating: 9.0,
              addedAt: '2026-01-02T00:00:00Z',
            ),
            game(
              id: 'k',
              title: 'Kiwi',
              rating: 8.5,
              addedAt: '2026-01-03T00:00:00Z',
            ),
            game(
              id: 'z',
              title: 'Zebra',
              rating: 8.0,
              addedAt: '2026-01-04T00:00:00Z',
            ),
          ],
        ),
        online: true,
      ),
    );
    expect(find.text('Added'), findsOneWidget);
    expect(gridOrder(tester, titles), ['Zebra', 'Kiwi', 'Mango', 'Aardvark']);
    await tester.tap(find.text('Added'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ascending'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Ascending'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Title'), findsOneWidget);
    expect(gridOrder(tester, titles), ['Aardvark', 'Kiwi', 'Mango', 'Zebra']);
    phone.router.go('/game/a');
    await tester.pumpAndSettle();
    phone.router.go('/');
    await tester.pumpAndSettle();
    expect(find.text('Title'), findsOneWidget);
    expect(gridOrder(tester, titles), ['Aardvark', 'Kiwi', 'Mango', 'Zebra']);
  });

  testWidgets('filters are remembered', (tester) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(id: 'g1', title: 'Clean', rating: 8.0),
            game(id: 'g2', title: 'Spicy', rating: 9.0, adult: true),
            game(id: 'g3', title: 'Cloud', rating: 7.0, installed: false),
          ],
        ),
        online: true,
      ),
    );
    final sheetView = find.byKey(const ValueKey('filterSheetScroll'));
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Hide adult'),
      sheetView,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide adult'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Not installed'),
      sheetView,
      const Offset(0, 200),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not installed'));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.text('Not installed'),
        ),
      ),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.text('Cloud'), findsOneWidget);
    expect(find.text('Clean'), findsNothing);
    expect(find.text('Spicy'), findsNothing);
    phone.router.go('/game/g3');
    await tester.pumpAndSettle();
    phone.router.go('/');
    await tester.pumpAndSettle();
    expect(find.text('Cloud'), findsOneWidget);
    expect(find.text('Clean'), findsNothing);
  });

  testWidgets('search filters the grid and clears', (tester) async {
    final now = DateTime.now();
    final yesterday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(hours: 12));
    await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(
              id: 'g1',
              title: 'Tsukihime',
              rating: 9.0,
              lastPlayedAt: yesterday.toIso8601String(),
            ),
            game(id: 'g2', title: 'Umineko', rating: 8.0),
          ],
        ),
        online: true,
      ),
    );
    expect(find.text('Recently played'), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.search_24_regular));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    await tester.enterText(find.byType(TextField), 'tsuki');
    await tester.pumpAndSettle();
    expect(find.text('Tsukihime'), findsOneWidget);
    expect(find.text('Umineko'), findsNothing);
    expect(find.text('Recently played'), findsNothing);
    expect(find.text('No games match'), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzz-no-such-game');
    await tester.pumpAndSettle();
    expect(find.text('Tsukihime'), findsNothing);
    expect(find.text('Recently played'), findsNothing);
    expect(find.text('No games match'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Umineko'), findsOneWidget);
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('No games match'), findsNothing);
  });

  testWidgets('game page play runs choose, play and refresh', (tester) async {
    final fakePlay = FakePlay();
    final fakePlayer = FakePlayerClient();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.scrollUntilVisible(find.text('Description'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Description'), findsOneWidget);
    expect(find.text('VNDB tags'), findsOneWidget);
    expect(find.text('Mystery'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Play'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
    expect(phone.library.refreshes, 1);
    expect(find.text('Connection Error'), findsNothing);
  });

  testWidgets('game page resume chooses, plays and quit asks first', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final fakePlayer = FakePlayerClient();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
          running: const LinkRunning(gameId: 'tsu', onPhone: true),
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Quit game'), findsWidgets);
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
    await tester.tap(find.text('Quit game'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Are you sure you want to quit the running game? All unsaved data will be lost.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Quit game').last);
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['tsu']);
    expect(phone.library.refreshes, 2);
  });

  testWidgets('quit uses the confirmed game when running changes', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 'tsu', onPhone: true),
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Quit game'));
    await tester.pumpAndSettle();
    phone.library.update(
      LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 's428', onPhone: true),
        ),
        online: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit game').last);
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['tsu']);
  });

  testWidgets('a second play tap during quit and start does nothing', (
    tester,
  ) async {
    final slowPlay = SlowQuitPlay()
      ..chooseError = const LinkAlreadyRunning('s428', true)
      ..quitGate = Completer<void>();
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: library(games: games), online: true),
      player: fakePlayer,
      play: slowPlay,
    );
    phone.library.onRefresh = () {
      slowPlay.chooseError = null;
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Quit current game and start'), findsOneWidget);
    await tester.tap(find.text('Quit and start'));
    await tester.pump();
    expect(slowPlay.quitIds, ['s428']);
    await tester.tap(find.text('Play'));
    await tester.pump();
    expect(slowPlay.chosen, ['tsu']);
    slowPlay.quitGate!.complete();
    await tester.pumpAndSettle();
    expect(slowPlay.chosen, ['tsu', 'tsu']);
    expect(fakePlayer.plays, 1);
  });

  testWidgets('starting a second game asks first', (tester) async {
    final fakePlay = FakePlay();
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 's428', onPhone: true),
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Quit current game and start'), findsOneWidget);
    expect(
      find.text(
        '428: Shibuya Scramble is still running. All unsaved data will be lost.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, isEmpty);
    expect(fakePlayer.plays, 0);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['s428']);
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
  });

  testWidgets('quit and start uses the game named by the pc', (tester) async {
    final fakePlay = FakePlay()
      ..chooseError = const LinkAlreadyRunning('s428', true);
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: library(games: games), online: true),
      player: fakePlayer,
      play: fakePlay,
    );
    phone.library.onRefresh = () {
      fakePlay.chooseError = null;
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Quit current game and start'), findsOneWidget);
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['s428']);
    expect(fakePlay.chosen, ['tsu', 'tsu']);
    expect(fakePlayer.plays, 1);
  });

  testWidgets('quit and start starts the new game when the refresh fails', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 's428', onPhone: true),
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['s428']);
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
    expect(find.text('Connection Error'), findsNothing);
    expect(find.text('Quit current game and start'), findsNothing);
  });

  testWidgets('a game running at the PC switches play off', (tester) async {
    final fakePlay = FakePlay();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
          running: const LinkRunning(gameId: 'tsu', onPhone: false),
        ),
        online: true,
      ),
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    expect(
      find.text('Tsukihime is already running on this PC'),
      findsOneWidget,
    );
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, isEmpty);
  });

  testWidgets('game page offline shows retry and switches play off', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: false,
      ),
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    expect(find.text('Computer is offline'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, isEmpty);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(phone.library.refreshes, 1);
  });

  testWidgets('refused and missing games show text and switch play off', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(id: 'ref', title: 'Refused', refusal: 'No adult games.'),
            game(id: 'mis', title: 'Missing', installed: false),
          ],
        ),
        online: true,
      ),
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'ref');
    expect(find.text('No adult games.'), findsOneWidget);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, isEmpty);
    phone.router.go('/game/mis');
    await tester.pumpAndSettle();
    expect(find.text('Not installed'), findsOneWidget);
  });

  testWidgets('a failed stream shows Connection Error with retry', (
    tester,
  ) async {
    final fakePlayer = FakePlayerClient(
      result: const PlayResult(PlayEnd.failed, 'boom'),
    );
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      player: fakePlayer,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Connection Error'), findsOneWidget);
    expect(find.text('boom'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(fakePlayer.plays, 2);
  });

  testWidgets('a second tap while playing does nothing', (tester) async {
    final fakePlayer = FakePlayerClient()..gate = Completer<PlayResult>();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      player: fakePlayer,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pump();
    await tester.tap(find.text('Play'));
    await tester.pump();
    expect(fakePlayer.plays, 1);
    fakePlayer.gate!.complete(const PlayResult(PlayEnd.ended));
    await tester.pumpAndSettle();
    expect(fakePlayer.plays, 1);
  });

  testWidgets('back during a slow start leaves play working', (tester) async {
    final fakePlay = FakePlay()..chooseDelay = const Duration(seconds: 1);
    final fakePlayer = FakePlayerClient();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pump();
    phone.router.go('/');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(fakePlayer.plays, 0);
    expect(phone.library.refreshes, 1);
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(fakePlay.chosen, ['tsu', 'tsu']);
    expect(fakePlayer.plays, 1);
    expect(phone.library.refreshes, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('away plays again once back with the same game running', (
    tester,
  ) async {
    final fakePlayer = FakePlayerClient(result: const PlayResult(PlayEnd.away));
    final games = [game(id: 'tsu', title: 'Tsukihime')];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: library(games: games), online: true),
      player: fakePlayer,
    );
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(
          library: library(
            games: games,
            running: const LinkRunning(gameId: 'tsu', onPhone: true),
          ),
          online: true,
        ),
      );
      fakePlayer.result = const PlayResult(PlayEnd.ended);
    };
    await openGame(tester, phone.router, 'tsu');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.tap(find.text('Play'));
    await tester.pump();
    expect(fakePlayer.plays, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(fakePlayer.plays, 2);
    expect(find.text('Connection Error'), findsNothing);
  });

  testWidgets('away stays put when nothing still runs', (tester) async {
    final fakePlayer = FakePlayerClient(result: const PlayResult(PlayEnd.away));
    final games = [game(id: 'tsu', title: 'Tsukihime')];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: library(games: games), online: true),
      player: fakePlayer,
    );
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.tap(find.text('Play'));
    await tester.pump();
    expect(fakePlayer.plays, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(fakePlayer.plays, 1);
    expect(find.text('Connection Error'), findsNothing);
  });

  testWidgets('a refused choose shows the PC text and refreshes', (
    tester,
  ) async {
    final fakePlay = FakePlay()..chooseError = const LinkNotPlayable('Nope.');
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Nope.'), findsOneWidget);
    expect(phone.library.refreshes, 1);
  });

  testWidgets('quit and start keeps going after a slow PC answers', (
    tester,
  ) async {
    final fakePlay = FakePlay()..chooseDelay = const Duration(seconds: 1);
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 's428', onPhone: true),
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Quit current game and start'), findsOneWidget);
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['s428']);
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
  });

  testWidgets('connection error shows before a slow refresh finishes', (
    tester,
  ) async {
    final fakePlayer = FakePlayerClient(
      result: const PlayResult(PlayEnd.failed, 'boom'),
    );
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      player: fakePlayer,
    );
    phone.library.refreshDelay = const Duration(seconds: 5);
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(phone.library.refreshes, 1);
    expect(find.text('Connection Error'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Connection Error'), findsOneWidget);
  });

  testWidgets('wide art keeps its proportions', (tester) async {
    final record = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('wide-art');
      final file = File('${dir.path}/wide.png');
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 300, 100),
        Paint()..color = const Color(0xFF336699),
      );
      final picture = recorder.endRecording();
      final snapshot = await picture.toImage(300, 100);
      final bytes = await snapshot.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      snapshot.dispose();
      picture.dispose();
      return (
        coverArtImage(
          file: file,
          version: 'v',
          cacheWidth: 150,
          cacheHeight: 150,
        ),
        file,
      );
    });
    final (provider, file) = record!;
    final decoded = await tester.runAsync(() async {
      const config = ImageConfiguration();
      final stream = provider.resolve(config);
      final completer = Completer<Size>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener((info, _) {
        completer.complete(
          Size(info.image.width.toDouble(), info.image.height.toDouble()),
        );
        stream.removeListener(listener);
      });
      stream.addListener(listener);
      return completer.future;
    });
    if (decoded == null) {
      fail('no image decoded');
    }
    expect(decoded.width / decoded.height, closeTo(3.0, 0.01));
    const alignments = [
      (ArtAlignment(0, 0), Alignment.center),
      (ArtAlignment(0, 1), Alignment.bottomCenter),
    ];
    for (final (value, expected) in alignments) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            artProvider.overrideWith(
              (ref, request) => Future<File?>.value(file),
            ),
          ],
          child: MaterialApp(
            home: GameArt(
              game: game(id: 'art', coverAlignment: value),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Image>(find.byType(Image)).alignment, expected);
    }
  });

  testWidgets('a 1600x900 picture in a 400x400 box keeps 400 high', (
    tester,
  ) async {
    final provider = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('tall-box');
      final file = File('${dir.path}/wide.png');
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 1600, 900),
        Paint()..color = const Color(0xFF336699),
      );
      final picture = recorder.endRecording();
      final snapshot = await picture.toImage(1600, 900);
      final bytes = await snapshot.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      snapshot.dispose();
      picture.dispose();
      return coverArtImage(
        file: file,
        version: 'v',
        cacheWidth: 400,
        cacheHeight: 400,
      );
    });
    final decoded = await tester.runAsync(() async {
      const config = ImageConfiguration();
      final stream = provider!.resolve(config);
      final completer = Completer<Size>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener((info, _) {
        completer.complete(
          Size(info.image.width.toDouble(), info.image.height.toDouble()),
        );
        stream.removeListener(listener);
      });
      stream.addListener(listener);
      return completer.future;
    });
    if (decoded == null) {
      fail('no image decoded');
    }
    expect(decoded.height, greaterThanOrEqualTo(400));
  });

  testWidgets('no overflow at 360x640 with large text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final now = DateTime.now();
    final yesterday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(hours: 12));
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(
              id: 'tsu',
              title: 'TSUKIHIME -A piece of blue glass moon-',
              rating: 9.4,
              playtimeSeconds: 91080,
              lastPlayedAt: yesterday.toIso8601String(),
            ),
            game(
              id: 'long',
              title: 'Ever17 -The Out of Infinity- (Himmel Edition)',
              rating: 8.0,
            ),
          ],
        ),
        online: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await openGame(tester, phone.router, 'tsu');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('play blocked follows the same rules for the card and the page', () {
    final ok = game(id: 'ok', title: 'Ok');
    expect(playBlockedReason(ok, null), isNull);
    expect(
      playBlockedReason(game(id: 'r', title: 'R', refusal: 'Nope.'), null),
      'Nope.',
    );
    expect(
      playBlockedReason(game(id: 'm', title: 'M', installed: false), null),
      'Not installed',
    );
    expect(
      playBlockedReason(
        game(id: 'tsu', title: 'Tsukihime'),
        const LinkRunning(gameId: 'tsu', onPhone: false),
      ),
      'Tsukihime is already running on this PC',
    );
    expect(
      playBlockedReason(
        game(id: 'tsu', title: 'Tsukihime'),
        const LinkRunning(gameId: 'other', onPhone: false),
      ),
      isNull,
    );
  });

  testWidgets('sort and filters survive a restart', (tester) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'g1', title: 'Clean', rating: 8.0)],
        ),
        online: true,
      ),
    );
    await tester.tap(find.text('Added'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();
    expect(find.text('Title'), findsNWidgets(2));
    Navigator.of(tester.element(find.text('Ascending'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Hide adult'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide adult'));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.text('Hide adult'),
        ),
      ),
    ).pop();
    await tester.pumpAndSettle();
    expect(phone.library.refreshes, 0);
    final storedBefore = await SharedPreferences.getInstance();
    expect(storedBefore.getInt('librarySort'), LibrarySort.title.index);
    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await pumpPhone(
      tester,
      libraryState: phone.library.build(),
      extraOverrides: await libraryPreferenceOverrides(),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Title'), findsOneWidget);
    final stored = await SharedPreferences.getInstance();
    expect(stored.getInt('librarySort'), LibrarySort.title.index);
    expect(stored.getInt('libraryAdultFilter'), AdultFilter.hide.index);
    expect(phone.router.state.uri.toString(), '/');
  });

  testWidgets('recently played obeys the adult filter', (tester) async {
    final now = DateTime.now();
    final yesterday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(hours: 12));
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(
              id: 'spicy',
              title: 'Spicy',
              adult: true,
              lastPlayedAt: yesterday.toIso8601String(),
            ),
            game(
              id: 'old',
              title: 'Old',
              adult: true,
              lastPlayedAt: '2020-01-01',
            ),
            game(id: 'clean', title: 'Clean'),
          ],
        ),
        online: true,
      ),
      extraOverrides: [
        adultFilterProvider.overrideWith((_) => AdultFilter.hide),
      ],
    );
    expect(find.text('Recently played'), findsNothing);
    expect(find.text('Spicy'), findsNothing);
    expect(find.text('Old'), findsNothing);
    expect(find.text('Clean'), findsOneWidget);
    expect(phone.router.state.uri.toString(), '/');
    final runningLib = library(
      games: [
        game(id: 'runner', title: 'Runner'),
        game(
          id: 'latest',
          title: 'Latest',
          lastPlayedAt: yesterday.toIso8601String(),
        ),
      ],
      running: const LinkRunning(gameId: 'runner', onPhone: true),
    );
    expect(recentGame(runningLib, AdultFilter.all)?.id, 'runner');
    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: runningLib, online: true),
      extraOverrides: [
        adultFilterProvider.overrideWith((_) => AdultFilter.all),
      ],
    );
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('Runner'), findsNWidgets(2));
    expect(find.text('Latest'), findsOneWidget);
    final hiddenRunningLib = library(
      games: [
        game(id: 'spicy-run', title: 'Spicy Run', adult: true),
        game(
          id: 'latest',
          title: 'Latest',
          lastPlayedAt: yesterday.toIso8601String(),
        ),
      ],
      running: const LinkRunning(gameId: 'spicy-run', onPhone: true),
    );
    expect(recentGame(hiddenRunningLib, AdultFilter.hide)?.id, 'latest');
    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: hiddenRunningLib, online: true),
      extraOverrides: [
        adultFilterProvider.overrideWith((_) => AdultFilter.hide),
      ],
    );
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('Latest'), findsNWidgets(2));
    expect(find.text('Spicy Run'), findsNothing);
  });

  testWidgets('system back closes the search first', (tester) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(id: 'g1', title: 'Tsukihime', rating: 9.0),
            game(id: 'g2', title: 'Umineko', rating: 8.0),
          ],
        ),
        online: true,
      ),
    );
    await tester.tap(find.byIcon(FluentIcons.search_24_regular));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'tsuki');
    await tester.pumpAndSettle();
    expect(find.text('Umineko'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Umineko'), findsOneWidget);
    expect(phone.router.state.uri.toString(), '/');
  });

  testWidgets('sort label is a 48px target that opens from the keyboard', (
    tester,
  ) async {
    await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'g1', title: 'Tsukihime', rating: 9.0)],
        ),
        online: true,
      ),
    );
    final touch = find.ancestor(
      of: find.text('Added'),
      matching: find.byType(InkWell),
    );
    expect(touch, findsOneWidget);
    expect(tester.getSize(touch).height, 48);
    Focus.of(tester.element(find.text('Added'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Ascending'), findsOneWidget);
  });

  testWidgets('game back button is 42px to the eye and 48px to the finger', (
    tester,
  ) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
    );
    phone.router.push('/game/tsu');
    await tester.pumpAndSettle();
    final touch = find.ancestor(
      of: find.byIcon(FluentIcons.arrow_left_24_regular),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SizedBox && widget.width == 48 && widget.height == 48,
      ),
    );
    expect(touch, findsOneWidget);
    expect(tester.getSize(touch), const Size(48, 48));
    await tester.tap(find.byIcon(FluentIcons.arrow_left_24_regular));
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/');
  });

  testWidgets('a missing game or group goes back to the library', (
    tester,
  ) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
    );
    phone.router.go('/game/nope');
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/');
    expect(find.text('Library'), findsOneWidget);
    phone.router.go('/group/nope');
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/');
    expect(find.text('Library'), findsOneWidget);
  });

  testWidgets('game page hides dividers with no section below', (tester) async {
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [
            game(id: 'bare', title: 'Bare', description: null, tags: const []),
          ],
        ),
        online: true,
      ),
    );
    await openGame(tester, phone.router, 'bare');
    expect(find.text('Description'), findsNothing);
    expect(find.text('VNDB tags'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.margin ==
                const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      ),
      findsNothing,
    );
  });

  testWidgets('landscape art takes at most 60 percent of the height', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(915, 412);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
    );
    await openGame(tester, phone.router, 'tsu');
    expect(
      tester.getSize(find.byType(Stack).first).height,
      lessThanOrEqualTo(412 * 0.6 + 0.5),
    );
  });

  testWidgets('tags use the mockup chip and red buttons use dark text', (
    tester,
  ) async {
    final fakePlay = FakePlay();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 's428', onPhone: true),
        ),
        online: true,
      ),
      play: fakePlay,
    );
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    await tester.scrollUntilVisible(find.text('VNDB tags'), 200);
    await tester.pumpAndSettle();
    expect(find.text('Mystery'), findsOneWidget);
    final chip = find
        .ancestor(of: find.text('Mystery'), matching: find.byType(Container))
        .evaluate()
        .map((element) => element.widget as Container)
        .firstWhere((widget) => widget.decoration is BoxDecoration);
    final decoration = chip.decoration as BoxDecoration;
    expect(decoration.color, const Color(0x1FE8C468));
    expect(decoration.border, Border.all(color: const Color(0x66E8C468)));
    expect(decoration.borderRadius, BorderRadius.circular(11));
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['s428']);
    expect(fakePlay.chosen, ['tsu']);
  });

  testWidgets('offline choose shows the footer text as connection error', (
    tester,
  ) async {
    final fakePlay = FakePlay()..chooseError = const LinkOffline();
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.text('Connection Error'), findsOneWidget);
    expect(find.text(offlineMessage()), findsOneWidget);
    expect(phone.library.refreshes, 1);
  });

  testWidgets('already running at the PC shows a snack bar', (tester) async {
    final fakePlay = FakePlay()
      ..chooseError = const LinkAlreadyRunning('tsu', false);
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: [game(id: 'tsu', title: 'Tsukihime')],
        ),
        online: true,
      ),
      play: fakePlay,
    );
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(
      find.text('Tsukihime is already running on this PC'),
      findsOneWidget,
    );
  });

  testWidgets('tag filters match own and vndb tags separately', (
    tester,
  ) async {
    Finder sheetText(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    final lib = _filteredLibrary(
      games: [
        _filteredGame(id: 'own', title: 'Own Tag', userTags: ['Cozy']),
        _filteredGame(id: 'vnd', title: 'Vndb Tag', vndbTags: ['Atmospheric']),
        _filteredGame(
          id: 'both',
          title: 'Both Tags',
          userTags: ['Cozy'],
          vndbTags: ['Atmospheric'],
        ),
        _filteredGame(id: 'plain', title: 'Plain Game'),
      ],
      vndbTags: const [('Atmospheric', 2)],
    );
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Cozy'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Cozy'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Cozy'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Own Tag'), findsOneWidget);
    expect(find.text('Both Tags'), findsOneWidget);
    expect(find.text('Vndb Tag'), findsNothing);
    expect(find.text('Plain Game'), findsNothing);
    expect(
      find.bySemanticsLabel('Remove Cozy'),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Cozy'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Cozy'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Cozy'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Own Tag'), findsNothing);
    expect(find.text('Both Tags'), findsNothing);
    expect(find.text('Vndb Tag'), findsOneWidget);
    expect(find.text('Plain Game'), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Cozy'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Cozy'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Cozy'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Plain Game'), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Atmospheric'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Atmospheric'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Atmospheric'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Atmospheric'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Vndb Tag'), findsOneWidget);
    expect(find.text('Both Tags'), findsOneWidget);
    expect(find.text('Own Tag'), findsNothing);
    expect(find.text('Plain Game'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an own tag never matches a vndb tag of the same name', (
    tester,
  ) async {
    Finder sheetText(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    final lib = _filteredLibrary(
      games: [
        _filteredGame(id: 'own', title: 'Own Mood', userTags: ['Mood']),
        _filteredGame(id: 'vnd', title: 'Vndb Mood', vndbTags: ['Mood']),
      ],
      vndbTags: const [('Mood', 1)],
    );
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('1'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Mood').first);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Mood').first)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Own Mood'), findsOneWidget);
    expect(find.text('Vndb Mood'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Remove Mood'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('1'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: sheetText('1'),
        matching: find.byType(InkWell),
      ),
    );
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Mood').first)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Own Mood'), findsNothing);
    expect(find.text('Vndb Mood'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('status filters include, exclude and match no status', (
    tester,
  ) async {
    Finder sheetText(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    final lib = library(
      games: [
        _filteredGame(id: 'p', title: 'Playing Game', status: 'Playing'),
        _filteredGame(id: 'f', title: 'Finished Game', status: 'Finished'),
        _filteredGame(id: 'n', title: 'No Status Game'),
      ],
    );
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Playing'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Playing'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Playing'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Playing Game'), findsOneWidget);
    expect(find.text('Finished Game'), findsNothing);
    expect(find.text('No Status Game'), findsNothing);
    expect(
      find.bySemanticsLabel('Remove Playing'),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Playing'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Playing'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Playing'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Playing Game'), findsNothing);
    expect(find.text('Finished Game'), findsOneWidget);
    expect(find.text('No Status Game'), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('None'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('None'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('None'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Playing Game'), findsNothing);
    expect(find.text('Finished Game'), findsNothing);
    expect(find.text('No Status Game'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Remove No status'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('a group name hit shows every member on its page', () {
    final lib = LinkLibrary(
      pcName: 'My PC',
      running: null,
      games: [
        _filteredGame(id: 'a', title: 'Alpha'),
        _filteredGame(id: 'b', title: 'Beta'),
      ],
      groups: const [
        LinkGroup(id: 'grp', name: 'Cozy Collection', memberIds: ['a', 'b']),
      ],
    );
    const query = LibraryQuery(search: 'cozy');
    final tiles = applyGroupedQuery(lib, query);
    expect(tiles, hasLength(1));
    final group = (tiles.single as GroupTile).group;
    expect(
      visibleGroupMembers(group, lib, query).map((game) => game.id),
      ['a', 'b'],
    );
  });

  testWidgets('favourites and developer filters narrow the grid', (
    tester,
  ) async {
    Finder sheetText(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    final lib = library(
      games: [
        _filteredGame(
          id: 'fav',
          title: 'Fav Game',
          favourite: true,
          developers: ['Dev One'],
        ),
        _filteredGame(
          id: 'other',
          title: 'Other Game',
          developers: ['Dev Two'],
        ),
      ],
    );
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
      extraOverrides: [developerFilterProvider.overrideWith((_) => 'Dev Two')],
    );
    expect(find.text('Other Game'), findsOneWidget);
    expect(find.text('Fav Game'), findsNothing);
    expect(
      find.bySemanticsLabel('Remove Developer: Dev Two'),
      findsOneWidget,
    );
    await tester.tap(find.bySemanticsLabel('Remove Developer: Dev Two'));
    await tester.pumpAndSettle();
    expect(find.text('Fav Game'), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Favourites'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Favourites'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Favourites'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Fav Game'), findsOneWidget);
    expect(find.text('Other Game'), findsNothing);
    expect(
      find.bySemanticsLabel('Remove Favourites'),
      findsOneWidget,
    );
    expect(phone.router.state.uri.toString(), '/');
    expect(tester.takeException(), isNull);
  });

  testWidgets('filters survive a restart except the developer', (
    tester,
  ) async {
    await (await SharedPreferences.getInstance()).clear();
    Finder sheetText(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    final lib = library(
      games: [
        _filteredGame(
          id: 'clean',
          title: 'Clean Game',
          favourite: true,
          userTags: ['Cozy'],
          status: 'Playing',
        ),
        _filteredGame(
          id: 'spicy',
          title: 'Spicy Game',
          adult: true,
          status: 'Finished',
        ),
      ],
    );
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Favourites'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Favourites'));
    await tester.pumpAndSettle();
    await (await SharedPreferences.getInstance()).setInt(
      'libraryInstalledFilter',
      0,
    );
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Hide adult'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Hide adult'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Cozy'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Cozy'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      sheetText('Playing'),
      find.byKey(const ValueKey('filterSheetScroll')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(sheetText('Playing'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(sheetText('Playing'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Clean Game'), findsOneWidget);
    expect(find.text('Spicy Game'), findsNothing);
    await openGame(tester, phone.router, 'clean');
    await tester.tap(find.text('Dev One'));
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/');
    expect(find.text('Developer: Dev One'), findsOneWidget);
    await tester.pumpWidget(Container());
    await tester.pumpAndSettle();
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
      extraOverrides: await libraryPreferenceOverrides(),
    );
    await tester.pumpAndSettle();
    expect(find.text('Clean Game'), findsOneWidget);
    expect(find.text('Spicy Game'), findsNothing);
    expect(find.text('Developer: Dev One'), findsNothing);
    expect(find.bySemanticsLabel('Remove Favourites'), findsOneWidget);
    expect(find.bySemanticsLabel('Remove Cozy'), findsOneWidget);
    expect(find.bySemanticsLabel('Remove Hide adult'), findsOneWidget);
    expect(find.bySemanticsLabel('Remove Playing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clear all empties every filter', (tester) async {
    Finder sheetText(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    final lib = library(
      games: [
        _filteredGame(
          id: 'kept',
          title: 'Kept Game',
          favourite: true,
          userTags: ['Cozy'],
          status: 'Playing',
        ),
        _filteredGame(id: 'gone', title: 'Gone Game', adult: true),
      ],
    );
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
      extraOverrides: [
        favouritesOnlyProvider.overrideWith((_) => true),
        adultFilterProvider.overrideWith((_) => AdultFilter.hide),
        tagIncludeProvider.overrideWith((_) => ['Cozy']),
        statusExcludeProvider.overrideWith((_) => ['finished']),
        developerFilterProvider.overrideWith((_) => 'Dev One'),
      ],
    );
    expect(find.text('Kept Game'), findsOneWidget);
    expect(find.text('Gone Game'), findsNothing);
    expect(find.text('Clear all'), findsOneWidget);
    await tester.dragUntilVisible(
      find.text('Clear all'),
      find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(Scrollable),
      ),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.text('Kept Game'), findsOneWidget);
    expect(find.text('Gone Game'), findsOneWidget);
    expect(find.text('Clear all'), findsNothing);
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    expect(sheetText('Clear all'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tag search focus grows the sheet to its maximum', (
    tester,
  ) async {
    await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: LinkLibrary(
          pcName: 'My PC',
          running: null,
          games: [game(id: 'g1', title: 'Tsukihime')],
          groups: const [],
          vndbTags: [
            for (var i = 0; i < 60; i++) ('Vndb Tag $i', 60 - i),
          ],
        ),
        online: true,
      ),
    );
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    final sheetView = find.byKey(const ValueKey('filterSheetScroll'));
    final searchField = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.byType(TextField),
    );
    await tester.dragUntilVisible(
      searchField,
      sheetView,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(searchField);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final sheet = tester.widget<DraggableScrollableSheet>(
      find.byType(DraggableScrollableSheet),
    );
    expect(sheet.controller!.size, closeTo(0.95, 0.001));
    final tagsHeading = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text('Tags'),
    );
    expect(tagsHeading, findsOneWidget);
    expect(
      tester.getTopLeft(tagsHeading).dy,
      closeTo(tester.getTopLeft(sheetView).dy, 4),
    );
  });

  testWidgets('game page taps filter the library', (tester) async {
    final lib = _filteredLibrary(
      games: [
        _filteredGame(
          id: 'one',
          title: 'First Game',
          tags: ['Mystery', 'No Such Tag'],
          vndbTags: ['Mystery'],
          developers: ['Dev One'],
        ),
        _filteredGame(
          id: 'two',
          title: 'Second Game',
          developers: ['Dev Two'],
        ),
      ],
      vndbTags: const [('Mystery', 1), ('No Such Tag', 3)],
    );
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
    );
    await openGame(tester, phone.router, 'one');
    await tester.scrollUntilVisible(find.text('Dev One'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dev One'));
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/');
    expect(find.text('First Game'), findsOneWidget);
    expect(find.text('Second Game'), findsNothing);
    expect(find.text('Developer: Dev One'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Remove Developer: Dev One'));
    await tester.pumpAndSettle();
    await openGame(tester, phone.router, 'one');
    await tester.scrollUntilVisible(find.text('Mystery'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mystery'));
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/');
    expect(find.text('First Game'), findsOneWidget);
    expect(find.text('Second Game'), findsNothing);
    expect(find.text('Mystery'), findsOneWidget);
    await openGame(tester, phone.router, 'one');
    await tester.scrollUntilVisible(find.text('No Such Tag'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('No Such Tag'));
    await tester.pumpAndSettle();
    expect(phone.router.state.uri.toString(), '/game/one');
    expect(tester.takeException(), isNull);
  });

  testWidgets('sheet and chips fit a small scaled screen', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final lib = _filteredLibrary(
      games: [
        _filteredGame(
          id: 'kept',
          title: 'Kept Game With A Long Title',
          favourite: true,
          installed: false,
          userTags: ['A Rather Long Own Tag Name'],
          status: 'Playing',
        ),
        _filteredGame(id: 'gone', title: 'Gone Game', adult: true),
      ],
      vndbTags: [
        for (var i = 0; i < 150; i++) ('Vndb Tag Number $i', 150 - i),
      ],
    );
    await pumpPhone(
      tester,
      libraryState: LibraryState(library: lib, online: true),
      extraOverrides: [
        favouritesOnlyProvider.overrideWith((_) => true),
        adultFilterProvider.overrideWith((_) => AdultFilter.hide),
        installedFilterProvider.overrideWith(
          (_) => InstalledFilter.notInstalled,
        ),
        tagIncludeProvider.overrideWith(
          (_) => ['A Rather Long Own Tag Name'],
        ),
        tagExcludeProvider.overrideWith((_) => ['vndb:Vndb Tag Number 1']),
        statusIncludeProvider.overrideWith((_) => ['playing']),
        statusExcludeProvider.overrideWith((_) => ['finished']),
        developerFilterProvider.overrideWith((_) => 'Dev One'),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Kept Game With A Long Title'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final sheetView = find.byKey(const ValueKey('filterSheetScroll'));
    await tester.dragUntilVisible(
      find.descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.text('VNDB tags'),
      ),
      sheetView,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    final searchField = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.byType(TextField),
    );
    await tester.dragUntilVisible(
      searchField,
      sheetView,
      const Offset(0, 200),
    );
    await tester.pumpAndSettle();
    await tester.tap(searchField);
    await tester.pumpAndSettle();
    await tester.enterText(searchField, 'number 1');
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.text('Vndb Tag Number 149'),
      ),
      sheetView,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed quit that cleared the game still starts it', (
    tester,
  ) async {
    final fakePlay = FakePlay()..quitError = const LinkFailed();
    final fakePlayer = FakePlayerClient();
    final games = [
      game(id: 'tsu', title: 'Tsukihime'),
      game(id: 's428', title: '428: Shibuya Scramble'),
    ];
    final phone = await pumpPhone(
      tester,
      libraryState: LibraryState(
        library: library(
          games: games,
          running: const LinkRunning(gameId: 's428', onPhone: true),
        ),
        online: true,
      ),
      player: fakePlayer,
      play: fakePlay,
    );
    phone.library.onRefresh = () {
      phone.library.update(
        LibraryState(library: library(games: games), online: true),
      );
    };
    await openGame(tester, phone.router, 'tsu');
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    expect(fakePlay.quitIds, ['s428']);
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
    expect(find.text('Connection Error'), findsNothing);
  });
}
