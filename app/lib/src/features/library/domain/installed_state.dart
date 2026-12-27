// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/host_platform.dart';
import '../../../core/launch/launch_command.dart';
import '../../../core/launch/launch_modes.dart';
import '../../../core/model.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../data/library_repository.dart';
import 'steam_library.dart';

enum InstalledState { installed, notInstalled, unknown }

final _windowsDrivePattern = RegExp(r'^[A-Za-z]:[/\\]');

/// Whether [path] is an absolute path for [platform] (rejecting relative
/// paths and foreign-OS paths such as `C:\...` on Linux/macOS).
bool isHostAbsolutePath(String path, HostPlatform platform) {
  if (path.isEmpty) return false;
  if (platform.isWindows) {
    return _windowsDrivePattern.hasMatch(path) || path.startsWith(r'\\');
  }
  return path.startsWith('/');
}

/// Awaits [future] with a [timeout], cancelling the timer immediately if
/// [cancelToken] completes early (e.g. on provider disposal).
Future<T?> _awaitWithCancellableTimeout<T>(
  Future<T> future,
  Duration timeout,
  Future<void>? cancelSignal,
) {
  final completer = Completer<T?>();
  final timer = Timer(timeout, () {
    if (!completer.isCompleted) completer.complete(null);
  });
  cancelSignal?.then((_) {
    timer.cancel();
    if (!completer.isCompleted) completer.complete(null);
  });
  future.then(
    (value) {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(value);
    },
    onError: (Object _) {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(null);
    },
  );
  return completer.future;
}

/// Computes the tri-state installed status for every game in [games].
/// Never throws; timeouts and unreadable paths/libraries resolve to [InstalledState.unknown].
Future<Map<String, InstalledState>> computeInstalledStates({
  required List<Game> games,
  required HostPlatform platform,
  required Future<SteamLibraryScan> Function() scanSteam,
  required Future<FileSystemEntityType> Function(String path) checkPathType,
  Map<String, String>? env,
  Duration pathTimeout = const Duration(seconds: 2),
  Future<void>? cancelSignal,
}) async {
  final effectiveEnv = env ?? Platform.environment;
  final result = <String, InstalledState>{};
  SteamLibraryScan? steamScan;

  final needsSteam = games.any(
    (g) =>
        effectiveLaunchMode(g, platform) == LaunchMode.steam &&
        g.launch.steamAppId != null,
  );
  if (needsSteam) {
    steamScan =
        await _awaitWithCancellableTimeout(
          scanSteam(),
          const Duration(seconds: 10),
          cancelSignal,
        ) ??
        const SteamLibraryScan(
          hadRoots: false,
          installedAppIds: {},
          incompleteAppIds: {},
          unreadableLibraries: 1,
          games: [],
        );
  }

  for (final game in games) {
    final mode = effectiveLaunchMode(game, platform);
    if (mode == LaunchMode.steam) {
      final appId = game.launch.steamAppId;
      if (appId == null || steamScan == null) {
        result[game.id] = InstalledState.unknown;
      } else if (steamScan.installedAppIds.contains(appId)) {
        result[game.id] = InstalledState.installed;
      } else if (steamScan.incompleteAppIds.contains(appId) ||
          !steamScan.hadRoots ||
          steamScan.unreadableLibraries > 0) {
        result[game.id] = InstalledState.unknown;
      } else {
        result[game.id] = InstalledState.notInstalled;
      }
      continue;
    }

    final rawExe = game.launch.executable?.trim();
    if (rawExe == null || rawExe.isEmpty) {
      result[game.id] = InstalledState.unknown;
      continue;
    }
    final expanded = expandTilde(rawExe, effectiveEnv);
    if (!isHostAbsolutePath(expanded, platform)) {
      result[game.id] = InstalledState.unknown;
      continue;
    }
    final type = await _awaitWithCancellableTimeout(
      checkPathType(expanded),
      pathTimeout,
      cancelSignal,
    );
    result[game.id] = switch (type) {
      null => InstalledState.unknown,
      FileSystemEntityType.notFound => InstalledState.notInstalled,
      _ => InstalledState.installed,
    };
  }

  return result;
}

typedef InstalledStateScanner = Future<Map<String, InstalledState>> Function(
  List<Game> games,
  HostPlatform platform,
  Future<void>? cancelSignal,
);

/// Injectable installed-state scanner; tests override this to supply
/// deterministic states without hitting disk or Steam.
final installedStateScannerProvider = Provider<InstalledStateScanner>(
  (ref) => (games, platform, cancelSignal) => computeInstalledStates(
        games: games,
        platform: platform,
        scanSteam: () => scanSteamLibraries(platform),
        checkPathType: FileSystemEntity.type,
        cancelSignal: cancelSignal,
      ),
);

/// Debounce clock for [InstalledStates]; tests override this to verify the
/// 10-second focus-refresh debounce deterministically.
final installedStateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

class InstalledStates extends Notifier<Map<String, InstalledState>> {
  static const Duration debounceWindow = Duration(seconds: 10);

  DateTime? _lastRun;
  bool _inFlight = false;
  bool _pending = false;
  int _generation = 0;
  Completer<void>? _disposeCancel;

  @override
  Map<String, InstalledState> build() {
    final cancel = Completer<void>();
    _disposeCancel = cancel;
    ref.onDispose(() {
      _generation++;
      if (!cancel.isCompleted) cancel.complete();
    });
    ref.listen<AsyncValue<LoadedLibrary>>(libraryProvider, (_, next) {
      if (next.hasValue) {
        unawaited(refresh(force: true));
      }
    });
    if (ref.read(libraryProvider).hasValue) {
      Future.microtask(() => refresh(force: true));
    }
    return const {};
  }

  Future<void> refresh({bool force = false}) async {
    final loaded = ref.read(libraryProvider).value;
    if (loaded == null) return;
    final now = ref.read(installedStateClockProvider)();
    if (!force &&
        _lastRun != null &&
        now.difference(_lastRun!) < debounceWindow) {
      return;
    }
    if (_inFlight) {
      _pending = true;
      return;
    }
    _inFlight = true;
    _lastRun = now;
    final gen = ++_generation;
    try {
      final games = List<Game>.of(loaded.library.games);
      final platform = ref.read(hostPlatformProvider);
      final scanner = ref.read(installedStateScannerProvider);
      final next = await scanner(games, platform, _disposeCancel?.future);
      if (gen != _generation) return;
      state = Map<String, InstalledState>.unmodifiable(next);
    } catch (_) {
      // Keep the previous map on unexpected scanner failures.
    } finally {
      _inFlight = false;
      if (_pending && gen == _generation) {
        _pending = false;
        unawaited(refresh(force: true));
      }
    }
  }
}

final installedStatesProvider =
    NotifierProvider<InstalledStates, Map<String, InstalledState>>(
      InstalledStates.new,
    );

/// Game ids confirmed to be not installed. Unknown games are excluded so
/// they count as installed everywhere.
final notInstalledGameIdsProvider = Provider<Set<String>>((ref) {
  final states = ref.watch(installedStatesProvider);
  return {
    for (final entry in states.entries)
      if (entry.value == InstalledState.notInstalled) entry.key,
  };
});
