// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/main.dart';
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/launch/game_runner.dart';
import 'package:tsumige/src/core/launch/launch_command.dart';
import 'package:tsumige/src/core/launch/process_table.dart';
import 'package:tsumige/src/core/covers.dart' as core;
import 'package:tsumige/src/core/launch/session_recorder.dart';
import 'package:tsumige/src/core/model.dart' as core;
import 'package:tsumige/src/core/phone_play.dart';
import 'package:tsumige/src/core/paths.dart' as core;
import 'package:tsumige/src/core/vndb.dart' as core;
import 'package:tsumige/src/features/library/data/library_repository.dart';
import 'package:tsumige/src/features/library/domain/cover_source.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/library/domain/running_games.dart';
import 'package:tsumige/src/utils/platform/platform_runtime.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

class FakeRepository implements LibraryRepository {
  FakeRepository(this.games);

  final List<core.Game> games;
  var loads = 0;
  var saves = 0;

  @override
  Future<core.LoadedLibrary> load() async {
    loads++;
    return core.LoadedLibrary(library: core.Library(games: games));
  }

  @override
  Future<void> save(core.LoadedLibrary loaded) async {
    saves++;
  }

  @override
  Future<core.VndbRefreshReport> refreshVndbData(core.LoadedLibrary loaded) async =>
      const core.VndbRefreshReport();

  @override
  Future<core.ThumbReport> ensureThumbnails(core.Library library) async =>
      core.ThumbReport();
}

class _FakeStore implements SessionStore {
  _FakeStore(this.repository);

  final FakeRepository repository;

  @override
  Future<core.LoadedLibrary> load() => repository.load();

  @override
  Future<void> save(core.LoadedLibrary loaded) => repository.save(loaded);
}

class _NeverStarter implements ProcessStarter {
  @override
  Future<StartedProcess> start(LaunchCommand command, File log) =>
      throw StateError('must not start a real process');
}

class _EmptyTable implements ProcessTable {
  @override
  Future<List<int>> pidsWithEnv(String key, String value) async => [];
}

class FakeRunner extends GameRunner {
  FakeRunner({core.DataDir? dir, FakeRepository? repo})
      : super(
          dir: dir ?? core.DataDir('fake'),
          store: _FakeStore(repo ?? FakeRepository([])),
          starter: _NeverStarter(),
          processTable: _EmptyTable(),
        );

  final calls =
      <({core.Game game, String? overrideExe, PhoneScreen? phoneScreen})>[];
  Completer<void>? gate;
  Future<void> Function(void Function(LaunchPhase) emit)? script;
  LaunchResult nextResult = LaunchResult(
    logFile: File('fake.log'),
    exitCode: 0,
    quickFailure: false,
  );

  @override
  Future<LaunchResult> launch(
    core.Game game,
    LaunchDefaults defaults, {
    String? overrideExe,
    String? umuRunPath,
    bool flatpakSteam = false,
    PhoneScreen? phoneScreen,
    void Function(LaunchPhase)? onPhase,
    void Function()? onSessionRecorded,
  }) async {
    calls.add((
      game: game,
      overrideExe: overrideExe,
      phoneScreen: phoneScreen,
    ));
    void emit(LaunchPhase phase) => onPhase?.call(phase);
    try {
      if (script != null) {
        await script!(emit);
      } else {
        emit(LaunchPhase.starting);
        emit(LaunchPhase.running);
        final pending = gate;
        if (pending != null) await pending.future;
      }
    } finally {
      emit(LaunchPhase.ended);
    }
    return nextResult;
  }
}

class FakePhoneSelection extends PhoneSelection {
  FakePhoneSelection() : super(dir: core.DataDir('fake'));

  String? next;
  var takes = 0;

  @override
  Future<String?> take() async {
    takes++;
    final gameId = next;
    next = null;
    return gameId;
  }
}

class FakePhoneHost extends PhoneScreenHost {
  FakePhoneHost() : super(dir: core.DataDir('fake'));

  Object? installError;
  var installs = 0;

  @override
  Future<String> install(String scriptText) async {
    installs++;
    final error = installError;
    if (error != null) throw error;
    return scriptPath;
  }

  var attachCalls = 0;
  int attachResult = 0;
  Completer<int>? attachGate;

  @override
  Future<int> attach() async {
    attachCalls++;
    final gate = attachGate;
    if (gate != null) return gate.future;
    return attachResult;
  }

  var closeCalls = 0;
  bool closeResult = true;

  @override
  Future<bool> closeGame() async {
    closeCalls++;
    return closeResult;
  }

  bool running = false;
  final ended = Completer<void>();

  @override
  Future<bool> gameRunning() async => running;

  @override
  Future<void> gameEnded() => ended.future;

  var releaseCalls = 0;
  bool releaseResult = true;

  @override
  Future<bool> releaseGame() async {
    releaseCalls++;
    return releaseResult;
  }
}

class _FailingRepository extends FakeRepository {
  _FailingRepository() : super(const []);

  @override
  Future<core.LoadedLibrary> load() async =>
      throw StateError('library is corrupt');
}

Future<ProviderContainer> launchContainer(
  FakeRunner runner, {
  LibraryRepository? repo,
  List<core.Game> games = const [],
  FakePhoneSelection? selection,
  FakePhoneHost? phoneHost,
  Future<void> Function(Future<void>, Duration)? phoneSlotWait,
  Directory? dataDir,
}) async {
  SharedPreferences.setMockInitialValues({});
  final temp = dataDir ??
      Directory.systemTemp.createTempSync('tsumige_launch_test_');
  if (dataDir == null) addTearDown(() => temp.deleteSync(recursive: true));
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider
        .overrideWithValue(await SharedPreferences.getInstance()),
    dataDirProvider.overrideWithValue(core.DataDir(temp.path)),
    libraryRepositoryProvider
        .overrideWithValue(repo ?? FakeRepository(games)),
    gameRunnerProvider.overrideWithValue(runner),
    umuRunPathProvider.overrideWithValue('/usr/bin/umu-run'),
    flatpakSteamDetectorProvider.overrideWithValue((_) async => false),
    phoneSelectionProvider
        .overrideWithValue(selection ?? FakePhoneSelection()),
    phoneScreenHostProvider.overrideWithValue(phoneHost ?? FakePhoneHost()),
    phoneScriptLoaderProvider
        .overrideWithValue(() async => '#!/bin/bash\n'),
    if (phoneSlotWait != null)
      phoneSlotWaitProvider.overrideWithValue(phoneSlotWait),
  ]);
  addTearDown(container.dispose);
  return container;
}

Future<String?> noPick(core.Game _) async => null;
Future<String?> pickPatch(core.Game _) async => '/games/g/patch.exe';

Future<Directory> pumpLaunch(
  WidgetTester tester,
  List<core.Game> games, {
  String? umu,
  Future<String?> Function(core.Game)? picker,
  FakeRunner? runner,
  HostPlatform? platform,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('window_manager'),
    (call) async {
      if (call.method == 'isMaximized') return false;
      return null;
    },
  );
  final temp = Directory.systemTemp.createTempSync('tsumige_launch_test_');
  addTearDown(() => temp.deleteSync(recursive: true));
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
      dataDirProvider.overrideWithValue(core.DataDir(temp.path)),
      libraryRepositoryProvider
          .overrideWithValue(FakeRepository(games)),
      coverExistsProvider.overrideWithValue((_) => false),
      gameRunnerProvider.overrideWithValue(runner ?? FakeRunner()),
      umuRunPathProvider.overrideWithValue(umu),
      flatpakSteamDetectorProvider.overrideWithValue((_) async => false),
      exePickerProvider.overrideWithValue(picker ?? noPick),
      if (platform != null) hostPlatformProvider.overrideWithValue(platform),
    ],
    child: const TsumigeApp(),
  ));
  await tester.pump();
  await tester.pump();
  return temp;
}

Future<void> openPane(WidgetTester tester, String title) async {
  await tester.tap(find.text(title).first);
  await tester.pump();
  await tester.pump();
}

Future<void> openLaunchTab(WidgetTester tester) async {
  await tester.tap(find.descendant(
    of: find.byType(TabBar),
    matching: find.text('Launch'),
  ));
  await tester.pumpAndSettle();
}

Finder launchButton() => find.widgetWithText(BrandButton, 'Play');
Finder runningButton() => find.widgetWithText(BrandButton, 'Running');

String launchTooltip(WidgetTester tester) {
  final tip = find.ancestor(of: launchButton(), matching: find.byType(Tooltip));
  return tester.widget<Tooltip>(tip).message ?? '';
}

core.Game nativeGame(String id, String title, {String? exe}) => core.Game(
      id: id,
      title: title,
      launch: core.LaunchOverrides(
          mode: core.LaunchMode.native, executable: exe),
    );

core.Game protonGame(String id, String title) => core.Game(
      id: id,
      title: title,
      launch: core.LaunchOverrides(
        mode: core.LaunchMode.proton,
        executable: '/games/g/game.exe',
      ),
    );

core.Game steamGame(String id, String title) => core.Game(
      id: id,
      title: title,
      launch: core.LaunchOverrides(
          mode: core.LaunchMode.steam, steamAppId: 1230140),
    );

Finder launchingButton() => find.widgetWithText(BrandButton, 'Launching…');

void main() {
  testWidgets('launch is disabled with no executable set', (tester) async {
    await pumpLaunch(tester, [nativeGame('g1', 'Alpha')]);
    await openPane(tester, 'Alpha');
    expect(tester.widget<BrandButton>(launchButton()).onPressed, isNull);
    expect(launchTooltip(tester), 'No game file set');
    expect(find.text('Run EXE inside prefix…'), findsNothing);
  });

  testWidgets('launch is disabled when the steam app id is missing',
      (tester) async {
    await pumpLaunch(tester, [
      core.Game(
        id: 'g1',
        title: 'Alpha',
        launch: core.LaunchOverrides(mode: core.LaunchMode.steam),
      ),
    ]);
    await openPane(tester, 'Alpha');
    expect(tester.widget<BrandButton>(launchButton()).onPressed, isNull);
    expect(launchTooltip(tester), 'Steam App ID is not set');
  });

  testWidgets('proton launch is disabled without umu-run', (tester) async {
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')], umu: null);
    await openPane(tester, 'Alpha');
    expect(tester.widget<BrandButton>(launchButton()).onPressed, isNull);
    expect(launchTooltip(tester), 'umu-run not found on PATH');
    expect(find.text('Run EXE inside prefix…'), findsNothing);
    await openLaunchTab(tester);
    expect(find.text('Run EXE inside prefix…'), findsOneWidget);
  });

  testWidgets('proton launch is enabled with umu-run', (tester) async {
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run');
    await openPane(tester, 'Alpha');
    expect(
        tester.widget<BrandButton>(launchButton()).onPressed, isNotNull);
  });

  testWidgets('a game with no mode launches as Proton', (tester) async {
    await pumpLaunch(tester, [
      core.Game(
        id: 'g1',
        title: 'Alpha',
        launch: core.LaunchOverrides(executable: '/games/g/game.exe'),
      ),
    ], umu: '/usr/bin/umu-run');
    await openPane(tester, 'Alpha');
    expect(tester.widget<BrandButton>(launchButton()).onPressed, isNotNull);
    expect(find.text('Run EXE inside prefix…'), findsNothing);
    await openLaunchTab(tester);
    expect(find.text('Run EXE inside prefix…'), findsOneWidget);
  });

  testWidgets('the footer holds only Play, not run-exe', (tester) async {
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run');
    await openPane(tester, 'Alpha');
    expect(launchButton(), findsOneWidget);
    expect(find.text('Run EXE inside prefix…'), findsNothing);
  });

  testWidgets('pressing launch calls the runner once', (tester) async {
    final runner = FakeRunner();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner);
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(runner.calls, hasLength(1));
    expect(runner.calls.single.game.id, 'g1');
    expect(runner.calls.single.overrideExe, isNull);
  });

  testWidgets('a recorded session reloads the library', (tester) async {
    final runner = FakeRunner()
      ..nextResult = LaunchResult(
        logFile: File('fake.log'),
        exitCode: 0,
        quickFailure: false,
        sessionSeconds: 90,
      );
    FakeRepository? repo;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async {
        if (call.method == 'isMaximized') return false;
        return null;
      },
    );
    final temp = Directory.systemTemp.createTempSync('tsumige_launch_test_');
    addTearDown(() => temp.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    repo = FakeRepository([protonGame('g1', 'Alpha')]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider
            .overrideWithValue(await SharedPreferences.getInstance()),
        dataDirProvider.overrideWithValue(core.DataDir(temp.path)),
        libraryRepositoryProvider.overrideWithValue(repo),
        coverExistsProvider.overrideWithValue((_) => false),
        gameRunnerProvider.overrideWithValue(runner),
        umuRunPathProvider.overrideWithValue('/usr/bin/umu-run'),
        exePickerProvider.overrideWithValue(noPick),
      ],
      child: const TsumigeApp(),
    ));
    await tester.pump();
    await tester.pump();
    final before = repo.loads;
    await tester.tap(find.text('Alpha').first);
    await tester.pump();
    await tester.pump();
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(repo.loads, greaterThan(before));
  });

  testWidgets('a macOS Steam launch says playtime is not tracked',
      (tester) async {
    final runner = FakeRunner()
      ..nextResult = LaunchResult(
        logFile: File('/tmp/x/Steam.log'),
        exitCode: 0,
        quickFailure: false,
        startedInSteam: true,
      );
    await pumpLaunch(tester, [steamGame('g1', 'Alpha')],
        runner: runner, platform: const HostPlatform(HostOs.macos));
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(steamUntrackedOnMacOSMessage), findsOneWidget);
    expect(launchButton(), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a quick failure toasts the log path', (tester) async {
    final runner = FakeRunner()
      ..nextResult = LaunchResult(
        logFile: File('/tmp/x/Test-Game.log'),
        exitCode: 1,
        quickFailure: true,
      );
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner);
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('exited right away'), findsOneWidget);
    expect(find.textContaining('/tmp/x/Test-Game.log'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('while running, the button reads Running', (tester) async {
    final runner = FakeRunner()..gate = Completer<void>();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner);
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(runningButton(), findsOneWidget);
    final tip = find.ancestor(of: runningButton(), matching: find.byType(Tooltip));
    expect(tester.widget<Tooltip>(tip).message, 'Running');
    expect(tester.widget<BrandButton>(runningButton()).onPressed, isNull);
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(launchButton(), findsOneWidget);
  });

  testWidgets('native shows Running while the process lives', (tester) async {
    final runner = FakeRunner()..gate = Completer<void>();
    await pumpLaunch(
        tester,
        [nativeGame('g1', 'Alpha', exe: '/games/g/start.sh')],
        runner: runner);
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(runningButton(), findsOneWidget);
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(launchButton(), findsOneWidget);
  });

  testWidgets(
      'a launch that ends after the pane was closed and reopened ends as Play',
      (tester) async {
    final runner = FakeRunner()..gate = Completer<void>();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner);
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(runningButton(), findsOneWidget);
    // Closing the pane drops every listener on the launch providers. The
    // game keeps running; reopening must still show it as running, and the
    // exit must clear it back to Launch.
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(BrandButton), findsNothing);
    await openPane(tester, 'Alpha');
    await tester.pump();
    expect(runningButton(), findsOneWidget);
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(launchButton(), findsOneWidget);
  });

  testWidgets(
      'steam shows Launching… until the process appears, then Running',
      (tester) async {
    final runner = FakeRunner();
    final appear = Completer<void>();
    final exit = Completer<void>();
    runner.script = (emit) async {
      emit(LaunchPhase.starting);
      await appear.future;
      emit(LaunchPhase.running);
      await exit.future;
    };
    await pumpLaunch(tester, [steamGame('g1', 'Demo')],
        umu: '/usr/bin/umu-run', runner: runner);
    await openPane(tester, 'Demo');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(launchingButton(), findsOneWidget);
    expect(
        tester.widget<BrandButton>(launchingButton()).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(runningButton(), findsNothing);
    appear.complete();
    await tester.pump();
    await tester.pump();
    expect(runningButton(), findsOneWidget);
    expect(launchingButton(), findsNothing);
    exit.complete();
    await tester.pump();
    await tester.pump();
    expect(launchButton(), findsOneWidget);
  });

  testWidgets('a runner error returns the button to Play', (tester) async {
    final runner = FakeRunner();
    runner.script = (_) async => throw StateError('boom');
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner);
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(launchButton(), findsOneWidget);
    expect(find.textContaining('Failed to launch'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('run-exe with a cancelled picker does nothing', (tester) async {
    final runner = FakeRunner();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner, picker: noPick);
    await openPane(tester, 'Alpha');
    await openLaunchTab(tester);
    await tester.ensureVisible(find.text('Run EXE inside prefix…'));
    await tester.tap(find.text('Run EXE inside prefix…'));
    await tester.pump();
    await tester.pump();
    expect(runner.calls, isEmpty);
  });

  testWidgets('run-exe launches the picked file as an override',
      (tester) async {
    final runner = FakeRunner();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner, picker: pickPatch);
    await openPane(tester, 'Alpha');
    await openLaunchTab(tester);
    await tester.ensureVisible(find.text('Run EXE inside prefix…'));
    await tester.tap(find.text('Run EXE inside prefix…'));
    await tester.pump();
    await tester.pump();
    expect(runner.calls, hasLength(1));
    expect(runner.calls.single.overrideExe, '/games/g/patch.exe');
  });

  testWidgets('the umu banner shows when proton is used and umu is missing',
      (tester) async {
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')], umu: null);
    expect(
      find.text(
          "umu-run was not found on PATH, so Proton games can't launch."),
      findsOneWidget,
    );
  });

  testWidgets('no umu banner when umu-run is present', (tester) async {
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run');
    expect(
      find.text(
          "umu-run was not found on PATH, so Proton games can't launch."),
      findsNothing,
    );
  });

  testWidgets('leftover markers recover with a toast on startup',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async {
        if (call.method == 'isMaximized') return false;
        return null;
      },
    );
    final temp = Directory.systemTemp.createTempSync('tsumige_launch_test_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final running =
        Directory('${temp.path}/running')..createSync(recursive: true);
    final started = DateTime.utc(2026, 10, 17, 12).toIso8601String();
    final seen = DateTime.utc(2026, 10, 17, 12, 5).toIso8601String();
    File('${running.path}/g1.json').writeAsStringSync(
        '{"started_at":"$started","last_seen":"$seen"}');
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider
            .overrideWithValue(await SharedPreferences.getInstance()),
        dataDirProvider.overrideWithValue(core.DataDir(temp.path)),
        libraryRepositoryProvider.overrideWithValue(
            FakeRepository([core.Game(id: 'g1', title: 'Alpha')])),
        coverExistsProvider.overrideWithValue((_) => false),
        gameRunnerProvider.overrideWithValue(FakeRunner()),
        umuRunPathProvider.overrideWithValue('/usr/bin/umu-run'),
        exePickerProvider.overrideWithValue(noPick),
      ],
      child: const TsumigeApp(),
    ));
    await tester.pump();
    await tester.pump();
    // Recovery does real file IO, which only completes while the real event
    // loop runs; alternate frames with short real-async windows.
    for (var i = 0;
        i < 50 &&
            find.text('Recovered 1 play session').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    expect(find.text('Recovered 1 play session'), findsOneWidget);
    expect(File('${running.path}/g1.json').existsSync(), isFalse);
    await tester.pump(const Duration(seconds: 6));
  });

  test('playById returns 0 when the game runs and ends', () async {
    final runner = FakeRunner();
    final container =
        await launchContainer(runner, games: [protonGame('g1', 'Alpha')]);
    expect(await container.read(launchActionsProvider).playById('g1'), 0);
    expect(runner.calls.single.game.id, 'g1');
  });

  test('playById returns 0 for a non-zero exit that is not a quick failure',
      () async {
    final runner = FakeRunner()
      ..nextResult = LaunchResult(
        logFile: File('fake.log'),
        exitCode: 1,
        quickFailure: false,
      );
    final container =
        await launchContainer(runner, games: [protonGame('g1', 'Alpha')]);
    expect(await container.read(launchActionsProvider).playById('g1'), 0);
  });

  test('playById returns 1 for a quick failure', () async {
    final runner = FakeRunner()
      ..nextResult = LaunchResult(
        logFile: File('fake.log'),
        exitCode: 1,
        quickFailure: true,
      );
    final container =
        await launchContainer(runner, games: [protonGame('g1', 'Alpha')]);
    expect(await container.read(launchActionsProvider).playById('g1'), 1);
  });

  test('playById returns 1 when the launch config is rejected', () async {
    final runner = FakeRunner()
      ..script = (_) async => throw const LaunchConfigError('umu-run missing');
    final container =
        await launchContainer(runner, games: [protonGame('g1', 'Alpha')]);
    expect(await container.read(launchActionsProvider).playById('g1'), 1);
  });

  test('playById returns 3 for an unknown game id', () async {
    final runner = FakeRunner();
    final container =
        await launchContainer(runner, games: [protonGame('g1', 'Alpha')]);
    expect(await container.read(launchActionsProvider).playById('nope'), 3);
    expect(runner.calls, isEmpty);
  });

  test('playById returns 3 when the library cannot load', () async {
    final runner = FakeRunner();
    final container =
        await launchContainer(runner, repo: _FailingRepository());
    expect(await container.read(launchActionsProvider).playById('g1'), 3);
    expect(runner.calls, isEmpty);
  });

  test('two simultaneous playById calls start the game once', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final container =
        await launchContainer(runner, games: [protonGame('g1', 'Alpha')]);
    final actions = container.read(launchActionsProvider);
    final first = actions.playById('g1');
    final second = actions.playById('g1');
    while (runner.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    runner.gate!.complete();
    expect(await Future.wait([first, second]), [0, 0]);
    expect(runner.calls, hasLength(1));
  });

  testWidgets('playById while a UI launch runs waits for it and starts nothing',
      (tester) async {
    final runner = FakeRunner()..gate = Completer<void>();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(TsumigeApp)));
    for (var i = 0;
        i < 50 && !container.read(startupRecoveryProvider).hasValue;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await openPane(tester, 'Alpha');
    await tester.tap(launchButton());
    await tester.pump();
    await tester.pump();
    expect(runner.calls, hasLength(1));
    var code = -1;
    unawaited(container
        .read(launchActionsProvider)
        .playById('g1')
        .then((value) => code = value));
    await tester.pump();
    await tester.pump();
    expect(runner.calls, hasLength(1));
    expect(code, -1);
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(code, 0);
    expect(runner.calls, hasLength(1));
  });

  testWidgets('playById recovers before launching and only once with the screen',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async {
        if (call.method == 'isMaximized') return false;
        return null;
      },
    );
    final temp = Directory.systemTemp.createTempSync('tsumige_launch_test_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final running =
        Directory('${temp.path}/running')..createSync(recursive: true);
    final started = DateTime.utc(2026, 10, 17, 12).toIso8601String();
    final seen = DateTime.utc(2026, 10, 17, 12, 5).toIso8601String();
    final marker = File('${running.path}/g1.json')
      ..writeAsStringSync('{"started_at":"$started","last_seen":"$seen"}');
    var markerAtLaunch = true;
    final runner = FakeRunner()
      ..script = (_) async {
        markerAtLaunch = marker.existsSync();
      };
    final repo = FakeRepository([protonGame('g1', 'Alpha')]);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider
            .overrideWithValue(await SharedPreferences.getInstance()),
        dataDirProvider.overrideWithValue(core.DataDir(temp.path)),
        libraryRepositoryProvider.overrideWithValue(repo),
        coverExistsProvider.overrideWithValue((_) => false),
        gameRunnerProvider.overrideWithValue(runner),
        umuRunPathProvider.overrideWithValue('/usr/bin/umu-run'),
        exePickerProvider.overrideWithValue(noPick),
      ],
      child: const TsumigeApp(),
    ));
    await tester.pump();
    await tester.pump();
    for (var i = 0;
        i < 50 &&
            find.text('Recovered 1 play session').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    expect(find.text('Recovered 1 play session'), findsOneWidget);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(TsumigeApp)));
    final code = await tester.runAsync(
        () => container.read(launchActionsProvider).playById('g1'));
    expect(code, 0);
    expect(markerAtLaunch, isFalse);
    expect(repo.saves, 1);
    expect(runner.calls, hasLength(1));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('playById while the exe picker is open starts nothing',
      (tester) async {
    final runner = FakeRunner();
    final picked = Completer<String?>();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run',
        runner: runner,
        picker: (_) => picked.future);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(TsumigeApp)));
    for (var i = 0;
        i < 50 && !container.read(startupRecoveryProvider).hasValue;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await openPane(tester, 'Alpha');
    await openLaunchTab(tester);
    await tester.ensureVisible(find.text('Run EXE inside prefix…'));
    await tester.tap(find.text('Run EXE inside prefix…'));
    await tester.pump();
    await tester.pump();
    final code = await tester.runAsync(
        () => container.read(launchActionsProvider).playById('g1'));
    expect(code, 1);
    expect(runner.calls, isEmpty);
    picked.complete(null);
    await tester.pump();
    await tester.pump();
    expect(runner.calls, isEmpty);
  });

  testWidgets('playById while a run-exe-in-prefix run is active starts nothing',
      (tester) async {
    final runner = FakeRunner()..gate = Completer<void>();
    await pumpLaunch(tester, [protonGame('g1', 'Alpha')],
        umu: '/usr/bin/umu-run', runner: runner, picker: pickPatch);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(TsumigeApp)));
    for (var i = 0;
        i < 50 && !container.read(startupRecoveryProvider).hasValue;
        i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await openPane(tester, 'Alpha');
    await openLaunchTab(tester);
    await tester.ensureVisible(find.text('Run EXE inside prefix…'));
    await tester.tap(find.text('Run EXE inside prefix…'));
    await tester.pump();
    await tester.pump();
    expect(runner.calls, hasLength(1));
    expect(runner.calls.single.overrideExe, '/games/g/patch.exe');
    final code = await tester.runAsync(
        () => container.read(launchActionsProvider).playById('g1'));
    expect(code, 1);
    expect(runner.calls, hasLength(1));
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(runner.calls, hasLength(1));
  });

  test('playOnPhone runs the chosen game at the phone size', () async {
    final runner = FakeRunner();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    final code = await container
        .read(launchActionsProvider)
        .playOnPhone(1280, 800, log: logs.add);
    expect(code, 0);
    expect(runner.calls.single.game.id, 'g1');
    expect(
      runner.calls.single.phoneScreen,
      PhoneScreen(
        width: 1280,
        height: 800,
        scriptPath: host.scriptPath,
      ),
    );
    expect(host.installs, 1);
    expect(logs, isEmpty);
  });

  test('playOnPhone reports failure when the run exits at once', () async {
    final runner = FakeRunner()
      ..nextResult = LaunchResult(
        logFile: File('fake.log'),
        exitCode: 1,
        quickFailure: true,
      );
    final selection = FakePhoneSelection()..next = 'g1';
    // Hold attach open: a finished game reports its outcome first.
    final host = FakePhoneHost()..attachGate = Completer<int>();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    final code = await container
        .read(launchActionsProvider)
        .playOnPhone(1280, 800, log: logs.add);
    expect(code, 1);
    expect(runner.calls.single.game.id, 'g1');
    expect(logs, ['tsumige: Alpha exited right away. Log: fake.log']);
    host.attachGate!.complete(0);
  });

  test('a session that ends first returns 0 while the game runs on', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    expect(
      await container
          .read(launchActionsProvider)
          .playOnPhone(1280, 800, log: logs.add),
      0,
    );
    expect(logs, isEmpty);
    runner.gate!.complete();
  });

  test('attach reporting the game ended waits for the outcome', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost()..attachResult = 3;
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    final actions = container.read(launchActionsProvider);
    final future = actions.playOnPhone(1280, 800, log: logs.add);
    while (host.attachCalls == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
    runner.gate!.complete();
    expect(await future, 0);
    expect(logs, isEmpty);
  });

  test('attach failing while the game runs returns 1 with a message', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost()..attachResult = 125;
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    expect(
      await container
          .read(launchActionsProvider)
          .playOnPhone(1280, 800, log: logs.add),
      1,
    );
    expect(logs, [
      'tsumige: lost track of the phone session '
          'while the game is still running',
    ]);
    runner.gate!.complete();
  });

  test(
    'a second phone play is refused while one runs and the first is unaffected',
    () async {
      final runner = FakeRunner()..gate = Completer<void>();
      final selection = FakePhoneSelection()..next = 'g1';
      final host = FakePhoneHost()..attachGate = Completer<int>();
      final logs = <String>[];
      final container = await launchContainer(
        runner,
        games: [protonGame('g1', 'Alpha')],
        selection: selection,
        phoneHost: host,
        phoneSlotWait: (_, _) async =>
            throw TimeoutException('phone slot busy'),
      );
      final actions = container.read(launchActionsProvider);
      final first = actions.playOnPhone(1280, 800, log: logs.add);
      while (host.attachCalls == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      selection.next = 'g1';
      expect(await actions.playOnPhone(1280, 800, log: logs.add), 1);
      expect(logs, ['tsumige: a game is already being played on the phone']);
      expect(selection.takes, 1);
      expect(selection.next, 'g1');
      host.attachGate!.complete(0);
      expect(await first, 0);
      expect(runner.calls, hasLength(1));
      expect(host.attachCalls, 1);
      runner.gate!.complete();
    },
  );

  test('a phone request ends with the session while the game runs on',
      () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    final actions = container.read(launchActionsProvider);
    expect(await actions.playOnPhone(1280, 800, log: logs.add), 0);
    expect(logs, isEmpty);
    expect(runner.calls, hasLength(1));
    expect(actions.phoneGameId, 'g1');
    selection.next = 'g1';
    expect(await actions.playOnPhone(1280, 800, log: logs.add), 0);
    expect(runner.calls, hasLength(1));
    expect(host.installs, 1);
    expect(host.attachCalls, 2);
    expect(actions.phoneGameId, 'g1');
    runner.gate!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(actions.phoneGameId, isNull);
  });

  test('a phone play is refused when the wait times out after 10 s', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost()..attachGate = Completer<int>();
    final logs = <String>[];
    Duration? waited;
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
      phoneSlotWait: (_, timeout) async {
        waited = timeout;
        throw TimeoutException('phone slot busy');
      },
    );
    final actions = container.read(launchActionsProvider);
    final first = actions.playOnPhone(1280, 800, log: logs.add);
    while (host.attachCalls == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    selection.next = 'g1';
    expect(await actions.playOnPhone(1280, 800, log: logs.add), 1);
    expect(waited, const Duration(seconds: 10));
    expect(logs, ['tsumige: a game is already being played on the phone']);
    expect(runner.calls, hasLength(1));
    host.attachGate!.complete(0);
    expect(await first, 0);
    runner.gate!.complete();
  });

  test('another phone game is refused while one runs', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha'), protonGame('g2', 'Beta')],
      selection: selection,
      phoneHost: host,
    );
    final actions = container.read(launchActionsProvider);
    expect(await actions.playOnPhone(1280, 800, log: logs.add), 0);
    expect(actions.phoneGameId, 'g1');
    selection.next = 'g2';
    expect(await actions.playOnPhone(1280, 800, log: logs.add), 1);
    expect(logs, ['tsumige: a game is already being played on the phone']);
    expect(runner.calls, hasLength(1));
    runner.gate!.complete();
  });

  test('close and release run the script and report the game id', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost();
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    final actions = container.read(launchActionsProvider);
    expect(actions.phoneGameId, isNull);
    expect(await actions.playOnPhone(1280, 800), 0);
    expect(actions.phoneGameId, 'g1');
    expect(await actions.closePhoneGame(), isTrue);
    expect(host.closeCalls, 1);
    host.closeResult = false;
    expect(await actions.closePhoneGame(), isFalse);
    expect(await actions.releasePhoneGame(), isTrue);
    expect(host.releaseCalls, 1);
    host.releaseResult = false;
    expect(await actions.releasePhoneGame(), isFalse);
    runner.gate!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(actions.phoneGameId, isNull);
  });

  group('a phone game left by a crash', () {
    late Directory temp;
    late core.DataDir dir;
    late FakeRepository repo;
    final started = DateTime.now().toUtc().subtract(const Duration(hours: 1));

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('tsumige_launch_test_');
      dir = core.DataDir(temp.path);
      repo = FakeRepository([protonGame('g1', 'Alpha')]);
      await writeRunningMarker(
          dir, 'g1', started, started.add(const Duration(minutes: 5)),
          phone: true);
    });
    tearDown(() => temp.deleteSync(recursive: true));

    Future<(ProviderContainer, FakeRunner)> start(FakePhoneHost host) async {
      final runner = FakeRunner(dir: dir, repo: repo);
      final container = await launchContainer(
        runner,
        repo: repo,
        selection: FakePhoneSelection()..next = 'g1',
        phoneHost: host,
        dataDir: temp,
      );
      return (container, runner);
    }

    List<core.PlaySession> sessions() => repo.games.single.playSessions;

    test('is taken over, also twice, and saved once at its end', () async {
      for (var crash = 0; crash < 2; crash++) {
        final host = FakePhoneHost()..running = true;
        final (container, runner) = await start(host);
        expect(await container.read(startupRecoveryProvider.future), 0);
        final actions = container.read(launchActionsProvider);
        expect(actions.phoneGameId, 'g1');
        expect(
            container.read(runningGamesProvider), {'g1': LaunchPhase.running});
        expect(await actions.playOnPhone(1280, 800), 0);
        expect(host.attachCalls, 1);
        expect(runner.calls, isEmpty);
        expect(sessions(), isEmpty);
        expect((await latestPhoneMarker(dir))?.startedAt, started);
        if (crash == 0) continue;

        host.ended.complete();
        for (var i = 0; i < 100 && actions.phoneGameId != null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(actions.phoneGameId, isNull);
        expect(container.read(runningGamesProvider), isEmpty);
      }
      final (container, _) = await start(FakePhoneHost());
      expect(await container.read(startupRecoveryProvider.future), 0);
      expect(sessions().single.startedAt, started);
      expect(sessions().single.durationSeconds, closeTo(3600, 30));
    });

    test('is saved up to the last heartbeat when it has ended', () async {
      final (container, _) = await start(FakePhoneHost());
      expect(await container.read(startupRecoveryProvider.future), 1);
      expect(container.read(launchActionsProvider).phoneGameId, isNull);
      expect(sessions().single.startedAt, started);
      expect(sessions().single.durationSeconds, 300);
      expect(await latestPhoneMarker(dir), isNull);
    });
  });

  test(
    'the phone guard is released after success and after failures',
    () async {
      final runner = FakeRunner();
      final selection = FakePhoneSelection();
      final host = FakePhoneHost();
      final container = await launchContainer(
        runner,
        games: [protonGame('g1', 'Alpha')],
        selection: selection,
        phoneHost: host,
      );
      final actions = container.read(launchActionsProvider);
      selection.next = 'g1';
      expect(await actions.playOnPhone(1280, 800), 0);
      selection.next = 'g1';
      host.installError = StateError('disk full');
      expect(await actions.playOnPhone(1280, 800), 1);
      host.installError = null;
      selection.next = 'g1';
      expect(await actions.playOnPhone(1280, 800), 0);
      expect(runner.calls, hasLength(2));
    },
  );

  test('a game already running on this PC is refused for the phone', () async {
    final runner = FakeRunner()..gate = Completer<void>();
    final selection = FakePhoneSelection();
    final host = FakePhoneHost();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    final actions = container.read(launchActionsProvider);
    final desktop = actions.playById('g1');
    while (runner.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    selection.next = 'g1';
    expect(await actions.playOnPhone(1280, 800, log: logs.add), 1);
    expect(logs, ['tsumige: Alpha is already running on this PC']);
    expect(host.installs, 0);
    expect(runner.calls, hasLength(1));
    runner.gate!.complete();
    expect(await desktop, 0);
  });

  test('no game chosen on the phone gives 3', () async {
    final runner = FakeRunner();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      phoneHost: FakePhoneHost(),
    );
    expect(
      await container
          .read(launchActionsProvider)
          .playOnPhone(1280, 800, log: logs.add),
      3,
    );
    expect(logs, ['tsumige: no game was chosen on the phone']);
    expect(runner.calls, isEmpty);
  });

  test('an unknown game id chosen on the phone gives 3', () async {
    final runner = FakeRunner();
    final selection = FakePhoneSelection()..next = 'nope';
    final host = FakePhoneHost();
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    expect(
      await container
          .read(launchActionsProvider)
          .playOnPhone(1280, 800, log: logs.add),
      3,
    );
    expect(logs, ['tsumige: no game with id nope']);
    expect(runner.calls, isEmpty);
    expect(host.installs, 0);
  });

  test('a failed script install starts nothing and returns 1', () async {
    final runner = FakeRunner();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost()..installError = StateError('read-only');
    final logs = <String>[];
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    expect(
      await container
          .read(launchActionsProvider)
          .playOnPhone(1280, 800, log: logs.add),
      1,
    );
    expect(
      logs.single,
      startsWith('tsumige: could not install the phone screen script:'),
    );
    expect(runner.calls, isEmpty);
  });

  test('desktop launches and playById never touch the phone', () async {
    final runner = FakeRunner();
    final selection = FakePhoneSelection()..next = 'g1';
    final host = FakePhoneHost();
    final container = await launchContainer(
      runner,
      games: [protonGame('g1', 'Alpha')],
      selection: selection,
      phoneHost: host,
    );
    expect(await container.read(launchActionsProvider).playById('g1'), 0);
    expect(runner.calls.single.phoneScreen, isNull);
    expect(selection.takes, 0);
    expect(host.installs, 0);
  });
}
