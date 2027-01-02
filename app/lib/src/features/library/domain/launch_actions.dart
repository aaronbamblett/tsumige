// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/host_platform.dart';
import '../../../core/launch/game_runner.dart';
import '../../../core/launch/launch_command.dart';
import '../../../core/launch/launch_modes.dart';
import '../../../core/launch/process_table.dart';
import '../../../core/launch/session_recorder.dart';
import '../../../core/model.dart' as core;
import '../../../core/phone_play.dart';
import '../../../utils/desktop/app_instance.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../../../utils/prefs/app_prefs.dart';
import '../../../utils/toast.dart';
import '../data/library_repository.dart';
import 'game_editor.dart';
import 'runner_detection.dart';
import 'running_games.dart';

part 'launch_actions.g.dart';

/// `umu-run` resolved from PATH, on the host when inside a Flatpak. A seam so
/// tests can force it missing.
@riverpod
String? umuRunPath(Ref ref) {
  final platform = ref.watch(hostPlatformProvider);
  if (platform.inFlatpak) return findOnHostPath('umu-run');
  return findOnPath('umu-run', Platform.environment, platform: platform);
}

/// The real game runner, wired to the data folder and the repository.
/// Tests override this with a fake that never starts a process.
@riverpod
GameRunner gameRunner(Ref ref) {
  final platform = ref.watch(hostPlatformProvider);
  return GameRunner(
    dir: ref.watch(dataDirProvider),
    store: ref.watch(sessionStoreProvider),
    starter: IoProcessStarter(platform: platform),
    processTable:
        platform.inFlatpak ? FlatpakHostProcessTable() : ProcProcessTable(),
    platform: platform,
  );
}

final phoneSelectionProvider = Provider<PhoneSelection>(
  (ref) => PhoneSelection(dir: ref.watch(dataDirProvider)),
);

final phoneScreenHostProvider = Provider<PhoneScreenHost>(
  (ref) => PhoneScreenHost(
    dir: ref.watch(dataDirProvider),
    platform: ref.watch(hostPlatformProvider),
  ),
);

final phoneScriptLoaderProvider = Provider<Future<String> Function()>(
  (ref) =>
      () => rootBundle.loadString('assets/linux/phone-screen.sh'),
);

/// Waits out the in-flight phone run. Tests override this to skip the wait.
final phoneSlotWaitProvider = Provider<
    Future<void> Function(Future<void> current, Duration timeout)>(
  (ref) => (current, timeout) => current.timeout(timeout),
);

/// The session store behind [gameRunnerProvider], shared with startup
/// recovery so both write through the repository.
@riverpod
SessionStore sessionStore(Ref ref) =>
    _RepositorySessionStore(ref.watch(libraryRepositoryProvider));

class _RepositorySessionStore implements SessionStore {
  _RepositorySessionStore(this.repository);

  final LibraryRepository repository;

  @override
  Future<core.LoadedLibrary> load() => repository.load();

  @override
  Future<void> save(core.LoadedLibrary loaded) => repository.save(loaded);
}

Duration? _noStartupRetry(int _, Object _) => null;

/// Once per process: a mid-game rerun would double-count sessions.
@Riverpod(keepAlive: true, retry: _noStartupRetry)
Future<int> startupRecovery(Ref ref) async {
  final dir = ref.watch(dataDirProvider);
  final store = ref.watch(sessionStoreProvider);
  final resumed = await ref.read(launchActionsProvider).resumePhoneGame();
  final recovered = await recoverSessions(dir, store, stillRunning: resumed);
  if (recovered > 0) ref.invalidate(libraryProvider);
  return recovered;
}

/// Picks an exe to run inside the game's prefix, starting in the game exe's
/// folder when one exists. Null means the dialog was cancelled.
@riverpod
Future<String?> Function(core.Game game) exePicker(Ref ref) => pickExe;

@riverpod
Future<bool> Function(HostPlatform platform) flatpakSteamDetector(Ref ref) =>
    hasFlatpakSteam;

Future<String?> pickExe(core.Game game) async {
  String? initialDirectory;
  final exe = game.launch.executable;
  if (exe != null && exe.isNotEmpty) {
    final folder = p.dirname(exe);
    if (folder != '.' &&
        folder.isNotEmpty &&
        Directory(folder).existsSync()) {
      initialDirectory = folder;
    }
  }
  final files = await FilePicker.pickFiles(
    dialogTitle: 'Run EXE inside prefix',
    initialDirectory: initialDirectory,
    type: FileType.any,
  );
  if (files.isEmpty) return null;
  return files.first.path;
}

class _LaunchOutcome {
  const _LaunchOutcome({this.result, this.error});

  final LaunchResult? result;
  final Object? error;
}

typedef _ActiveRun = ({Future<_LaunchOutcome> outcome, bool fromPrefix});

class LaunchActions {
  LaunchActions(this._ref);

  final Ref _ref;
  final Map<String, _ActiveRun> _runs = <String, _ActiveRun>{};
  final Set<String> _pickerGameIds = <String>{};
  Future<void>? _phoneInFlight;
  String? _phoneGameId;

  static const _phoneSlotWait = Duration(seconds: 10);

  String? get phoneGameId =>
      _phoneGameId != null && _runs.containsKey(_phoneGameId)
          ? _phoneGameId
          : null;

  /// Takes over the phone game that outlived a crash; returns its id.
  Future<String?> resumePhoneGame() async {
    final marker = await latestPhoneMarker(_ref.read(dataDirProvider));
    if (marker == null) return null;
    final host = _ref.read(phoneScreenHostProvider);
    try {
      await host.install(await _ref.read(phoneScriptLoaderProvider)());
    } catch (e) {
      debugPrint('$e');
    }
    if (!await host.gameRunning()) return null;
    final gameId = marker.gameId;
    _runs[gameId] = (
      outcome: _followPhoneGame(gameId, marker.startedAt, host.gameEnded()),
      fromPrefix: false,
    );
    _phoneGameId = gameId;
    _notifyPhoneGameStarted();
    return gameId;
  }

  Future<_LaunchOutcome> _followPhoneGame(
    String gameId,
    DateTime startedAt,
    Future<void> ended,
  ) async {
    _ref
        .read(runningGamesProvider.notifier)
        .setPhase(gameId, LaunchPhase.running);
    try {
      final result = await _ref.read(gameRunnerProvider).resume(
            gameId,
            startedAt,
            ended,
            onSessionRecorded: () => _ref.invalidate(libraryProvider),
          );
      return _LaunchOutcome(result: result);
    } catch (e) {
      debugPrint('$e');
      return _LaunchOutcome(error: e);
    } finally {
      _endRun(gameId, phone: true);
    }
  }

  void _endRun(String gameId, {required bool phone}) {
    _runs.remove(gameId);
    _ref.read(runningGamesProvider.notifier).remove(gameId);
    if (phone && _phoneGameId == gameId) {
      _phoneGameId = null;
      _notifyPhoneGameEnded();
    }
  }

  Future<bool> closePhoneGame() async {
    try {
      return await _ref.read(phoneScreenHostProvider).closeGame();
    } catch (_) {
      return false;
    }
  }

  Future<bool> releasePhoneGame() async {
    try {
      return await _ref.read(phoneScreenHostProvider).releaseGame();
    } catch (_) {
      return false;
    }
  }

  LaunchDefaults _defaults() => LaunchDefaults(
        prefix: _ref.read(launchPrefixProvider),
        runner: _ref.read(launchRunnerProvider),
        locale: _ref.read(launchLocaleProvider),
        umuGameId: _ref.read(launchUmuGameIdProvider),
      );

  Future<void> launch(BuildContext context, core.Game game) =>
      _runUi(context, game);

  Future<void> runExeInPrefix(BuildContext context, core.Game game) async {
    if (_isBusy(game.id)) return;
    _pickerGameIds.add(game.id);
    String? picked;
    try {
      picked = await runPicker(
        context,
        () => _ref.read(exePickerProvider)(game),
      );
    } finally {
      _pickerGameIds.remove(game.id);
    }
    if (picked == null || !context.mounted) return;
    if (isPortalPath(picked)) {
      Toast(context).show(portalPathMessage);
      return;
    }
    await _runUi(context, game, overrideExe: picked);
  }

  bool _isBusy(String gameId) =>
      _pickerGameIds.contains(gameId) || _runs.containsKey(gameId);

  /// No UI; never throws. 0 ran, 1 failed or busy, 3 game or library unavailable.
  Future<int> playById(
    String gameId, {
    void Function(String message)? log,
  }) async {
    final void Function(String) writeErr =
        log ?? (message) => stderr.writeln(message);
    final loaded = await _loadLibrary(writeErr);
    if (loaded == null) return 3;
    final game = findGame(loaded.library, gameId);
    if (game == null) {
      writeErr('tsumige: no game with id $gameId');
      return 3;
    }
    final existing = _runs[game.id];
    if (_pickerGameIds.contains(game.id) ||
        (existing != null && existing.fromPrefix)) {
      return _busy(game, writeErr);
    }
    final run = existing ?? _start(game);
    if (run == null) return _busy(game, writeErr);
    return _reportOutcome(game, await run.outcome, writeErr);
  }

  /// No UI; never throws. 0 ran, 1 failed or busy, 3 game or library unavailable.
  Future<int> playOnPhone(
    int width,
    int height, {
    void Function(String message)? log,
  }) async {
    final void Function(String) writeErr =
        log ?? (message) => stderr.writeln(message);
    if (_phoneInFlight != null) {
      try {
        await _ref.read(phoneSlotWaitProvider)(
            _phoneInFlight!, _phoneSlotWait);
      } catch (_) {
        writeErr('tsumige: a game is already being played on the phone');
        return 1;
      }
      if (_phoneInFlight != null) {
        writeErr('tsumige: a game is already being played on the phone');
        return 1;
      }
    }
    final done = Completer<void>();
    _phoneInFlight = done.future;
    try {
      try {
        return await _playOnPhone(width, height, writeErr);
      } catch (e) {
        writeErr('tsumige: could not play on the phone: $e');
        return 1;
      }
    } finally {
      if (identical(_phoneInFlight, done.future)) _phoneInFlight = null;
      if (!done.isCompleted) done.complete();
    }
  }

  Future<int> _playOnPhone(
    int width,
    int height,
    void Function(String) writeErr,
  ) async {
    final gameId = await _ref.read(phoneSelectionProvider).take();
    if (gameId == null) {
      writeErr('tsumige: no game was chosen on the phone');
      return 3;
    }
    final loaded = await _loadLibrary(writeErr);
    if (loaded == null) return 3;
    final game = findGame(loaded.library, gameId);
    if (game == null) {
      writeErr('tsumige: no game with id $gameId');
      return 3;
    }
    final existing = _runs[game.id];
    if (existing != null) {
      if (_phoneGameId == game.id) {
        return _attachToPhoneGame(game, existing, writeErr);
      }
      writeErr('tsumige: ${game.title} is already running on this PC');
      return 1;
    }
    if (_phoneGameId != null && _runs.containsKey(_phoneGameId)) {
      writeErr('tsumige: a game is already being played on the phone');
      return 1;
    }
    final host = _ref.read(phoneScreenHostProvider);
    try {
      await host.install(await _ref.read(phoneScriptLoaderProvider)());
    } catch (e) {
      writeErr('tsumige: could not install the phone screen script: $e');
      return 1;
    }
    final run = _start(
      game,
      phoneScreen: PhoneScreen(
        width: width,
        height: height,
        scriptPath: host.scriptPath,
      ),
    );
    if (run == null) {
      writeErr('tsumige: ${game.title} is already running on this PC');
      return 1;
    }
    _phoneGameId = game.id;
    _notifyPhoneGameStarted();
    return _attachToPhoneGame(game, run, writeErr);
  }

  Future<int> _attachToPhoneGame(
    core.Game game,
    _ActiveRun run,
    void Function(String) writeErr,
  ) async {
    final host = _ref.read(phoneScreenHostProvider);
    Future<int> attach() async {
      try {
        return await host.attach();
      } catch (_) {
        return phoneSupervisorFailureExitCode;
      }
    }

    final outcomeFuture = run.outcome;
    final attachFuture = attach();
    var attachCode = phoneSupervisorFailureExitCode;
    final outcomeFirst = await Future.any([
      outcomeFuture.then((_) => true),
      attachFuture.then((code) {
        attachCode = code;
        return false;
      }),
    ]);
    if (outcomeFirst) {
      return _reportOutcome(game, await outcomeFuture, writeErr);
    }
    // The game already ended; report it as before.
    try {
      final settled = await outcomeFuture.timeout(Duration.zero);
      return _reportOutcome(game, settled, writeErr);
    } on TimeoutException {
      // The session ended first; fall through to the attach code.
    }
    if (attachCode == 0) return 0;
    if (attachCode == 3) {
      return _reportOutcome(game, await outcomeFuture, writeErr);
    }
    writeErr(
      'tsumige: lost track of the phone session '
      'while the game is still running',
    );
    return 1;
  }

  void _notifyPhoneGameStarted() {
    unawaited(
      appInstanceChannel
          .invokeMethod<void>('phoneGameStarted')
          .catchError((_) {}),
    );
  }

  void _notifyPhoneGameEnded() {
    unawaited(
      appInstanceChannel
          .invokeMethod<void>('phoneGameEnded')
          .catchError((_) {}),
    );
  }

  Future<core.LoadedLibrary?> _loadLibrary(
    void Function(String message) writeErr,
  ) async {
    try {
      await _ref.read(startupRecoveryProvider.future);
    } catch (e) {
      writeErr('tsumige: startup recovery failed: $e');
    }
    try {
      return await _ref.read(libraryProvider.future);
    } catch (e) {
      writeErr('tsumige: could not load the library: $e');
      return null;
    }
  }

  int _reportOutcome(
    core.Game game,
    _LaunchOutcome outcome,
    void Function(String message) writeErr,
  ) {
    final result = outcome.result;
    if (result == null) {
      final error = outcome.error;
      final reason = error is LaunchConfigError ? error.message : '$error';
      writeErr('tsumige: could not launch ${game.title}: $reason');
      return 1;
    }
    if (result.quickFailure) {
      writeErr(
        'tsumige: ${game.title} exited right away. '
        'Log: ${result.logFile.path}',
      );
      return 1;
    }
    return 0;
  }

  int _busy(core.Game game, void Function(String message) writeErr) {
    writeErr('tsumige: ${game.title} is busy');
    return 1;
  }

  Future<void> _runUi(
    BuildContext context,
    core.Game game, {
    String? overrideExe,
  }) async {
    final run = _start(game, overrideExe: overrideExe);
    if (run == null) return;
    final outcome = await run.outcome;
    if (!context.mounted) return;
    final result = outcome.result;
    if (result != null) {
      if (result.startedInSteam) {
        Toast(context).show(steamUntrackedOnMacOSMessage);
      }
      if (result.quickFailure) {
        Toast(context).showError(
          '${game.title} exited right away. Log: ${result.logFile.path}',
        );
      }
    } else if (outcome.error is LaunchConfigError) {
      Toast(context).showError((outcome.error as LaunchConfigError).message);
    } else {
      Toast(context).showError('Failed to launch ${game.title}');
    }
  }

  /// No await between register and start, so a second caller sees busy.
  _ActiveRun? _start(
    core.Game game, {
    String? overrideExe,
    PhoneScreen? phoneScreen,
  }) {
    if (_isBusy(game.id)) return null;
    final run = (
      outcome: _execute(
        game,
        overrideExe: overrideExe,
        phoneScreen: phoneScreen,
      ),
      fromPrefix: overrideExe != null,
    );
    _runs[game.id] = run;
    return run;
  }

  Future<_LaunchOutcome> _execute(
    core.Game game, {
    String? overrideExe,
    PhoneScreen? phoneScreen,
  }) async {
    try {
      final flatpakSteam = await _useFlatpakSteam(game);
      var refreshed = false;
      final result = await _ref.read(gameRunnerProvider).launch(
            game,
            _defaults(),
            overrideExe: overrideExe,
            umuRunPath: _ref.read(umuRunPathProvider),
            flatpakSteam: flatpakSteam,
            phoneScreen: phoneScreen,
            onSessionRecorded: () {
              refreshed = true;
              _ref.invalidate(libraryProvider);
            },
            onPhase: (phase) {
              // Read the notifier fresh on every callback: it stays the same
              // live instance now that the provider is keep-alive.
              final running = _ref.read(runningGamesProvider.notifier);
              switch (phase) {
                case LaunchPhase.starting:
                  running.setPhase(game.id, LaunchPhase.starting);
                case LaunchPhase.running:
                  running.setPhase(game.id, LaunchPhase.running);
                case LaunchPhase.ended:
                  running.remove(game.id);
              }
            },
          );
      if (result.sessionSeconds != null && !refreshed) {
        _ref.invalidate(libraryProvider);
      }
      return _LaunchOutcome(result: result);
    } catch (e) {
      if (e is! LaunchConfigError) debugPrint('$e');
      return _LaunchOutcome(error: e);
    } finally {
      _endRun(game.id, phone: phoneScreen != null);
    }
  }

  Future<bool> _useFlatpakSteam(core.Game game) async {
    final platform = _ref.read(hostPlatformProvider);
    if (!platform.isLinux ||
        effectiveLaunchMode(game, platform) != core.LaunchMode.steam) {
      return false;
    }
    final hostSteam = platform.inFlatpak
        ? await findOnHostPathAsync('steam')
        : findOnPath('steam', Platform.environment, platform: platform);
    if (hostSteam != null) return false;
    return _ref.read(flatpakSteamDetectorProvider)(platform);
  }
}

/// Keep-alive: auto-dispose could drop the ref before the play ends.
@Riverpod(keepAlive: true)
LaunchActions launchActions(Ref ref) => LaunchActions(ref);

/// Whether the "Run .exe inside prefix…" action applies: Linux with a
/// Wine/Proton (runner) mode. Shared by the detail footer and the Launch tab
/// so the condition cannot drift between the two.
bool showRunExeInPrefix(HostPlatform platform, core.LaunchMode mode) =>
    platform.isLinux &&
    (mode == core.LaunchMode.proton || mode == core.LaunchMode.wine);

/// Tooltip for the run-exe action: the launch phase label while busy, else ''.
String runExePhaseLabel(LaunchPhase? phase) => switch (phase) {
  LaunchPhase.starting => 'Launching…',
  LaunchPhase.running => 'Running',
  // `ended` entries are removed, so this is unreachable.
  LaunchPhase.ended || null => '',
};
