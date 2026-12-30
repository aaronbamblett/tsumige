// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/launch/launch_command.dart';
import 'package:tsumige/src/core/model.dart';

const defaults = LaunchDefaults(
  prefix: '/defaults/prefix',
  runner: '/defaults/proton',
  locale: 'ja_JP.UTF-8',
  umuGameId: 'umu-default',
);

Game gameWith(LaunchOverrides launch) =>
    Game(id: 'game-1', title: 'Subahibi', launch: launch);

LaunchCommand build(Game game,
        {String? overrideExe,
        Map<String, String> hostEnv = const {},
        String? umuRunPath = '/usr/bin/umu-run'}) =>
    buildLaunchCommand(game, defaults,
        overrideExe: overrideExe, hostEnv: hostEnv, umuRunPath: umuRunPath);

void main() {
  test('proton builds the exact command', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.proton,
      executable: '/games/suba/game.exe',
      arguments: '--fullscreen "data dir"',
      environment: 'EXTRA=yes',
    ));
    expect(
      build(game),
      LaunchCommand(
        executable: '/usr/bin/umu-run',
        args: ['/games/suba/game.exe', '--fullscreen', 'data dir'],
        env: {
          'WINEPREFIX': '/defaults/prefix',
          'GAMEID': 'umu-default',
          'PROTONPATH': '/defaults/proton',
          'LANG': 'ja_JP.UTF-8',
          'LC_ALL': 'ja_JP.UTF-8',
          'EXTRA': 'yes',
        },
        workingDirectory: '/games/suba',
      ),
    );
  });

  test('wine builds the exact command', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.wine,
      executable: '/games/suba/game.exe',
      runner: '/opt/wine-ge/bin/wine',
      prefix: '/games/suba/prefix',
      locale: 'zh_CN.UTF-8',
      arguments: '-a b',
      environment: 'EXTRA=yes',
    ));
    expect(
      build(game),
      LaunchCommand(
        executable: '/opt/wine-ge/bin/wine',
        args: ['/games/suba/game.exe', '-a', 'b'],
        env: {
          'WINEPREFIX': '/games/suba/prefix',
          'LANG': 'zh_CN.UTF-8',
          'LC_ALL': 'zh_CN.UTF-8',
          'EXTRA': 'yes',
        },
        workingDirectory: '/games/suba',
      ),
    );
  });

  test('wine without any runner falls back to wine', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.wine,
      executable: '/games/suba/game.exe',
    ));
    final command = buildLaunchCommand(
      game,
      const LaunchDefaults(
          prefix: '/p',
          locale: '',
          umuGameId: 'umu-default'),
      hostEnv: const {},
    );
    expect(command.executable, 'wine');
    expect(command.args, ['/games/suba/game.exe']);
    expect(command.env, {'WINEPREFIX': '/p'});
  });

  test('native builds the exact command', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.native,
      executable: '/games/suba/start.sh',
      arguments: '--fullscreen',
      environment: 'EXTRA=yes',
    ));
    expect(
      build(game),
      const LaunchCommand(
        executable: '/games/suba/start.sh',
        args: ['--fullscreen'],
        env: {'EXTRA': 'yes'},
        workingDirectory: '/games/suba',
      ),
    );
  });

  test('steam builds the exact command', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.steam,
      steamAppId: 12345,
      environment: 'EXTRA=yes',
    ));
    expect(
      build(game),
      const LaunchCommand(
        executable: 'steam',
        args: ['-applaunch', '12345'],
        env: {'EXTRA': 'yes'},
        workingDirectory: null,
      ),
    );
  });

  test('game overrides beat the defaults for every field', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.wine,
      executable: '/games/other/game.exe',
      runner: '/games/other/wine',
      prefix: '/games/other/prefix',
      locale: 'ko_KR.UTF-8',
      umuGameId: 'umu-other',
      arguments: '--other',
      environment: 'OTHER=1',
    ));
    final command = buildLaunchCommand(
      game,
      const LaunchDefaults(
        prefix: '/defaults/prefix',
        runner: '/defaults/proton',
        locale: 'ja_JP.UTF-8',
        umuGameId: 'umu-default',
      ),
      hostEnv: const {},
    );
    expect(command.executable, '/games/other/wine');
    expect(command.args, ['/games/other/game.exe', '--other']);
    expect(
      command.env,
      {
        'WINEPREFIX': '/games/other/prefix',
        'LANG': 'ko_KR.UTF-8',
        'LC_ALL': 'ko_KR.UTF-8',
        'OTHER': '1',
      },
    );
    expect(command.workingDirectory, '/games/other');
  });

  test('a null runner leaves PROTONPATH out', () {
    final game = gameWith(LaunchOverrides(
      executable: '/games/suba/game.exe',
    ));
    final command = buildLaunchCommand(
      game,
      const LaunchDefaults(
          prefix: '/p',
          locale: 'ja_JP.UTF-8',
          umuGameId: 'umu-default'),
      hostEnv: const {},
      umuRunPath: '/usr/bin/umu-run',
    );
    expect(command.env.containsKey('PROTONPATH'), isFalse);
    expect(command.env['GAMEID'], 'umu-default');
  });

  test('an empty locale leaves LANG and LC_ALL out', () {
    final game = gameWith(LaunchOverrides(
      executable: '/games/suba/game.exe',
      locale: '',
    ));
    final command = buildLaunchCommand(
      game,
      const LaunchDefaults(
          prefix: '/p',
          runner: '/proton',
          locale: '',
          umuGameId: 'umu-default'),
      hostEnv: const {},
      umuRunPath: '/usr/bin/umu-run',
    );
    expect(command.env.containsKey('LANG'), isFalse);
    expect(command.env.containsKey('LC_ALL'), isFalse);
  });

  test('the game environment overrides the generated variables', () {
    final game = gameWith(LaunchOverrides(
      executable: '/games/suba/game.exe',
      environment: 'WINEPREFIX=/custom\nGAMEID=umu-custom',
    ));
    final command = build(game);
    expect(command.env['WINEPREFIX'], '/custom');
    expect(command.env['GAMEID'], 'umu-custom');
  });

  test('overrideExe runs another exe through the same mode and prefix', () {
    final game = gameWith(LaunchOverrides(mode: LaunchMode.proton));
    final command = build(game, overrideExe: '/games/suba/patcher.exe');
    expect(command.executable, '/usr/bin/umu-run');
    expect(command.args.first, '/games/suba/patcher.exe');
    expect(command.env['WINEPREFIX'], '/defaults/prefix');
    expect(command.workingDirectory, '/games/suba');
  });

  test('overrideExe with wine uses the wine runner and omits game args', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.wine,
      arguments: '--fullscreen',
    ));
    final command = build(game, overrideExe: '/games/suba/setup.exe');
    expect(command.executable, 'wine');
    expect(command.args, ['/games/suba/setup.exe']);
    expect(command.workingDirectory, '/games/suba');
  });

  test('overrideExe with steam is rejected', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.steam,
      steamAppId: 12345,
    ));
    expect(
      () => build(game, overrideExe: '/games/suba/patcher.exe'),
      throwsA(isA<LaunchConfigError>().having((e) => e.message, 'message',
          'Run EXE inside prefix needs Proton or Wine')),
    );
  });

  test('overrideExe with native is rejected', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.native,
      executable: '/games/suba/start.sh',
    ));
    expect(
      () => build(game, overrideExe: '/games/suba/other.sh'),
      throwsA(isA<LaunchConfigError>().having((e) => e.message, 'message',
          'Run EXE inside prefix needs Proton or Wine')),
    );
  });

  test('a missing executable is rejected', () {
    final game = gameWith(LaunchOverrides(mode: LaunchMode.wine));
    expect(
      () => build(game),
      throwsA(isA<LaunchConfigError>()
          .having((e) => e.message, 'message', 'No game file set')),
    );
  });

  test('proton without umu-run is rejected', () {
    final game = gameWith(LaunchOverrides(
      executable: '/games/suba/game.exe',
    ));
    expect(
      () => buildLaunchCommand(game, defaults,
          hostEnv: const {}, umuRunPath: null),
      throwsA(isA<LaunchConfigError>().having(
          (e) => e.message, 'message', 'umu-run not found on PATH')),
    );
  });

  test('steam without an app id is rejected', () {
    final game = gameWith(LaunchOverrides(mode: LaunchMode.steam));
    expect(
      () => build(game),
      throwsA(isA<LaunchConfigError>()
          .having((e) => e.message, 'message', 'Steam App ID is not set')),
    );
  });

  test('flatpak wraps the command with display and directory', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.wine,
      executable: '/games/suba/game.exe',
      arguments: '--fullscreen',
      environment: 'EXTRA=yes',
    ));
    final command = build(game, hostEnv: const {
      'FLATPAK_ID': 'com.example.Tsumige',
      'DISPLAY': ':0',
    });
    expect(
      command,
      const LaunchCommand(
        executable: 'flatpak-spawn',
        args: [
          '--host',
          '--env=DISPLAY=:0',
          '--directory=/games/suba',
          '--env=WINEPREFIX=/defaults/prefix',
          '--env=LANG=ja_JP.UTF-8',
          '--env=LC_ALL=ja_JP.UTF-8',
          '--env=EXTRA=yes',
          '--',
          'wine',
          '/games/suba/game.exe',
          '--fullscreen',
        ],
        env: {},
        workingDirectory: null,
      ),
    );
  });

  test('flatpak without DISPLAY leaves it out', () {
    final game = gameWith(LaunchOverrides(
      mode: LaunchMode.native,
      executable: '/games/suba/start.sh',
    ));
    final command =
        build(game, hostEnv: const {'FLATPAK_ID': 'com.example.Tsumige'});
    expect(command.executable, 'flatpak-spawn');
    expect(
      command.args,
      [
        '--host',
        '--directory=/games/suba',
        '--',
        '/games/suba/start.sh',
      ],
    );
    expect(command.env, isEmpty);
    expect(command.workingDirectory, isNull);
  });

  test('flatpak proton wraps the host umu-run', () {
    final game = gameWith(LaunchOverrides(
      executable: '/games/suba/game.exe',
    ));
    final command = build(game, hostEnv: const {
      'FLATPAK_ID': 'com.example.Tsumige',
      'DISPLAY': ':0',
    });
    expect(command.executable, 'flatpak-spawn');
    expect(command.args, contains('umu-run'));
    expect(command.args.last, '/games/suba/game.exe');
  });

  test('findOnPath returns the first match with an injected checker', () {
    final seen = <String>[];
    bool checker(String path) {
      seen.add(path);
      return path == '/opt/bin/umu-run';
    }

    final found = findOnPath('umu-run',
        const {'PATH': '/usr/bin:/opt/bin:/usr/local/bin'},
        isExecutable: checker);
    expect(found, '/opt/bin/umu-run');
    expect(seen, ['/usr/bin/umu-run', '/opt/bin/umu-run']);
  });

  test('findOnPath returns null when nothing matches', () {
    expect(
        findOnPath('umu-run', const {'PATH': '/usr/bin'},
            isExecutable: (_) => false),
        isNull);
    expect(findOnPath('umu-run', const {}), isNull);
  });

  group('findOnHostPath', () {
    test('returns the trimmed path the host shell reports', () {
      late String executable;
      late List<String> arguments;
      final found = findOnHostPath(
        'umu-run',
        runProcess: (exe, args) {
          executable = exe;
          arguments = args;
          return ProcessResult(1, 0, '/usr/bin/umu-run\n', '');
        },
      );
      expect(found, '/usr/bin/umu-run');
      expect(executable, 'flatpak-spawn');
      expect(arguments, ['--host', 'sh', '-c', r'command -v "$1"', 'find', 'umu-run']);
    });

    test('returns null when the host shell exits non-zero', () {
      expect(
        findOnHostPath(
          'umu-run',
          runProcess: (_, _) => ProcessResult(1, 1, '', ''),
        ),
        isNull,
      );
    });

    test('returns null when the host shell prints nothing', () {
      expect(
        findOnHostPath(
          'umu-run',
          runProcess: (_, _) => ProcessResult(1, 0, '\n', ''),
        ),
        isNull,
      );
    });

    test('returns null when the process cannot start', () {
      expect(
        findOnHostPath(
          'umu-run',
          runProcess: (_, _) =>
              throw const ProcessException('flatpak-spawn', []),
        ),
        isNull,
      );
    });
  });

  test('launch commands compare by value', () {
    const a = LaunchCommand(
        executable: 'wine', args: ['x'], env: {'K': 'V'}, workingDirectory: '/g');
    const b = LaunchCommand(
        executable: 'wine', args: ['x'], env: {'K': 'V'}, workingDirectory: '/g');
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(
        a,
        isNot(const LaunchCommand(
            executable: 'wine',
            args: ['y'],
            env: {'K': 'V'},
            workingDirectory: '/g')));
  });

  group('phone play', () {
    const phone = PhoneScreen(width: 2856, height: 1280, runTag: 'phone-1');

    LaunchCommand buildPhone(Game game,
            {Map<String, String> hostEnv = const {},
            String? umuRunPath = '/usr/bin/umu-run',
            HostPlatform? platform}) =>
        buildLaunchCommand(game, defaults,
            hostEnv: hostEnv,
            umuRunPath: umuRunPath,
            platform: platform,
            phoneScreen: phone);

    test('null phoneScreen leaves native, wine and proton unchanged', () {
      final native = gameWith(LaunchOverrides(
        mode: LaunchMode.native,
        executable: '/games/suba/start.sh',
        arguments: '--fullscreen',
        environment: 'EXTRA=yes',
      ));
      final wine = gameWith(LaunchOverrides(
        mode: LaunchMode.wine,
        executable: '/games/suba/game.exe',
        arguments: '-a b',
      ));
      final proton = gameWith(LaunchOverrides(
        mode: LaunchMode.proton,
        executable: '/games/suba/game.exe',
        arguments: '--fullscreen',
      ));
      for (final game in [native, wine, proton]) {
        expect(
          buildLaunchCommand(game, defaults,
              hostEnv: const {},
              umuRunPath: '/usr/bin/umu-run',
              phoneScreen: null),
          build(game),
        );
      }
    });

    test('null phoneScreen leaves flatpak proton unchanged', () {
      const flatpakEnv = {
        'FLATPAK_ID': 'com.example.Tsumige',
        'DISPLAY': ':0',
      };
      final game = gameWith(LaunchOverrides(
        executable: '/games/suba/game.exe',
      ));
      expect(
        buildLaunchCommand(game, defaults,
            hostEnv: flatpakEnv,
            umuRunPath: '/usr/bin/umu-run',
            phoneScreen: null),
        build(game, hostEnv: flatpakEnv),
      );
    });

    test('native is wrapped in gamescope', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.native,
        executable: '/games/suba/start.sh',
        arguments: '--fullscreen',
        environment: 'EXTRA=yes',
      ));
      expect(
        buildPhone(game),
        const LaunchCommand(
          executable: 'gamescope',
          args: [
            '-W',
            '2856',
            '-H',
            '1280',
            '-f',
            '--',
            '/games/suba/start.sh',
            '--fullscreen',
          ],
          env: {'EXTRA': 'yes', 'TSUMIGE_RUN': 'phone-1'},
          workingDirectory: '/games/suba',
        ),
      );
    });

    test('wine is wrapped in gamescope', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.wine,
        executable: '/games/suba/game.exe',
        runner: '/opt/wine-ge/bin/wine',
        arguments: '-a b',
      ));
      expect(
        buildPhone(game),
        const LaunchCommand(
          executable: 'gamescope',
          args: [
            '-W',
            '2856',
            '-H',
            '1280',
            '-f',
            '--',
            '/opt/wine-ge/bin/wine',
            '/games/suba/game.exe',
            '-a',
            'b',
          ],
          env: {
            'WINEPREFIX': '/defaults/prefix',
            'LANG': 'ja_JP.UTF-8',
            'LC_ALL': 'ja_JP.UTF-8',
            'TSUMIGE_RUN': 'phone-1',
          },
          workingDirectory: '/games/suba',
        ),
      );
    });

    test('proton outside flatpak is wrapped in gamescope', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.proton,
        executable: '/games/suba/game.exe',
        arguments: '--fullscreen',
      ));
      expect(
        buildPhone(game),
        const LaunchCommand(
          executable: 'gamescope',
          args: [
            '-W',
            '2856',
            '-H',
            '1280',
            '-f',
            '--',
            '/usr/bin/umu-run',
            '/games/suba/game.exe',
            '--fullscreen',
          ],
          env: {
            'WINEPREFIX': '/defaults/prefix',
            'GAMEID': 'umu-default',
            'PROTONPATH': '/defaults/proton',
            'LANG': 'ja_JP.UTF-8',
            'LC_ALL': 'ja_JP.UTF-8',
            'TSUMIGE_RUN': 'phone-1',
          },
          workingDirectory: '/games/suba',
        ),
      );
    });

    test('proton inside flatpak wraps gamescope with the tag in the env', () {
      final game = gameWith(LaunchOverrides(
        executable: '/games/suba/game.exe',
      ));
      expect(
        buildPhone(game, hostEnv: const {
          'FLATPAK_ID': 'com.example.Tsumige',
          'DISPLAY': ':0',
        }),
        const LaunchCommand(
          executable: 'flatpak-spawn',
          args: [
            '--host',
            '--env=DISPLAY=:0',
            '--directory=/games/suba',
            '--env=WINEPREFIX=/defaults/prefix',
            '--env=GAMEID=umu-default',
            '--env=PROTONPATH=/defaults/proton',
            '--env=LANG=ja_JP.UTF-8',
            '--env=LC_ALL=ja_JP.UTF-8',
            '--env=TSUMIGE_RUN=phone-1',
            '--',
            'gamescope',
            '-W',
            '2856',
            '-H',
            '1280',
            '-f',
            '--',
            'umu-run',
            '/games/suba/game.exe',
          ],
          env: {},
          workingDirectory: null,
        ),
      );
    });

    test('game arguments with spaces survive the wrap', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.proton,
        executable: '/games/suba/game.exe',
        arguments: '--fullscreen "data dir"',
      ));
      final command = buildPhone(game);
      expect(command.executable, 'gamescope');
      expect(
        command.args,
        [
          '-W',
          '2856',
          '-H',
          '1280',
          '-f',
          '--',
          '/usr/bin/umu-run',
          '/games/suba/game.exe',
          '--fullscreen',
          'data dir',
        ],
      );
      expect(command.workingDirectory, '/games/suba');
    });

    test('the tag wins over the game TSUMIGE_RUN', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.native,
        executable: '/games/suba/start.sh',
        environment: 'TSUMIGE_RUN=game-value',
      ));
      final command = buildPhone(game);
      expect(command.env['TSUMIGE_RUN'], 'phone-1');
    });

    test('steam refuses phone play', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.steam,
        steamAppId: 12345,
      ));
      expect(
        () => buildPhone(game),
        throwsA(isA<LaunchConfigError>().having((e) => e.message, 'message',
            "Steam games can't be played from your phone yet")),
      );
    });

    test('non-linux refuses phone play', () {
      final game = gameWith(LaunchOverrides(
        mode: LaunchMode.native,
        executable: '/games/suba/start.sh',
      ));
      for (final platform in [
        const HostPlatform(HostOs.macos),
        const HostPlatform(HostOs.windows),
      ]) {
        expect(
          () => buildPhone(game, platform: platform),
          throwsA(isA<LaunchConfigError>().having(
              (e) => e.message, 'message', 'Phone play needs Linux')),
        );
      }
    });

    test('overrideExe refuses phone play', () {
      final game = gameWith(LaunchOverrides(mode: LaunchMode.proton));
      expect(
        () => buildLaunchCommand(game, defaults,
            overrideExe: '/games/suba/patcher.exe',
            hostEnv: const {},
            umuRunPath: '/usr/bin/umu-run',
            phoneScreen: phone),
        throwsA(isA<LaunchConfigError>().having((e) => e.message, 'message',
            "Patchers can't be run from your phone")),
      );
    });
  });
}
