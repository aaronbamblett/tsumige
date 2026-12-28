// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../constants/app_distribution.dart';
import '../../../core/host_platform.dart';
import '../../../core/launch/launch_command.dart';
import '../../../core/launch/launch_modes.dart';
import '../../../core/model.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../data/library_repository.dart';
import 'steam_library.dart';

enum InstalledState { installed, notInstalled, unknown }

final _windowsDrivePattern = RegExp(r'^[A-Za-z]:[/\\]');

/// Host paths masked or excluded by Flatpak's `--filesystem=host` sandbox.
const List<String> _flatpakHostMaskedPrefixes = [
  '/app',
  '/bin',
  '/etc',
  '/lib',
  '/lib32',
  '/lib64',
  '/sbin',
  '/tmp',
  '/usr',
  '/var/run',
];

bool _isFlatpakMaskedPath(String path) {
  final normalized = p.posix.normalize(path);
  for (final prefix in _flatpakHostMaskedPrefixes) {
    if (normalized == prefix || normalized.startsWith('$prefix/')) return true;
  }
  return false;
}

/// Whether [path] is an absolute path for [platform] (rejecting relative
/// paths and foreign-OS paths such as `C:\...` on Linux/macOS).
bool isHostAbsolutePath(String path, HostPlatform platform) {
  if (path.isEmpty) return false;
  if (platform.isWindows) {
    return _windowsDrivePattern.hasMatch(path) || path.startsWith(r'\\');
  }
  return path.startsWith('/');
}

/// Checks [path] on the real filesystem, distinguishing a confirmed missing
/// file (nearest existing ancestor directory is readable) from an unreadable
/// path or dead mount ([InstalledState.unknown]).
Future<InstalledState> checkLocalPathInstalled(String path) async {
  try {
    final type = await FileSystemEntity.type(path);
    if (type != FileSystemEntityType.notFound) return InstalledState.installed;
    // `FileSystemEntity.type` returns `notFound` for permission errors and
    // broken mounts too; walk up to the nearest existing ancestor and verify
    // it can be listed before claiming the file is absent.
    var dir = p.dirname(path);
    for (var depth = 0; depth < 64; depth++) {
      final parentType = await FileSystemEntity.type(dir);
      if (parentType == FileSystemEntityType.directory) {
        await Directory(dir).list(followLinks: false).take(1).toList();
        return InstalledState.notInstalled;
      }
      if (parentType != FileSystemEntityType.notFound) {
        return InstalledState.notInstalled;
      }
      final next = p.dirname(dir);
      if (next == dir) return InstalledState.unknown;
      dir = next;
    }
    return InstalledState.unknown;
  } catch (_) {
    return InstalledState.unknown;
  }
}

Future<SteamLibraryScan> _scanSteamInIsolate(
  HostPlatform platform,
  Map<String, String> env,
) => Isolate.run(() => scanSteamLibraries(platform, env: env));

/// Awaits [future] with a [timeout], cancelling the timer immediately if
/// [cancelSignal] completes early (e.g. on provider disposal).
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
  Future<FileSystemEntityType> Function(String path)? checkPathType,
  Future<InstalledState> Function(String path)? checkPathState,
  Map<String, String>? env,
  Duration pathTimeout = const Duration(seconds: 2),
  Future<void>? cancelSignal,
}) async {
  final effectiveEnv = env ?? Platform.environment;
  final inFlatpak = platform.inFlatpak || isFlatpakEnvironment(effectiveEnv);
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
    if (inFlatpak && _isFlatpakMaskedPath(expanded)) {
      result[game.id] = InstalledState.unknown;
      continue;
    }
    if (checkPathState != null) {
      result[game.id] =
          await _awaitWithCancellableTimeout(
            checkPathState(expanded),
            pathTimeout,
            cancelSignal,
          ) ??
          InstalledState.unknown;
    } else if (checkPathType != null) {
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
    } else {
      result[game.id] =
          await _awaitWithCancellableTimeout(
            checkLocalPathInstalled(expanded),
            pathTimeout,
            cancelSignal,
          ) ??
          InstalledState.unknown;
    }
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
        scanSteam: () => _scanSteamInIsolate(
          platform,
          Map<String, String>.from(Platform.environment),
        ),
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
      if (next.hasValue && !next.isLoading) {
        unawaited(refresh(force: true));
      }
    });
    final initial = ref.read(libraryProvider);
    if (initial.hasValue && !initial.isLoading) {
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
