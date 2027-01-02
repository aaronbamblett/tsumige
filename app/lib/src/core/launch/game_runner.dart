// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../host_platform.dart';
import '../model.dart';
import '../paths.dart';
import 'launch_command.dart';
import 'launch_modes.dart';
import 'log_files.dart';
import 'process_table.dart';
import 'session_recorder.dart';
import 'steam_registry.dart';

const steamUntrackedOnMacOSMessage =
    "Started in Steam. Playtime isn't tracked for Steam games on macOS.";

// Exit code the phone supervisor uses for its own failures, so Tsumige can
// tell them apart from the game's exit code.
const phoneSupervisorFailureExitCode = 125;

/// A started game process. `exitCode` completes as soon as the OS process
/// exits. `logClosed` completes when the output streams have drained and the
/// log sink is closed, or 5 s after exit, whichever comes first, so awaiting
/// it before copying `latest.log` is safe.
abstract class StartedProcess {
  int get pid;
  Future<int> get exitCode;
  Future<void> get logClosed;
}

/// Starts a [LaunchCommand] with its output appended to [log].
abstract class ProcessStarter {
  Future<StartedProcess> start(LaunchCommand command, File log);
}

class _IoStartedProcess implements StartedProcess {
  _IoStartedProcess(this.pid, this.exitCode, this.logClosed);

  @override
  final int pid;

  @override
  final Future<int> exitCode;

  @override
  final Future<void> logClosed;
}

class IoProcessStarter implements ProcessStarter {
  IoProcessStarter({
    Map<String, String>? hostEnv,
    HostPlatform? platform,
    this.logDrainTimeout = const Duration(seconds: 5),
  })  : hostEnv = hostEnv ?? Platform.environment,
        platform = platform ??
            HostPlatform.fromEnvironment(hostEnv ?? Platform.environment);

  final Map<String, String> hostEnv;
  final HostPlatform platform;
  final Duration logDrainTimeout;

  @override
  Future<StartedProcess> start(LaunchCommand command, File log) async {
    // Open the log before spawning so a filesystem error never orphans a child.
    await log.parent.create(recursive: true);
    final sink = log.openWrite(mode: FileMode.append);
    unawaited(sink.done.catchError((_) {}));
    final Process process;
    try {
      process = await Process.start(
        command.executable,
        command.args,
        workingDirectory: command.workingDirectory,
        environment: gameEnvironment(hostEnv, command.env, platform: platform),
        includeParentEnvironment: false,
        mode: ProcessStartMode.normal,
      );
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }
    final stdoutDone = Completer<void>();
    final stderrDone = Completer<void>();
    final stdoutSub = process.stdout.listen(
      sink.add,
      onError: (_) {},
      onDone: () {
        if (!stdoutDone.isCompleted) stdoutDone.complete();
      },
      cancelOnError: false,
    );
    final stderrSub = process.stderr.listen(
      sink.add,
      onError: (_) {},
      onDone: () {
        if (!stderrDone.isCompleted) stderrDone.complete();
      },
      cancelOnError: false,
    );
    // Cap the post-exit drain: Wine/Proton children can hold pipes open.
    final logClosed = () async {
      try {
        await process.exitCode;
      } catch (_) {}
      try {
        await Future.wait<void>([
          stdoutDone.future,
          stderrDone.future,
        ]).timeout(logDrainTimeout);
      } catch (_) {
        // Timeout or stream error — cancel both below before closing sink.
      } finally {
        try {
          await stdoutSub.cancel();
        } catch (_) {}
        try {
          await stderrSub.cancel();
        } catch (_) {}
      }
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {}
    }();
    return _IoStartedProcess(process.pid, process.exitCode, logClosed);
  }
}

/// Where a launch is in its lifecycle, reported through `onPhase`.
///
/// `starting` covers everything before the game is visible: spawning the
/// process, and for Steam, waiting for the game process to appear.
/// `running` means Tsumige can see the game's process. `ended` fires exactly
/// once when the launch is over, including on errors.
enum LaunchPhase { starting, running, ended }

class LaunchResult {
  const LaunchResult({
    required this.logFile,
    required this.exitCode,
    required this.quickFailure,
    this.sessionSeconds,
    this.startedInSteam = false,
  });

  final File logFile;
  final int exitCode;
  final bool quickFailure;
  final int? sessionSeconds;
  final bool startedInSteam;
}

class _SteamSession {
  _SteamSession(this.start, this.seconds);

  final DateTime start;
  final int seconds;
}

/// Runs games, logs every launch, and records a play session when the game
/// closes. Run-exe-in-prefix launches (`overrideExe != null`) never record
/// a session.
class GameRunner {
  GameRunner({
    required this.dir,
    required this.store,
    required this.starter,
    required this.processTable,
    Map<String, String>? hostEnv,
    HostPlatform? platform,
    SteamRegistry? steamRegistry,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    this.steamPollInterval = const Duration(seconds: 5),
    this.steamAppearTimeout = const Duration(minutes: 3),
    this.quickFailWindow = const Duration(seconds: 5),
    this.heartbeatInterval = const Duration(seconds: 60),
  })  : hostEnv = hostEnv ?? Platform.environment,
        platform = platform ??
            HostPlatform.fromEnvironment(hostEnv ?? Platform.environment),
        steamRegistry = steamRegistry ?? RegSteamRegistry(),
        clock = clock ?? (() => DateTime.now().toUtc()),
        sleep = sleep ?? Future.delayed;

  final DataDir dir;
  final SessionStore store;
  final ProcessStarter starter;
  final ProcessTable processTable;
  final Map<String, String> hostEnv;
  final HostPlatform platform;
  final SteamRegistry steamRegistry;
  final DateTime Function() clock;
  final Future<void> Function(Duration) sleep;
  final Duration steamPollInterval;
  final Duration steamAppearTimeout;
  final Duration quickFailWindow;
  final Duration heartbeatInterval;

  Future<LaunchResult> launch(
    Game game,
    LaunchDefaults defaults, {
    String? overrideExe,
    String? umuRunPath,
    bool flatpakSteam = false,
    PhoneScreen? phoneScreen,
    void Function(LaunchPhase phase)? onPhase,
    void Function()? onSessionRecorded,
  }) async {
    var ended = false;
    void emit(LaunchPhase phase) {
      if (phase == LaunchPhase.ended) {
        if (ended) return;
        ended = true;
      }
      onPhase?.call(phase);
    }
    final command = buildLaunchCommand(
      game,
      defaults,
      overrideExe: overrideExe,
      hostEnv: hostEnv,
      umuRunPath: umuRunPath,
      flatpakSteam: flatpakSteam,
      platform: platform,
      phoneScreen: phoneScreen,
    );
    final startedAt = clock();
    final logFile = newLaunchLog(dir, game, startedAt);
    _RunningHeartbeat? heartbeat;
    var wroteMarker = false;
    var markerCleared = false;
    Future<void> clearMarker() async {
      if (markerCleared) return;
      markerCleared = true;
      await heartbeat?.stop();
      if (wroteMarker) {
        try {
          await deleteRunningMarker(dir, game.id);
        } catch (_) {}
      }
    }
    try {
      emit(LaunchPhase.starting);
      final process = await starter.start(command, logFile);
      final mode = effectiveLaunchMode(game, platform);
      if (platform.isMacOS && mode == LaunchMode.steam) {
        // macOS can't tell which Steam game is running, so no session is kept.
        final code = await process.exitCode;
        await process.logClosed;
        try {
          await updateLatestLog(dir, logFile);
        } catch (_) {}
        if (code != 0) throw const LaunchConfigError("Couldn't open Steam.");
        return LaunchResult(
          logFile: logFile,
          exitCode: 0,
          quickFailure: false,
          startedInSteam: true,
        );
      }
      // Native, Wine and Proton run the game in the spawned process itself,
      // so it is visible as soon as `Process.start` returns. Steam reports
      // `running` later, when the game process first appears (see below).
      final isSteam = mode == LaunchMode.steam;
      if (!isSteam) {
        emit(LaunchPhase.running);
      }
      // Run-exe-in-prefix launches never record a play session, so they must
      // not write a recoverable running marker either.
      if (overrideExe == null) {
        await writeRunningMarker(dir, game.id, startedAt, startedAt,
            seen: !isSteam, phone: phoneScreen != null);
        wroteMarker = true;
        heartbeat = _RunningHeartbeat(
            dir, game.id, startedAt, clock, heartbeatInterval,
            seen: !isSteam, phone: phoneScreen != null);
      }
      if (isSteam) {
        // Track launcher exit non-blocking: `steam -applaunch` normally exits
        // right away (0), or stays open if it spawned the Steam client itself,
        // or exits non-zero immediately when Steam fails to start.
        int? launcherExit;
        unawaited(process.exitCode.then(
          (code) => launcherExit = code,
          onError: (_) {},
        ));
        Future<void>? seenWrite;
        // On Windows, `explorer.exe steam://rungameid/...` routinely exits 1
        // when handing off to the existing Explorer shell, so never treat a
        // non-zero launcher exit on Windows as a launch failure.
        bool steamLauncherFailed() =>
            !platform.isWindows && launcherExit != null && launcherExit != 0;
        final session = await _steamSession(
          game.launch.steamAppId!,
          launcherFailed: steamLauncherFailed,
          onFirstSeen: (firstSeen) {
            seenWrite = heartbeat?.markSeen(firstSeen);
            emit(LaunchPhase.running);
          },
        );
        await seenWrite;
        final failedCode =
            session == null && steamLauncherFailed() ? launcherExit! : 0;
        if (session != null) {
          await recordSession(store, game.id, session.start, session.seconds);
          onSessionRecorded?.call();
        }
        await clearMarker();
        // If `steam -applaunch` started the Steam client itself, `logClosed`
        // stays open until the user quits Steam; bound the drain so session
        // teardown never hangs.
        try {
          await process.logClosed.timeout(const Duration(seconds: 2));
        } catch (_) {}
        try {
          await updateLatestLog(dir, logFile);
        } catch (_) {}
        return LaunchResult(
          logFile: logFile,
          exitCode: failedCode,
          quickFailure: failedCode != 0,
          sessionSeconds: session?.seconds,
        );
      }
      // End the session at OS exit: lingering Wine/Proton children can hold
      // the log pipes open, so anything measured after the drain would run
      // late. The drain is still awaited before copying `latest.log`.
      final code = await process.exitCode;
      final elapsed = clock().difference(startedAt);
      var seconds = elapsed.inSeconds;
      if (seconds < 0) seconds = 0;
      final quickFailure = (code != 0 || phoneScreen != null) &&
              elapsed < quickFailWindow ||
          (phoneScreen != null && code == phoneSupervisorFailureExitCode);
      int? recorded;
      if (overrideExe == null && !quickFailure) {
        await recordSession(store, game.id, startedAt, seconds);
        recorded = seconds;
        onSessionRecorded?.call();
      }
      await clearMarker();
      await process.logClosed;
      try {
        await updateLatestLog(dir, logFile);
      } catch (_) {}
      return LaunchResult(
        logFile: logFile,
        exitCode: code,
        quickFailure: quickFailure,
        sessionSeconds: recorded,
      );
    } finally {
      emit(LaunchPhase.ended);
      await clearMarker();
    }
  }

  /// If saving fails, the marker stays for the next start.
  Future<LaunchResult> resume(
    String gameId,
    DateTime startedAt,
    Future<void> ended, {
    void Function()? onSessionRecorded,
  }) async {
    final heartbeat = _RunningHeartbeat(
        dir, gameId, startedAt, clock, heartbeatInterval,
        phone: true);
    await heartbeat.flushNow();
    await ended;
    await heartbeat.flushNow();
    await heartbeat.stop();
    var seconds = clock().difference(startedAt).inSeconds;
    if (seconds < 0) seconds = 0;
    await recordSession(store, gameId, startedAt, seconds);
    onSessionRecorded?.call();
    try {
      await deleteRunningMarker(dir, gameId);
    } catch (_) {}
    return LaunchResult(
      logFile: File(p.join(dir.logs.path, 'latest.log')),
      exitCode: 0,
      quickFailure: false,
      sessionSeconds: seconds,
    );
  }

  /// Polls for a process with `SteamAppId=<id>`: the session starts when one
  /// first appears (up to 3 minutes) and ends when none remains.
  /// [onFirstSeen] fires once the game process is visible, so the UI can
  /// show it as running. It never fires when no process appears.
  Future<_SteamSession?> _steamSession(
    int appId, {
    bool Function()? launcherFailed,
    void Function(DateTime firstSeen)? onFirstSeen,
  }) async {
    DateTime? firstSeen;
    final deadline = clock().add(steamAppearTimeout);
    while (firstSeen == null) {
      if (await _steamRunning(appId)) {
        firstSeen = clock();
        onFirstSeen?.call(firstSeen);
        break;
      }
      if (launcherFailed?.call() == true) return null;
      if (!clock().isBefore(deadline)) return null;
      await sleep(steamPollInterval);
    }
    final start = firstSeen;
    while (true) {
      await sleep(steamPollInterval);
      if (!await _steamRunning(appId)) {
        var seconds = clock().difference(start).inSeconds;
        if (seconds < 0) seconds = 0;
        return _SteamSession(start, seconds);
      }
    }
  }

  /// Windows reads Steam's per-app registry key; Linux looks for a process
  /// whose environment names the app id.
  Future<bool> _steamRunning(int appId) async {
    if (platform.isWindows) {
      return steamRegistry.isAppRunning(appId);
    }
    final pids = await processTable.pidsWithEnv('SteamAppId', '$appId');
    return pids.isNotEmpty;
  }

}

final Set<_RunningHeartbeat> _activeHeartbeats = <_RunningHeartbeat>{};

/// Flushes every running game's `last_seen` marker immediately, so a clean
/// app close while a game is still running doesn't lose up to a minute of
/// recorded playtime.
Future<void> flushActiveRunningMarkers() async {
  await Future.wait([
    for (final hb in _activeHeartbeats.toList()) hb.flushNow(),
  ]);
}

/// Refreshes the running marker's `last_seen` on a real-time [Timer], so a
/// fake test clock advancing the launch sleeps never perturbs it. Stopping
/// drains the in-flight write before the marker is deleted, so no late
/// heartbeat can resurrect it. If the app closes, the marker keeps the last
/// heartbeat and recovery turns it into a session on the next start.
class _RunningHeartbeat {
  _RunningHeartbeat(
      this.dir, this.gameId, this.startedAt, this.clock, this.interval,
      {this.seen = true, this.phone = false}) {
    _activeHeartbeats.add(this);
    _timer = Timer.periodic(interval, (_) => unawaited(_tick()));
  }

  final DataDir dir;
  final String gameId;
  DateTime startedAt;
  bool seen;
  final bool phone;
  final DateTime Function() clock;
  final Duration interval;
  late final Timer _timer;
  var _stopped = false;
  var _chain = Future<void>.value();

  Future<void> markSeen(DateTime at) {
    startedAt = at;
    seen = true;
    return _write(startedAt, true, clock());
  }

  Future<void> flushNow() => _write(startedAt, seen, clock());

  Future<void> _tick() => _write(startedAt, seen, clock());

  Future<void> _write(DateTime started, bool wasSeen, DateTime lastSeen) {
    if (_stopped) return Future<void>.value();
    _chain = _chain.then((_) async {
      if (_stopped) return;
      try {
        await writeRunningMarker(dir, gameId, started, lastSeen,
            seen: wasSeen, phone: phone);
      } catch (_) {}
    });
    return _chain;
  }

  Future<void> stop() async {
    _stopped = true;
    _activeHeartbeats.remove(this);
    _timer.cancel();
    await _chain;
  }
}
