// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/launch/game_runner.dart';
import 'package:tsumige/src/core/launch/launch_command.dart';
import 'package:tsumige/src/core/launch/process_table.dart';
import 'package:tsumige/src/core/launch/session_recorder.dart';
import 'package:tsumige/src/core/launch/steam_registry.dart';
import 'package:tsumige/src/core/model.dart';
import 'package:tsumige/src/core/paths.dart';

class FakeStore implements SessionStore {
  FakeStore(this.current, {this.onSave});

  final void Function()? onSave;

  LoadedLibrary current;

  @override
  Future<LoadedLibrary> load() async {
    final games = [
      for (final game in current.library.games) Game.fromJson(game.toJson()),
    ];
    return LoadedLibrary(
        library: Library(games: games), stamp: current.stamp);
  }

  @override
  Future<void> save(LoadedLibrary loaded) async {
    current = loaded;
    onSave?.call();
  }
}

class FakeStartedProcess implements StartedProcess {
  FakeStartedProcess({
    required this.pid,
    required this.exitCode,
    Future<void>? logClosed,
  }) : logClosed = logClosed ?? Future.value();

  @override
  final int pid;

  @override
  final Future<int> exitCode;

  @override
  final Future<void> logClosed;
}

class FakeSteamRegistry extends SteamRegistry {
  FakeSteamRegistry(this.values);

  final List<int?> values;
  var polls = 0;

  @override
  Future<int?> runningAppId() async {
    final value = values[polls < values.length ? polls : values.length - 1];
    polls++;
    return value;
  }
}

class FakeStarter implements ProcessStarter {
  FakeStarter(this.onStart);

  final Future<StartedProcess> Function(LaunchCommand, File) onStart;
  final started = <LaunchCommand>[];

  @override
  Future<StartedProcess> start(LaunchCommand command, File log) async {
    started.add(command);
    return onStart(command, log);
  }
}

class FakeTable implements ProcessTable {
  FakeTable(this.present);

  final bool Function() present;

  @override
  Future<List<int>> pidsWithEnv(String key, String value) async =>
      present() ? [4242] : [];
}

class ScriptedTable implements ProcessTable {
  ScriptedTable(this.onPoll);

  final Future<List<int>> Function() onPoll;

  @override
  Future<List<int>> pidsWithEnv(String key, String value) => onPoll();
}

const defaults = LaunchDefaults(
  prefix: '/p',
  locale: '',
  umuGameId: 'umu-default',
);

Game nativeGame() => Game(
      id: 'g1',
      title: 'Test Game',
      launch: LaunchOverrides(
        mode: LaunchMode.native,
        executable: '/games/g/start.sh',
      ),
    );

Game protonGame() => Game(
      id: 'g1',
      title: 'Test Game',
      launch: LaunchOverrides(
        mode: LaunchMode.proton,
        executable: '/games/g/game.exe',
      ),
    );

Game steamGame() => Game(
      id: 'g1',
      title: 'Test Game',
      launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 4242),
    );

void main() {
  late Directory temp;
  late DataDir dir;
  late DateTime now;
  final t0 = DateTime.utc(2026, 10, 17, 12);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('tsumige_runner_test_');
    dir = DataDir(temp.path);
    now = t0;
  });
  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  FakeStore storeWith(Game game) =>
      FakeStore(LoadedLibrary(library: Library(games: [game])));

  GameRunner runner({
    required FakeStore store,
    required FakeStarter starter,
    bool Function()? present,
    Duration heartbeatInterval = const Duration(seconds: 60),
    HostPlatform platform = const HostPlatform(HostOs.linux),
    SteamRegistry? registry,
  }) {
    return GameRunner(
      dir: dir,
      store: store,
      starter: starter,
      processTable: FakeTable(present ?? () => false),
      hostEnv: const {},
      platform: platform,
      steamRegistry: registry,
      clock: () => now,
      sleep: (d) async {
        now = now.add(d);
      },
      heartbeatInterval: heartbeatInterval,
    );
  }

  File markerFile() => File(p.join(temp.path, 'running', 'g1.json'));
  File latestFile() => File(p.join(temp.path, 'logs', 'latest.log'));

  test('a 90s run records one 90s session and cleans up', () async {
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      await log.writeAsString('hello\n');
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 90));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter)
        .launch(nativeGame(), defaults);
    expect(result.exitCode, 0);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, 90);
    final sessions = store.current.library.games.single.playSessions;
    expect(sessions, hasLength(1));
    expect(sessions.single.startedAt, t0);
    expect(sessions.single.durationSeconds, 90);
    expect(await latestFile().readAsString(), 'hello\n');
    expect(markerFile().existsSync(), isFalse);
    expect(starter.started, hasLength(1));
  });

  test('a quick non-zero exit records no session', () async {
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 2));
        return 1;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter)
        .launch(nativeGame(), defaults);
    expect(result.exitCode, 1);
    expect(result.quickFailure, isTrue);
    expect(result.sessionSeconds, isNull);
    expect(result.logFile.path, endsWith('.log'));
    expect(result.logFile.path, contains('Test-Game'));
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(markerFile().existsSync(), isFalse);
    expect(latestFile().existsSync(), isTrue);
  });

  test('a clean 2s exit still records a 2s session', () async {
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 2));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter)
        .launch(nativeGame(), defaults);
    expect(result.exitCode, 0);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, 2);
    final sessions = store.current.library.games.single.playSessions;
    expect(sessions, hasLength(1));
    expect(sessions.single.durationSeconds, 2);
  });

  test('stuck log streams do not stretch the session', () async {
    // Gated on the session write: the launch reads the end time before
    // recording, and only then awaits the drain, so the drain's 5 s may
    // not run first. Mirrors production, where the 5 s timeout is real
    // time and cannot move the fake clock early.
    final sessionSaved = Completer<void>();
    final store = FakeStore(
      LoadedLibrary(library: Library(games: [nativeGame()])),
      onSave: () {
        if (!sessionSaved.isCompleted) sessionSaved.complete();
      },
    );
    final starter = FakeStarter((command, log) async {
      final exit = () async {
        now = now.add(const Duration(seconds: 90));
        return 0;
      }();
      // Streams stay open: the drain only finishes 5 s after exit, on the
      // fake clock, with no real waiting.
      final closed = () async {
        await exit;
        await sessionSaved.future;
        now = now.add(const Duration(seconds: 5));
      }();
      return FakeStartedProcess(pid: 7, exitCode: exit, logClosed: closed);
    });
    final result = await runner(store: store, starter: starter)
        .launch(nativeGame(), defaults);
    expect(result.exitCode, 0);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, 90);
    final sessions = store.current.library.games.single.playSessions;
    expect(sessions, hasLength(1));
    expect(sessions.single.startedAt, t0);
    expect(sessions.single.durationSeconds, 90);
    // The launch waited for the drain: the fake clock ran 5 s past exit.
    expect(now, t0.add(const Duration(seconds: 95)));
    expect(markerFile().existsSync(), isFalse);
    expect(latestFile().existsSync(), isTrue);
  });

  test('run-exe-in-prefix records no session', () async {
    final store = storeWith(protonGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 30));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter).launch(
      protonGame(),
      defaults,
      overrideExe: '/games/g/patch.exe',
      umuRunPath: '/usr/bin/umu-run',
    );
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, isNull);
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(markerFile().existsSync(), isFalse);
    expect(latestFile().existsSync(), isTrue);
    expect(starter.started.single.args.first, '/games/g/patch.exe');
  });

  test('steam times the game process, not the launcher', () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    bool present() =>
        !now.isBefore(t0.add(const Duration(seconds: 10))) &&
        now.isBefore(t0.add(const Duration(seconds: 130)));
    final result = await runner(store: store, starter: starter, present: present)
        .launch(steamGame(), defaults);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, 120);
    final sessions = store.current.library.games.single.playSessions;
    expect(sessions, hasLength(1));
    expect(sessions.single.startedAt, t0.add(const Duration(seconds: 10)));
    expect(sessions.single.durationSeconds, 120);
    expect(markerFile().existsSync(), isFalse);
    expect(latestFile().existsSync(), isTrue);
  });

  test('native reports starting, running, then ended', () async {
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 90));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final phases = <LaunchPhase>[];
    final result =
        await runner(store: store, starter: starter).launch(
      nativeGame(),
      defaults,
      onPhase: phases.add,
    );
    expect(phases,
        [LaunchPhase.starting, LaunchPhase.running, LaunchPhase.ended]);
    expect(result.sessionSeconds, 90);
  });

  test('steam reports starting until the process appears, then ended',
      () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    bool present() =>
        !now.isBefore(t0.add(const Duration(seconds: 10))) &&
        now.isBefore(t0.add(const Duration(seconds: 130)));
    final phases = <LaunchPhase>[];
    final result =
        await runner(store: store, starter: starter, present: present)
            .launch(steamGame(), defaults, onPhase: phases.add);
    expect(phases,
        [LaunchPhase.starting, LaunchPhase.running, LaunchPhase.ended]);
    expect(result.sessionSeconds, 120);
  });

  test('steam that never appears reports starting then ended', () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    final phases = <LaunchPhase>[];
    final result =
        await runner(store: store, starter: starter).launch(
      steamGame(),
      defaults,
      onPhase: phases.add,
    );
    expect(phases, [LaunchPhase.starting, LaunchPhase.ended]);
    expect(result.sessionSeconds, isNull);
  });

  test('a starter error still reports ended exactly once', () async {
    final store = storeWith(nativeGame());
    final starter =
        FakeStarter((command, log) async => throw StateError('nope'));
    final phases = <LaunchPhase>[];
    await expectLater(
      runner(store: store, starter: starter).launch(
        nativeGame(),
        defaults,
        onPhase: phases.add,
      ),
      throwsStateError,
    );
    expect(phases, [LaunchPhase.starting, LaunchPhase.ended]);
    expect(
      phases.where((phase) => phase == LaunchPhase.ended),
      hasLength(1),
    );
  });

  test('steam that never appears records no session', () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    final result =
        await runner(store: store, starter: starter).launch(steamGame(), defaults);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, isNull);
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(markerFile().existsSync(), isFalse);
    expect(latestFile().existsSync(), isTrue);
  });

  test('steam flips the marker to seen at the sighting time', () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    var calls = 0;
    Map<String, dynamic>? seenMarker;
    Future<List<int>> onPoll() async {
      calls++;
      if (calls >= 4 && seenMarker == null) {
        for (var i = 0; i < 200; i++) {
          final file = markerFile();
          if (file.existsSync()) {
            try {
              final decoded =
                  jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
              if (decoded['seen'] == true) {
                seenMarker = decoded;
                break;
              }
            } catch (_) {}
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
      return calls >= 3 && calls <= 8 ? [4242] : <int>[];
    }

    final gameRunner = GameRunner(
      dir: dir,
      store: store,
      starter: starter,
      processTable: ScriptedTable(onPoll),
      hostEnv: const {},
      platform: const HostPlatform(HostOs.linux),
      clock: () => now,
      sleep: (d) async {
        now = now.add(d);
      },
    );
    final result = await gameRunner.launch(steamGame(), defaults);
    expect(seenMarker, isNotNull);
    expect(seenMarker!['seen'], isTrue);
    expect(DateTime.parse(seenMarker!['started_at'] as String),
        t0.add(const Duration(seconds: 10)));
    expect(result.sessionSeconds, 30);
    final sessions = store.current.library.games.single.playSessions;
    expect(sessions, hasLength(1));
    expect(sessions.single.startedAt, t0.add(const Duration(seconds: 10)));
    expect(sessions.single.durationSeconds, 30);
    expect(markerFile().existsSync(), isFalse);
  });

  test('the heartbeat refreshes last_seen while the game runs', () async {
    final store = storeWith(nativeGame());
    final exit = Completer<int>();
    final gameRunner = GameRunner(
      dir: dir,
      store: store,
      starter: FakeStarter((command, log) async =>
          FakeStartedProcess(pid: 7, exitCode: exit.future)),
      processTable: FakeTable(() => false),
      hostEnv: const {},
      clock: () => now,
      heartbeatInterval: const Duration(milliseconds: 20),
    );
    final future = gameRunner.launch(nativeGame(), defaults);
    for (var i = 0; i < 200 && !markerFile().existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(markerFile().existsSync(), isTrue);
    now = now.add(const Duration(seconds: 120));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final data = await markerFile().readAsString();
    expect(data, contains('started_at'));
    expect(data, contains('"seen":true'));
    final seen = (await logStartedAndSeen(markerFile())).$2;
    expect(seen, now);
    now = now.add(const Duration(seconds: 10));
    exit.complete(0);
    final result = await future;
    expect(result.sessionSeconds, 130);
    expect(markerFile().existsSync(), isFalse);
  });

  test('Windows Steam records the session from RunningAppID changes', () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    final registry = FakeSteamRegistry([null, null, 4242, 4242, 4242, null]);
    final phases = <LaunchPhase>[];
    final result = await runner(
      store: store,
      starter: starter,
      platform: const HostPlatform(HostOs.windows),
      registry: registry,
    ).launch(steamGame(), defaults, onPhase: phases.add);

    expect(starter.started.single.executable, 'explorer.exe');
    expect(starter.started.single.args, ['steam://rungameid/4242']);
    expect(registry.polls, 6);
    expect(result.sessionSeconds, 15);
    final sessions = store.current.library.games.single.playSessions;
    expect(sessions.single.startedAt, t0.add(const Duration(seconds: 10)));
    expect(sessions.single.durationSeconds, 15);
    expect(phases, [
      LaunchPhase.starting,
      LaunchPhase.running,
      LaunchPhase.ended,
    ]);
    expect(markerFile().existsSync(), isFalse);
  });

  test('Windows Steam that never reports the app records nothing after 3 min',
      () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    final registry = FakeSteamRegistry([null]);
    final phases = <LaunchPhase>[];
    final result = await runner(
      store: store,
      starter: starter,
      platform: const HostPlatform(HostOs.windows),
      registry: registry,
    ).launch(steamGame(), defaults, onPhase: phases.add);

    expect(result.sessionSeconds, isNull);
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(registry.polls, 37);
    expect(now.difference(t0), const Duration(minutes: 3));
    expect(phases, [LaunchPhase.starting, LaunchPhase.ended]);
  });

  test('macOS Steam reports a launch error when open fails', () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(1)));
    final phases = <LaunchPhase>[];
    await expectLater(
      runner(
        store: store,
        starter: starter,
        platform: const HostPlatform(HostOs.macos),
      ).launch(steamGame(), defaults, onPhase: phases.add),
      throwsA(isA<LaunchConfigError>()
          .having((e) => e.message, 'message', "Couldn't open Steam.")),
    );
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(phases, [LaunchPhase.starting, LaunchPhase.ended]);
  });

  test('macOS Steam hands off to Steam, returns at once, and records nothing',
      () async {
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async {
      await log.writeAsString('steam says hi\n');
      return FakeStartedProcess(pid: 7, exitCode: Future.value(0));
    });
    final phases = <LaunchPhase>[];
    final result = await runner(
      store: store,
      starter: starter,
      platform: const HostPlatform(HostOs.macos),
    ).launch(steamGame(), defaults, onPhase: phases.add);

    expect(starter.started.single.executable, 'open');
    expect(starter.started.single.args, ['steam://rungameid/4242']);
    expect(result.startedInSteam, isTrue);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, isNull);
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(markerFile().existsSync(), isFalse);
    expect(await latestFile().readAsString(), 'steam says hi\n');
    expect(phases, [LaunchPhase.starting, LaunchPhase.ended]);
  });

  test('IoProcessStarter drains closed pipes right away without 5 s lag',
      () async {
    final starter = IoProcessStarter(
      hostEnv: Platform.environment,
      platform: const HostPlatform(HostOs.linux),
    );
    final log = File(p.join(temp.path, 'logs', 'fast.log'));
    final started = await starter.start(
      const LaunchCommand(
        executable: '/bin/sh',
        args: ['-c', 'echo fast-out; echo fast-err >&2'],
        env: {},
      ),
      log,
    );
    final code = await started.exitCode;
    final sw = Stopwatch()..start();
    await started.logClosed;
    sw.stop();

    expect(code, 0);
    expect(sw.elapsedMilliseconds, lessThan(1000));
    final text = await log.readAsString();
    expect(text, contains('fast-out'));
    expect(text, contains('fast-err'));
  }, onPlatform: const {'windows': Skip('POSIX /bin/sh test')});

  test('IoProcessStarter still caps log drain when a child holds pipes open',
      () async {
    final starter = IoProcessStarter(
      hostEnv: Platform.environment,
      platform: const HostPlatform(HostOs.linux),
      logDrainTimeout: const Duration(milliseconds: 200),
    );
    final log = File(p.join(temp.path, 'logs', 'held.log'));
    final started = await starter.start(
      const LaunchCommand(
        executable: '/bin/sh',
        args: ['-c', '(sleep 2) & echo parent-out; exit 0'],
        env: {},
      ),
      log,
    );
    final code = await started.exitCode;
    final sw = Stopwatch()..start();
    await started.logClosed;
    sw.stop();

    expect(code, 0);
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(150));
    expect(sw.elapsedMilliseconds, lessThan(1500));
    expect(await log.readAsString(), contains('parent-out'));
  }, onPlatform: const {'windows': Skip('POSIX /bin/sh test')});

  test(
      'marker is deleted as soon as session is saved, before drain, and late '
      'heartbeats or flushes do not recreate it', () async {
    final sessionSaved = Completer<void>();
    final drainGate = Completer<void>();
    final exit = Completer<int>();
    final store = FakeStore(
      LoadedLibrary(library: Library(games: [nativeGame()])),
      onSave: () {
        if (!sessionSaved.isCompleted) sessionSaved.complete();
      },
    );
    final gameRunner = GameRunner(
      dir: dir,
      store: store,
      starter: FakeStarter((command, log) async => FakeStartedProcess(
            pid: 7,
            exitCode: exit.future,
            logClosed: drainGate.future,
          )),
      processTable: FakeTable(() => false),
      hostEnv: const {},
      clock: () => now,
      heartbeatInterval: const Duration(milliseconds: 15),
    );

    final launchFuture = gameRunner.launch(nativeGame(), defaults);
    for (var i = 0; i < 200 && !markerFile().existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(markerFile().existsSync(), isTrue);

    now = now.add(const Duration(seconds: 45));
    exit.complete(0);
    await sessionSaved.future;
    // Let clearMarker() finish after recordSession() while logClosed (drainGate) is still blocked.
    for (var i = 0; i < 100 && markerFile().existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(drainGate.isCompleted, isFalse);
    expect(markerFile().existsSync(), isFalse);

    await flushActiveRunningMarkers();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(markerFile().existsSync(), isFalse);

    drainGate.complete();
    final result = await launchFuture;
    expect(result.sessionSeconds, 45);
    expect(store.current.library.games.single.playSessions, hasLength(1));
    expect(markerFile().existsSync(), isFalse);
  });

  test('phone play starts the script run and records one session', () async {
    const phone = PhoneScreen(
      width: 2856,
      height: 1280,
      scriptPath: '/phone/phone-screen.sh',
    );
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 90));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter).launch(
      nativeGame(),
      defaults,
      phoneScreen: phone,
    );
    expect(
      starter.started.single,
      const LaunchCommand(
        executable: '/phone/phone-screen.sh',
        args: [
          'run',
          '2856',
          '1280',
          '--',
          '/games/g/start.sh',
        ],
        env: {},
        workingDirectory: '/games/g',
      ),
    );
    expect(result.exitCode, 0);
    expect(result.sessionSeconds, 90);
    expect(store.current.library.games.single.playSessions, hasLength(1));
    expect(markerFile().existsSync(), isFalse);
  });

  test('a phone launch that exits 0 within the window is a quick failure',
      () async {
    const phone = PhoneScreen(
      width: 2856,
      height: 1280,
      scriptPath: '/phone/phone-screen.sh',
    );
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 1));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter).launch(
      nativeGame(),
      defaults,
      phoneScreen: phone,
    );
    expect(result.exitCode, 0);
    expect(result.quickFailure, isTrue);
    expect(result.sessionSeconds, isNull);
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(markerFile().existsSync(), isFalse);
  });

  test('a phone launch that exits 0 after the window records a session',
      () async {
    const phone = PhoneScreen(
      width: 2856,
      height: 1280,
      scriptPath: '/phone/phone-screen.sh',
    );
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 90));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter).launch(
      nativeGame(),
      defaults,
      phoneScreen: phone,
    );
    expect(result.exitCode, 0);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, 90);
    expect(store.current.library.games.single.playSessions, hasLength(1));
  });

  test('a phone launch that exits 125 after a long run saves no session',
      () async {
    const phone = PhoneScreen(
      width: 2856,
      height: 1280,
      scriptPath: '/phone/phone-screen.sh',
    );
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 90));
        return phoneSupervisorFailureExitCode;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter).launch(
      nativeGame(),
      defaults,
      phoneScreen: phone,
    );
    expect(result.exitCode, phoneSupervisorFailureExitCode);
    expect(result.quickFailure, isTrue);
    expect(result.sessionSeconds, isNull);
    expect(store.current.library.games.single.playSessions, isEmpty);
    expect(markerFile().existsSync(), isFalse);
  });

  test('a desktop launch that exits 0 within the window still records',
      () async {
    final store = storeWith(nativeGame());
    final starter = FakeStarter((command, log) async {
      Future<int> exit() async {
        now = now.add(const Duration(seconds: 1));
        return 0;
      }

      return FakeStartedProcess(pid: 7, exitCode: exit());
    });
    final result = await runner(store: store, starter: starter)
        .launch(nativeGame(), defaults);
    expect(result.exitCode, 0);
    expect(result.quickFailure, isFalse);
    expect(result.sessionSeconds, 1);
    expect(store.current.library.games.single.playSessions, hasLength(1));
  });

  test('a refused phone launch starts no process and writes no marker',
      () async {
    const phone = PhoneScreen(
      width: 2856,
      height: 1280,
      scriptPath: '/phone/phone-screen.sh',
    );
    final store = storeWith(steamGame());
    final starter = FakeStarter((command, log) async =>
        FakeStartedProcess(pid: 7, exitCode: Future.value(0)));
    await expectLater(
      runner(store: store, starter: starter).launch(
        steamGame(),
        defaults,
        phoneScreen: phone,
      ),
      throwsA(isA<LaunchConfigError>().having((e) => e.message, 'message',
          "Steam games can't be played from your phone yet")),
    );
    expect(starter.started, isEmpty);
    expect(markerFile().existsSync(), isFalse);
    expect(Directory(p.join(temp.path, 'logs')).existsSync(), isFalse);
    expect(store.current.library.games.single.playSessions, isEmpty);
  });
}

Future<(DateTime, DateTime)> logStartedAndSeen(File marker) async {
  final data = jsonDecode(await marker.readAsString()) as Map;
  return (
    DateTime.parse(data['started_at'] as String),
    DateTime.parse(data['last_seen'] as String),
  );
}
