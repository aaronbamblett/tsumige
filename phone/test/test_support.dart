// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:tsumige_phone/main.dart';
import 'package:tsumige_phone/src/library/router.dart';
import 'package:tsumige_phone/src/link/link_cache.dart';
import 'package:tsumige_phone/src/link/link_error.dart';
import 'package:tsumige_phone/src/link/link_models.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/link/link_service.dart';
import 'package:tsumige_phone/src/link/paired_pc.dart';
import 'package:tsumige_phone/src/player/player.dart';

LinkGame game({
  required String id,
  String? title,
  bool adult = false,
  bool installed = true,
  String? refusal,
  double? rating = 8.0,
  int playtimeSeconds = 0,
  String? lastPlayedAt,
  String? addedAt,
  String? description = 'A tale.',
  List<String> tags = const ['Mystery'],
  ArtAlignment? coverAlignment,
  ArtAlignment? backgroundAlignment,
}) => LinkGame(
  id: id,
  title: title ?? 'Game $id',
  originalTitle: 'Original $id',
  cover: 'cover-v1',
  coverAlignment: coverAlignment ?? const ArtAlignment(0.5, 0.25),
  background: 'bg-v1',
  backgroundAlignment: backgroundAlignment ?? const ArtAlignment(0.5, 0.12),
  rating: rating,
  votes: 12,
  released: '2021-08-26',
  lengthMinutes: 600,
  developers: const ['Dev One'],
  language: 'English',
  description: description,
  tags: tags,
  status: 'Finished',
  favourite: true,
  adult: adult,
  playtimeSeconds: playtimeSeconds,
  lastPlayedAt: lastPlayedAt,
  addedAt: addedAt ?? '2026-01-01T00:00:00Z',
  installed: installed,
  refusal: refusal,
);

LinkLibrary library({
  List<LinkGame> games = const [],
  List<LinkGroup> groups = const [],
  String pcName = 'My PC',
  LinkRunning? running,
}) => LinkLibrary(
  pcName: pcName,
  running: running,
  games: games,
  groups: groups,
);

class FakeLibraryNotifier extends LibraryNotifier {
  FakeLibraryNotifier(this._state);

  LibraryState _state;
  int refreshes = 0;
  void Function()? onRefresh;
  Duration refreshDelay = Duration.zero;

  @override
  LibraryState build() => _state;

  @override
  Future<void> refresh() async {
    refreshes++;
    if (refreshDelay != Duration.zero) await Future.delayed(refreshDelay);
    onRefresh?.call();
  }

  void update(LibraryState next) {
    _state = next;
    state = next;
  }
}

class FakePairedPc extends PairedPcNotifier {
  FakePairedPc([PairedPc? pc]) : _pc = pc ?? _dummyPc;

  final PairedPc? _pc;

  static PairedPc get _dummyPc => PairedPc(
    phoneId: 'test-phone',
    secret: 'test-secret',
    certificateDer: Uint8List.fromList(const [0]),
    address: '127.0.0.1',
    port: 48170,
    pcName: 'My PC',
    streamHttpPort: 8080,
    streamHttpsPort: 8443,
    streamApp: 'Desktop',
  );

  @override
  PairedPc? build() => _pc;
}

class FakePlayerClient implements PlayerClient {
  FakePlayerClient({this.result = const PlayResult(PlayEnd.ended)});

  PlayResult result;
  Completer<PlayResult>? gate;
  int plays = 0;

  @override
  Future<PlayResult> play(LinkGame game) async {
    plays++;
    if (gate != null) return gate!.future;
    return result;
  }
}

class FakePlay extends PlayController {
  FakePlay()
    : super(
        LinkService(
          store: PairedPcStore(Directory.systemTemp),
          cache: LinkCache(Directory.systemTemp),
          discover: () async => const [],
          allowLoopback: true,
        ),
      );

  final chosen = <String>[];
  final quitIds = <String>[];
  LinkError? chooseError;
  LinkError? quitError;
  Duration chooseDelay = Duration.zero;

  @override
  Future<void> choose(String gameId) async {
    chosen.add(gameId);
    if (chooseDelay != Duration.zero) await Future.delayed(chooseDelay);
    if (chooseError != null) throw chooseError!;
  }

  @override
  Future<void> quit(String gameId) async {
    quitIds.add(gameId);
    if (quitError != null) throw quitError!;
  }

  @override
  Future<LinkRunning?> status() async => null;
}

Future<void> loadTestFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manifest = await rootBundle.loadStructuredData<List<dynamic>>(
    'FontManifest.json',
    (json) async => jsonDecode(json) as List<dynamic>,
  );
  for (final entry in manifest) {
    final family = entry as Map<String, dynamic>;
    final loader = FontLoader(family['family'] as String);
    for (final font in family['fonts'] as List<dynamic>) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

Future<({GoRouter router, FakeLibraryNotifier library})> pumpPhone(
  WidgetTester tester, {
  required LibraryState libraryState,
  FakePlayerClient? player,
  FakePlay? play,
  File? Function(ArtRequest request)? art,
  List<Override> extraOverrides = const [],
}) async {
  final fakeLibrary = FakeLibraryNotifier(libraryState);
  final router = buildPhoneRouter();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        pairedPcProvider.overrideWith(() => FakePairedPc()),
        libraryProvider.overrideWith(() => fakeLibrary),
        artProvider.overrideWith(
          (ref, request) => Future<File?>.value(art?.call(request)),
        ),
        playerClientProvider.overrideWithValue(player ?? FakePlayerClient()),
        playProvider.overrideWithValue(play ?? FakePlay()),
        ...extraOverrides,
      ],
      child: TsumigePhoneApp(router: router),
    ),
  );
  await tester.pumpAndSettle();
  return (router: router, library: fakeLibrary);
}

Future<void> openGame(
  WidgetTester tester,
  GoRouter router,
  String id,
) async {
  router.go('/game/$id');
  await tester.pumpAndSettle();
}

List<String> gridOrder(WidgetTester tester, List<String> titles) {
  final entries = [
    for (final title in titles)
      (title, tester.getTopLeft(find.text(title))),
  ];
  entries.sort((a, b) {
    if ((a.$2.dy - b.$2.dy).abs() > 1) return a.$2.dy.compareTo(b.$2.dy);
    return a.$2.dx.compareTo(b.$2.dx);
  });
  return [for (final entry in entries) entry.$1];
}
