// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../host_platform.dart';
import '../model.dart';
import 'args.dart';
import 'env.dart';
import 'launch_modes.dart';

class LaunchConfigError implements Exception {
  final String message;

  const LaunchConfigError(this.message);

  @override
  String toString() => 'LaunchConfigError: $message';
}

class LaunchDefaults {
  final String prefix;
  final String? runner;
  final String locale;
  final String umuGameId;

  const LaunchDefaults({
    required this.prefix,
    this.runner,
    required this.locale,
    required this.umuGameId,
  });
}

/// Runs the game under the supervisor at the phone size.
class PhoneScreen {
  const PhoneScreen({
    required this.width,
    required this.height,
    required this.scriptPath,
  });

  final int width;
  final int height;
  final String scriptPath;

  @override
  bool operator ==(Object other) =>
      other is PhoneScreen &&
      other.width == width &&
      other.height == height &&
      other.scriptPath == scriptPath;

  @override
  int get hashCode => Object.hash(width, height, scriptPath);

  @override
  String toString() => 'PhoneScreen(${width}x$height, script: $scriptPath)';
}

class LaunchCommand {
  final String executable;
  final List<String> args;
  final Map<String, String> env;
  final String? workingDirectory;

  const LaunchCommand({
    required this.executable,
    required this.args,
    required this.env,
    this.workingDirectory,
  });

  @override
  bool operator ==(Object other) =>
      other is LaunchCommand &&
      other.executable == executable &&
      other.workingDirectory == workingDirectory &&
      _listsEqual(other.args, args) &&
      _mapsEqual(other.env, env);

  @override
  int get hashCode => Object.hash(
        executable,
        Object.hashAll(args),
        Object.hashAllUnordered(
            [for (final e in env.entries) Object.hash(e.key, e.value)]),
        workingDirectory,
      );

  @override
  String toString() =>
      'LaunchCommand($executable, args: $args, env: $env, wd: $workingDirectory)';
}

bool _listsEqual(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapsEqual(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final key in a.keys) {
    if (b[key] != a[key]) return false;
  }
  return true;
}

const _appImageVars = ['APPIMAGE', 'APPDIR', 'ARGV0', 'OWD'];

const _appDirPathVars = [
  'LD_LIBRARY_PATH',
  'LD_PRELOAD',
  'PATH',
  'XDG_DATA_DIRS',
  'GSETTINGS_SCHEMA_DIR',
  'QT_PLUGIN_PATH',
  'GDK_PIXBUF_MODULE_FILE',
  'PYTHONPATH',
];

/// The environment a launched game gets: the host's, minus the AppImage's own
/// variables when running from one, then the game's own variables.
Map<String, String> gameEnvironment(
  Map<String, String> hostEnv,
  Map<String, String> gameEnv, {
  required HostPlatform platform,
}) {
  final base = platform.inAppImage ? cleanAppImageEnv(hostEnv) : hostEnv;
  return {...base, ...gameEnv};
}

/// Drops the AppImage's variables and every path entry inside `$APPDIR`. A
/// path variable left with no entries is removed.
Map<String, String> cleanAppImageEnv(Map<String, String> hostEnv) {
  final cleaned = {...hostEnv}
    ..removeWhere((key, _) => _appImageVars.contains(key));
  final appDir = hostEnv['APPDIR'];
  if (appDir == null || appDir.isEmpty) return cleaned;
  final root = appDir.endsWith('/')
      ? appDir.substring(0, appDir.length - 1)
      : appDir;
  if (root.isEmpty) return cleaned;
  bool inside(String entry) => entry == root || entry.startsWith('$root/');
  for (final key in _appDirPathVars) {
    final value = cleaned[key];
    if (value == null) continue;
    final entries = value.split(':');
    final kept = entries.where((entry) => !inside(entry)).toList();
    if (kept.length == entries.length) continue;
    if (kept.isEmpty) {
      cleaned.remove(key);
    } else {
      cleaned[key] = kept.join(':');
    }
  }
  return cleaned;
}

String? _parentDir(String exe, p.Context context) {
  final dir = context.dirname(exe);
  if (dir == '.' || dir.isEmpty) return null;
  return dir;
}

/// Expands a leading `~/` with `HOME` so the default prefix pref
/// (`~/Games/tsumige/prefix`) resolves without a shell.
String expandTilde(String value, Map<String, String> hostEnv) {
  if (!value.startsWith('~/')) return value;
  final home = hostEnv['HOME'];
  if (home == null || home.isEmpty) return value;
  return '$home/${value.substring(2)}';
}

String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;

/// Why [game] cannot be started from a paired phone, or null when it can.
/// Steam games and patcher tools have no phone path; the server reuses this
/// text for its library and play answers so both stay identical.
String? phonePlayRefusal(
  Game game,
  HostPlatform host, {
  String? overrideExe,
}) {
  final mode = effectiveLaunchMode(game, host);
  if (mode == LaunchMode.steam) {
    return "Steam games can't be played from your phone yet";
  }
  if (overrideExe != null) return "Patchers can't be run from your phone";
  return null;
}

LaunchCommand buildLaunchCommand(
  Game game,
  LaunchDefaults defaults, {
  String? overrideExe,
  required Map<String, String> hostEnv,
  String? umuRunPath,
  bool flatpakSteam = false,
  HostPlatform? platform,
  PhoneScreen? phoneScreen,
}) {
  final host = platform ?? HostPlatform.fromEnvironment(hostEnv);
  final mode = effectiveLaunchMode(game, host);
  if (phoneScreen != null) {
    if (host.os != HostOs.linux) {
      throw const LaunchConfigError('Phone play needs Linux');
    }
    final refusal =
        phonePlayRefusal(game, host, overrideExe: overrideExe);
    if (refusal != null) throw LaunchConfigError(refusal);
  }
  final unavailable = launchModeUnavailableMessage(mode, host);
  if (unavailable != null) throw LaunchConfigError(unavailable);
  final extraEnv = parseEnv(game.launch.environment ?? '');
  final inFlatpak = host.inFlatpak;
  LaunchCommand command;
  if (mode == LaunchMode.steam) {
    if (overrideExe != null) {
      throw const LaunchConfigError(
          'Run EXE inside prefix needs Proton or Wine');
    }
    final appId = game.launch.steamAppId;
    if (appId == null) {
      throw const LaunchConfigError('Steam App ID is not set');
    }
    command = switch (host.os) {
      HostOs.linux => flatpakSteam
          ? LaunchCommand(
              executable: 'flatpak',
              args: [
                'run',
                'com.valvesoftware.Steam',
                '-applaunch',
                '$appId',
              ],
              env: extraEnv,
              workingDirectory: null,
            )
          : LaunchCommand(
              executable: 'steam',
              args: ['-applaunch', '$appId'],
              env: extraEnv,
              workingDirectory: null,
            ),
      HostOs.macos => LaunchCommand(
          executable: 'open',
          args: ['steam://rungameid/$appId'],
          env: extraEnv,
          workingDirectory: null,
        ),
      HostOs.windows => LaunchCommand(
          executable: 'explorer.exe',
          args: ['steam://rungameid/$appId'],
          env: extraEnv,
          workingDirectory: null,
        ),
    };
  } else {
    if (overrideExe != null && mode == LaunchMode.native) {
      throw const LaunchConfigError(
          'Run EXE inside prefix needs Proton or Wine');
    }
    final rawExe = overrideExe ?? game.launch.executable;
    if (rawExe == null || rawExe.isEmpty) {
      throw const LaunchConfigError('No game file set');
    }
    final exe = expandTilde(rawExe, hostEnv);
    // Run EXE inside prefix launches a patcher/config tool, never with the
    // game's own launch arguments.
    final extraArgs = overrideExe != null
        ? const <String>[]
        : splitArgs(game.launch.arguments ?? '', windows: host.isWindows);
    final workingDirectory = _parentDir(
      exe,
      p.Context(style: host.isWindows ? p.Style.windows : p.Style.posix),
    );
    switch (mode) {
      case LaunchMode.native:
        final trimmedExe = exe.endsWith('/') && exe.length > 1
            ? exe.substring(0, exe.length - 1)
            : exe;
        final isAppBundle =
            host.isMacOS && trimmedExe.toLowerCase().endsWith('.app');
        command = LaunchCommand(
          executable: isAppBundle ? 'open' : exe,
          args: isAppBundle
              ? ['-W', '-n', trimmedExe, '--args', ...extraArgs]
              : extraArgs,
          env: extraEnv,
          workingDirectory: isAppBundle ? null : workingDirectory,
        );
      case LaunchMode.wine:
        // defaults.runner holds the Proton version folder, so Wine mode only
        // uses a per-game Wine binary override or `wine` on PATH.
        final runner = expandTilde(_nonEmpty(game.launch.runner) ?? 'wine', hostEnv);
        final locale = game.launch.locale ?? defaults.locale;
        final prefix = _nonEmpty(game.launch.prefix) ?? defaults.prefix;
        final env = <String, String>{
          'WINEPREFIX': expandTilde(prefix, hostEnv),
        };
        if (locale.isNotEmpty) {
          env['LANG'] = locale;
          env['LC_ALL'] = locale;
        }
        env.addAll(extraEnv);
        command = LaunchCommand(
          executable: runner,
          args: [exe, ...extraArgs],
          env: env,
          workingDirectory: workingDirectory,
        );
      case LaunchMode.proton:
        if (umuRunPath == null) {
          throw const LaunchConfigError('umu-run not found on PATH');
        }
        final rawRunner =
            _nonEmpty(game.launch.runner) ?? _nonEmpty(defaults.runner);
        final runner =
            rawRunner == null ? null : expandTilde(rawRunner, hostEnv);
        final locale = game.launch.locale ?? defaults.locale;
        final prefix = _nonEmpty(game.launch.prefix) ?? defaults.prefix;
        final env = <String, String>{
          'WINEPREFIX': expandTilde(prefix, hostEnv),
          'GAMEID': _nonEmpty(game.launch.umuGameId) ?? defaults.umuGameId,
        };
        if (runner != null) env['PROTONPATH'] = runner;
        if (locale.isNotEmpty) {
          env['LANG'] = locale;
          env['LC_ALL'] = locale;
        }
        env.addAll(extraEnv);
        command = LaunchCommand(
          executable: inFlatpak ? 'umu-run' : umuRunPath,
          args: [exe, ...extraArgs],
          env: env,
          workingDirectory: workingDirectory,
        );
      case LaunchMode.steam:
        throw StateError('unreachable');
    }
  }
  if (phoneScreen != null) {
    command = LaunchCommand(
      executable: phoneScreen.scriptPath,
      args: [
        'run',
        '${phoneScreen.width}',
        '${phoneScreen.height}',
        '--',
        command.executable,
        ...command.args,
      ],
      env: command.env,
      workingDirectory: command.workingDirectory,
    );
  }
  if (!inFlatpak) return command;
  final wrapped = <String>['--host'];
  final display = hostEnv['DISPLAY'];
  if (display != null) wrapped.add('--env=DISPLAY=$display');
  if (command.workingDirectory != null) {
    wrapped.add('--directory=${command.workingDirectory}');
  }
  for (final entry in command.env.entries) {
    wrapped.add('--env=${entry.key}=${entry.value}');
  }
  wrapped.add('--');
  wrapped.add(command.executable);
  wrapped.addAll(command.args);
  return LaunchCommand(
    executable: 'flatpak-spawn',
    args: wrapped,
    env: const {},
    workingDirectory: null,
  );
}

String? findOnPath(
  String name,
  Map<String, String> hostEnv, {
  bool Function(String path)? isExecutable,
  HostPlatform? platform,
}) {
  final check = isExecutable ?? ((path) => File(path).existsSync());
  final host = platform ?? HostPlatform.fromEnvironment(hostEnv);
  final pathVar = hostEnv['PATH'];
  if (pathVar == null || pathVar.isEmpty) return null;
  if (host.isWindows) {
    final extensions = (hostEnv['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD')
        .split(';')
        .where((ext) => ext.isNotEmpty)
        .toList();
    final lowerName = name.toLowerCase();
    final endsWithExt = extensions.any(
      (ext) => lowerName.endsWith(ext.toLowerCase()),
    );
    for (final dir in pathVar.split(';')) {
      if (dir.isEmpty) continue;
      final candidates = [
        if (endsWithExt) p.windows.join(dir, name),
        for (final ext in extensions) p.windows.join(dir, '$name$ext'),
      ];
      for (final candidate in candidates) {
        if (check(candidate)) return candidate;
      }
    }
    return null;
  }
  for (final dir in pathVar.split(':')) {
    if (dir.isEmpty) continue;
    final candidate = p.join(dir, name);
    if (check(candidate)) return candidate;
  }
  return null;
}

/// Looks [name] up on the host PATH from inside a Flatpak, where the sandbox
/// PATH does not list host tools. Null when the host shell cannot find it.
String? findOnHostPath(
  String name, {
  ProcessResult Function(String, List<String>)? runProcess,
}) {
  final run = runProcess ?? Process.runSync;
  try {
    final result = run('flatpak-spawn', [
      '--host',
      'sh',
      '-c',
      r'command -v "$1"',
      'find',
      name,
    ]);
    if (result.exitCode != 0) return null;
    final path = (result.stdout as String).trim();
    return path.isEmpty ? null : path;
  } catch (_) {
    return null;
  }
}

Future<String?> findOnHostPathAsync(
  String name, {
  Future<ProcessResult> Function(String, List<String>)? runProcess,
}) async {
  final run = runProcess ?? Process.run;
  try {
    final result = await run('flatpak-spawn', [
      '--host',
      'sh',
      '-c',
      r'command -v "$1"',
      'find',
      name,
    ]);
    if (result.exitCode != 0) return null;
    final path = (result.stdout as String).trim();
    return path.isEmpty ? null : path;
  } catch (_) {
    return null;
  }
}

/// Whether Flatpak Steam (`com.valvesoftware.Steam`) is installed on the host.
Future<bool> hasFlatpakSteam(
  HostPlatform platform, {
  Future<ProcessResult> Function(String, List<String>)? runProcess,
}) async {
  if (!platform.isLinux) return false;
  final run = runProcess ?? Process.run;
  try {
    final args = [
      if (platform.inFlatpak) ...['--host', 'flatpak'],
      'info',
      'com.valvesoftware.Steam',
    ];
    final exe = platform.inFlatpak ? 'flatpak-spawn' : 'flatpak';
    final result = await run(exe, args);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}
