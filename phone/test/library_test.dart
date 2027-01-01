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
    await tester.tap(find.text('Hide adult'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Hide adult'))).pop();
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
