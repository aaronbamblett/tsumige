// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_phone/src/phone_theme.dart';
import 'package:tsumige_phone/src/library/cover_image.dart';
import 'package:tsumige_phone/src/library/library_preferences.dart';
import 'package:tsumige_phone/src/library/library_query.dart';
import 'package:tsumige_phone/src/library/router.dart';
import 'package:tsumige_phone/src/player/player.dart';
import 'package:tsumige_phone/src/link/link_cache.dart';
import 'package:tsumige_phone/src/link/link_models.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';

import 'shot_support.dart';
import 'test_support.dart';

const _shotKey = ValueKey('shot');

File? _shotArt(ArtRequest request) {
  String name;
  if (request.gameId == 'tsukihime') {
    name = request.kind == ArtKind.background ? 'tsukihime-hero' : 'tsukihime';
  } else if (request.gameId == 'higurashi' ||
      request.gameId.startsWith('hugu')) {
    name = 'higurashi';
  } else {
    name = request.gameId;
  }
  final file = File('${shotsArtDir.path}/$name.jpg');
  return file.existsSync() ? file : null;
}

LinkGame _shotGame({
  required String id,
  required String title,
  required double rating,
  String? lastPlayedAt,
  List<String> userTags = const [],
  List<String> vndbTags = const [],
  String? status = 'Finished',
  bool favourite = false,
  bool adult = false,
}) => LinkGame(
  id: id,
  title: title,
  originalTitle: null,
  cover: 'cover-v1',
  coverAlignment: const ArtAlignment(0.5, 0.25),
  background: 'cover-v1',
  backgroundAlignment: const ArtAlignment(0.5, 0.12),
  rating: rating,
  votes: 1200,
  released: '2021-08-26',
  lengthMinutes: 600,
  developers: const ['Dev One'],
  language: 'English',
  description: null,
  tags: const [],
  userTags: userTags,
  vndbTags: vndbTags,
  status: status,
  favourite: favourite,
  adult: adult,
  playtimeSeconds: 0,
  lastPlayedAt: lastPlayedAt,
  addedAt: '2026-01-01T00:00:00Z',
  installed: true,
  refusal: null,
);

LinkLibrary _shotLibrary({LinkRunning? running}) {
  final now = DateTime.now();
  final yesterday = DateTime(
    now.year,
    now.month,
    now.day,
  ).subtract(const Duration(hours: 12));
  final games = [
    LinkGame(
      id: 'tsukihime',
      title: 'TSUKIHIME -A piece of blue glass moon-',
      originalTitle: '月姫 -A piece of blue glass moon-',
      cover: 'cover-v1',
      coverAlignment: const ArtAlignment(0.5, 0.25),
      background: 'bg-v1',
      backgroundAlignment: const ArtAlignment(0.5, 0.12),
      rating: 8.8,
      votes: 3020,
      released: '2021-08-26',
      lengthMinutes: 3600,
      developers: const ['TYPE-MOON'],
      language: 'Japanese',
      description:
          "The first half of the remake of Type-Moon's classic doujin game Tsukihime, featuring a rewritten scenario with major differences in its setting and plot, as well as several new characters.",
      tags: const [
        'Protagonist with Glasses',
        'Modern Day Tokyo',
        'Hint Corner',
        'Urban Fantasy',
        'NVL',
      ],
      userTags: const ['Cozy Nights'],
      vndbTags: const ['Urban Fantasy', 'NVL'],
      status: 'Playing',
      favourite: true,
      adult: false,
      playtimeSeconds: 91080,
      lastPlayedAt: yesterday.toIso8601String(),
      addedAt: '2026-01-01T00:00:00Z',
      installed: true,
      refusal: null,
    ),
    _shotGame(
      id: 'umineko',
      title: 'Umineko',
      rating: 9.6,
      vndbTags: const ['Horror'],
      favourite: true,
    ),
    _shotGame(
      id: 'higurashi',
      title: 'Higurashi',
      rating: 9.5,
      vndbTags: const ['Horror'],
      status: 'Dropped',
    ),
    _shotGame(id: 'morgana', title: 'The House in Fata Morgana', rating: 8.7),
    _shotGame(id: 'mahoyo', title: 'Witch on the Holy Night', rating: 8.6),
    _shotGame(id: 'rewrite', title: 'Rewrite+', rating: 8.5),
    _shotGame(
      id: 'summer',
      title: 'Summer Pockets',
      rating: 8.4,
      userTags: const ['Cozy Nights'],
    ),
    _shotGame(id: 'ever17', title: 'Ever17', rating: 8.3),
    _shotGame(id: 's428', title: '428: Shibuya Scramble', rating: 8.2),
    _shotGame(
      id: 'chaoschild',
      title: 'Chaos;Child',
      rating: 8.1,
      adult: true,
    ),
    _shotGame(id: 'stella', title: 'Stella of The End', rating: 8.0),
    _shotGame(id: 'sg0', title: 'Steins;Gate 0', rating: 7.9),
    for (var i = 2; i <= 8; i++)
      _shotGame(id: 'hugu$i', title: 'Higurashi Arc $i', rating: 7.0),
  ];
  return LinkLibrary(
    pcName: 'My PC',
    running: running,
    games: games,
    vndbTags: const [
      ('Urban Fantasy', 4),
      ('NVL', 3),
      ('Horror', 2),
      ('Mystery', 1),
    ],
    groups: const [
      LinkGroup(
        id: 'higu',
        name: 'Higurashi When They Cry Hou',
        memberIds: [
          'higurashi',
          'hugu2',
          'hugu3',
          'hugu4',
          'hugu5',
          'hugu6',
          'hugu7',
          'hugu8',
        ],
      ),
    ],
  );
}

Future<GoRouter> _pumpShot(
  WidgetTester tester,
  String tag,
  LibraryState state, {
  List<Override> extraOverrides = const [],
}) async {
  final router = buildPhoneRouter();
  final theme = phoneTheme();
  await tester.pumpWidget(
    ProviderScope(
      key: ValueKey('shot-$tag'),
      overrides: [
        pairedPcProvider.overrideWith(() => FakePairedPc()),
        libraryProvider.overrideWith(() => FakeLibraryNotifier(state)),
        artProvider.overrideWith(
          (ref, request) => Future<File?>.value(_shotArt(request)),
        ),
        playerClientProvider.overrideWithValue(FakePlayerClient()),
        playProvider.overrideWithValue(FakePlay()),
        ...extraOverrides,
      ],
      child: RepaintBoundary(
        key: _shotKey,
        child: MaterialApp.router(
          routerConfig: router,
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          debugShowCheckedModeBanner: false,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _warmArt(WidgetTester tester) async {
  const config = ImageConfiguration();
  await tester.runAsync(() async {
    Future<void> loadProvider(ImageProvider provider) async {
      final stream = provider.resolve(config);
      final completer = Completer<void>();
      late final ImageStreamListener listener;
      void done() {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete();
      }

      listener = ImageStreamListener(
        (image, _) => done(),
        onError: (error, stack) => done(),
      );
      stream.addListener(listener);
      await completer.future;
    }

    Future<void> load(String name, String version, int width, int height) async {
      final file = File('${shotsArtDir.path}/$name.jpg');
      if (!await file.exists()) return;
      await loadProvider(
        coverArtImage(
          file: file,
          version: version,
          cacheWidth: width,
          cacheHeight: height,
        ),
      );
    }

    const covers = [
      'tsukihime',
      'umineko',
      'higurashi',
      'morgana',
      'mahoyo',
      'rewrite',
      'summer',
      'ever17',
      's428',
      'chaoschild',
      'stella',
      'sg0',
    ];
    for (final id in covers) {
      await load(id, 'cover-v1', 237, 356);
    }
    await load('tsukihime-hero', 'bg-v1', 760, 344);
    await load('tsukihime-hero', 'bg-v1', 824, 860);
    await load('tsukihime-hero', 'bg-v1', 915, 247);
    await loadProvider(
      const AssetImage(
        'packages/tsumige_shared/assets/icon/tsumige_mark.png',
      ),
    );
  });
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadShotFonts);

  testWidgets(
    'shots',
    tags: ['shots'],
    skip: !shotsEnabled,
    (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await _warmArt(tester);

      var router = await _pumpShot(
        tester,
        'library',
        LibraryState(library: _shotLibrary(), online: true),
      );
      await captureShot(tester, 'library');

      router.go('/game/tsukihime');
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(915, 412);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpAndSettle();
      await captureShot(tester, 'game-landscape', pixelRatio: 1);
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2.0;
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('VNDB tags'), 200);
      await tester.pumpAndSettle();
      await captureShot(tester, 'game');

      router = await _pumpShot(
        tester,
        'running',
        LibraryState(
          library: _shotLibrary(
            running: const LinkRunning(gameId: 'tsukihime', onPhone: true),
          ),
          online: true,
        ),
      );
      router.go('/game/tsukihime');
      await tester.pumpAndSettle();
      await captureShot(tester, 'running');

      await _pumpShot(
        tester,
        'offline',
        LibraryState(library: _shotLibrary(), online: false),
      );
      await captureShot(tester, 'offline');

      router = await _pumpShot(
        tester,
        'switch',
        LibraryState(
          library: _shotLibrary(
            running: const LinkRunning(gameId: 's428', onPhone: true),
          ),
          online: true,
        ),
      );
      router.go('/game/tsukihime');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      await captureShot(tester, 'switch');

      await _pumpShot(
        tester,
        'filters',
        LibraryState(library: _shotLibrary(), online: true),
      );
      await tester.tap(find.byIcon(FluentIcons.filter_24_regular));
      await tester.pumpAndSettle();
      await captureShot(tester, 'sheet');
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
      await tester.enterText(searchField, 'o');
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.text('VNDB tags'),
        ),
        sheetView,
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await captureShot(tester, 'tags');

      await _pumpShot(
        tester,
        'filtered',
        LibraryState(library: _shotLibrary(), online: true),
        extraOverrides: [
          tagIncludeProvider.overrideWith((_) => ['Cozy Nights']),
          tagExcludeProvider.overrideWith((_) => ['vndb:Horror']),
          adultFilterProvider.overrideWith((_) => AdultFilter.hide),
        ],
      );
      await captureShot(tester, 'library');
    },
  );
}
