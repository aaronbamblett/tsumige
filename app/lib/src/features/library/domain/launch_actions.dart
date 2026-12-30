// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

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

/// Turns leftover running markers into sessions once per process. A play
/// session that is still running has a marker, so this must not run again
/// mid-game. Invalidates the library when it recorded anything.
@Riverpod(keepAlive: true, retry: _noStartupRetry)
Future<int> startupRecovery(Ref ref) async {
  final dir = ref.watch(dataDirProvider);
  final store = ref.watch(sessionStoreProvider);
  final recovered = await recoverSessions(dir, store);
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
  bool _phoneActive = false;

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

  /// Launches without any UI. Returns 0 when the game ran and ended, 1 when
  /// the launch failed or was refused as busy, and 3 when the game or the
  /// library is unavailable. Never throws.
  Future<int> playById(
    String gameId, {
    void Function(String message)? log,
  }) async {
    final void Function(String) writeErr =
        log ?? (message) => stderr.writeln(message);
    final loaded = await _loadLibrary(writeErr);
    if (loaded == null) return 3;
    final game = _findGame(loaded, gameId);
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

  /// Runs the game the phone chose at [width]x[height] and moves it onto the
  /// hidden phone screen. Same contract as [playById]. Never throws.
  Future<int> playOnPhone(
    int width,
    int height, {
    void Function(String message)? log,
  }) async {
    final void Function(String) writeErr =
        log ?? (message) => stderr.writeln(message);
    if (_phoneActive) {
      writeErr('tsumige: a game is already being played on the phone');
      return 1;
    }
    _phoneActive = true;
    try {
      return await _playOnPhone(width, height, writeErr);
    } finally {
      _phoneActive = false;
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
    final game = _findGame(loaded, gameId);
    if (game == null) {
      writeErr('tsumige: no game with id $gameId');
      return 3;
    }
    if (_isBusy(game.id)) {
      writeErr('tsumige: ${game.title} is already running on this PC');
      return 1;
    }
    final host = _ref.read(phoneScreenHostProvider);
    try {
      await host.install(await _ref.read(phoneScriptLoaderProvider)());
    } catch (e) {
      writeErr('tsumige: could not install the phone screen script: $e');
      return 1;
    }
    var ended = false;
    var placeFailed = false;
    Future<void>? placing;
    Future<void>? closing;
    Future<void> place() async {
      final placed = await host.place();
      if (ended || placed.success) return;
      placeFailed = true;
      writeErr(
        'tsumige: could not move ${game.title} to the phone screen: '
        '${placed.stderr}',
      );
      closing = host.close().then((closed) {
        if (!closed.success) {
          writeErr('tsumige: could not close ${game.title}: ${closed.stderr}');
        }
      });
    }

    final run = _start(
      game,
      phoneScreen: PhoneScreen(
        width: width,
        height: height,
        runTag: phoneRunTag,
      ),
      onPhase: (phase) {
        if (phase == LaunchPhase.running) placing ??= place();
        if (phase == LaunchPhase.ended) ended = true;
      },
    );
    if (run == null) {
      writeErr('tsumige: ${game.title} is already running on this PC');
      return 1;
    }
    final outcome = await run.outcome;
    if (placeFailed) {
      await closing;
      return 1;
    }
    return _reportOutcome(game, outcome, writeErr);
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

  core.Game? _findGame(core.LoadedLibrary loaded, String gameId) {
    core.Game? found;
    for (final candidate in loaded.library.games) {
      if (candidate.id == gameId) found = candidate;
    }
    return found;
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

  /// Registers and starts a run without an await in between, so two callers
  /// cannot both start the game. Null when the game is already busy.
  _ActiveRun? _start(
    core.Game game, {
    String? overrideExe,
    PhoneScreen? phoneScreen,
    void Function(LaunchPhase phase)? onPhase,
  }) {
    if (_isBusy(game.id)) return null;
    final run = (
      outcome: _execute(
        game,
        overrideExe: overrideExe,
        phoneScreen: phoneScreen,
        onPhase: onPhase,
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
    void Function(LaunchPhase phase)? onPhase,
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
              onPhase?.call(phase);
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
      _runs.remove(game.id);
      _ref.read(runningGamesProvider.notifier).remove(game.id);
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

/// Keep-alive: a launch runs for the whole play session, and `_execute`
/// reports its end through this ref. An auto-dispose ref could be dead by then.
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
