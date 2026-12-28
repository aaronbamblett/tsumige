// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/host_platform.dart';
import '../../../core/launch/game_runner.dart';
import '../../../core/launch/launch_command.dart';
import '../../../core/launch/launch_modes.dart';
import '../../../core/launch/process_table.dart';
import '../../../core/launch/session_recorder.dart';
import '../../../core/model.dart' as core;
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

class LaunchActions {
  LaunchActions(this._ref);

  final Ref _ref;
  final Set<String> _busyGameIds = <String>{};

  LaunchDefaults _defaults() => LaunchDefaults(
        prefix: _ref.read(launchPrefixProvider),
        runner: _ref.read(launchRunnerProvider),
        locale: _ref.read(launchLocaleProvider),
        umuGameId: _ref.read(launchUmuGameIdProvider),
      );

  Future<void> launch(BuildContext context, core.Game game) =>
      _run(context, game);

  Future<void> runExeInPrefix(BuildContext context, core.Game game) async {
    if (_busyGameIds.contains(game.id)) return;
    _busyGameIds.add(game.id);
    String? picked;
    try {
      picked = await runPicker(
        context,
        () => _ref.read(exePickerProvider)(game),
      );
    } finally {
      _busyGameIds.remove(game.id);
    }
    if (picked == null || !context.mounted) return;
    if (isPortalPath(picked)) {
      Toast(context).show(portalPathMessage);
      return;
    }
    await _run(context, game, overrideExe: picked);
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

  Future<void> _run(BuildContext context, core.Game game,
      {String? overrideExe}) async {
    if (!_busyGameIds.add(game.id)) return;
    try {
      final flatpakSteam = await _useFlatpakSteam(game);
      var refreshed = false;
      final result = await _ref.read(gameRunnerProvider).launch(
            game,
            _defaults(),
            overrideExe: overrideExe,
            umuRunPath: _ref.read(umuRunPathProvider),
            flatpakSteam: flatpakSteam,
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
      if (!context.mounted) return;
      if (result.startedInSteam) {
        Toast(context).show(steamUntrackedOnMacOSMessage);
      }
      if (result.quickFailure) {
        Toast(context).showError(
          '${game.title} exited right away. Log: ${result.logFile.path}',
        );
      }
    } on LaunchConfigError catch (e) {
      if (context.mounted) Toast(context).showError(e.message);
    } catch (e) {
      debugPrint('$e');
      if (context.mounted) {
        Toast(context).showError('Failed to launch ${game.title}');
      }
    } finally {
      _busyGameIds.remove(game.id);
      _ref.read(runningGamesProvider.notifier).remove(game.id);
    }
  }
}

/// Keep-alive: a launch runs for the whole play session, and `_run` reports
/// its end through this ref. An auto-dispose ref could be dead by then.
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
