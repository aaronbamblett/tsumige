// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_phone/main.dart';
import 'package:tsumige_phone/src/link/link_error.dart';
import 'package:tsumige_phone/src/link/link_models.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/player/player.dart';

import 'test_support.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('app starts with no providers set', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: TsumigePhoneApp()));
    await tester.pumpAndSettle();
    expect(find.text('Tsumige'), findsOneWidget);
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
    expect(find.text('VNDB rating'), findsOneWidget);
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
            game(id: 'a', title: 'Aardvark', rating: 7.0),
            game(id: 'm', title: 'Mango', rating: 9.0),
            game(id: 'k', title: 'Kiwi', rating: 8.5),
            game(id: 'z', title: 'Zebra', rating: 8.0),
          ],
        ),
        online: true,
      ),
    );
    expect(gridOrder(tester, titles), ['Mango', 'Kiwi', 'Zebra', 'Aardvark']);
    await tester.tap(find.text('VNDB rating'));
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
    await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide adult'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Not installed'),
      100,
      scrollable: find.ancestor(
        of: find.text('Not installed'),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not installed'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Not installed'))).pop();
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
    await pumpPhone(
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
    expect(find.text('Tsukihime'), findsOneWidget);
    expect(find.text('Umineko'), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Umineko'), findsOneWidget);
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

  testWidgets('game page resume skips choose and quit asks first', (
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
    expect(fakePlay.chosen, isEmpty);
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
    expect(fakePlayer.quits, 1);
    expect(phone.library.refreshes, 2);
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
    expect(fakePlayer.quits, 0);
    expect(fakePlayer.plays, 0);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quit and start'));
    await tester.pumpAndSettle();
    expect(fakePlayer.quits, 1);
    expect(fakePlay.chosen, ['tsu']);
    expect(fakePlayer.plays, 1);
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

  testWidgets('a refused choose shows the PC text and refreshes', (
    tester,
  ) async {
    final fakePlay = FakePlay()
      ..chooseError = const LinkNotPlayable('Nope.');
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
}
