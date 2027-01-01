// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/phone_host.dart';

const _testVersion = 'test.1';
const _screenScript = '#!/usr/bin/env bash\n# screen\n';
const _certA = '-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----';
const _certB = '-----BEGIN CERTIFICATE-----\nREVG\n-----END CERTIFICATE-----';

class _Call {
  _Call(this.executable, this.args, this.workingDirectory, this.environment);

  final String executable;
  final List<String> args;
  final String? workingDirectory;
  final Map<String, String>? environment;
}

class _FakeRunner {
  _FakeRunner({this.handler});

  final List<_Call> calls = [];
  Future<ProcessResult> Function(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  })?
  handler;

  Future<ProcessResult> call(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    calls.add(_Call(executable, args, workingDirectory, environment));
    if (handler != null) {
      return handler!(
        executable,
        args,
        workingDirectory: workingDirectory,
        environment: environment,
      );
    }
    return ProcessResult(0, 0, '', '');
  }
}

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('tsumige_phone_host_');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  List<int> payloadOf(String text) => utf8.encode(text);

  String digestOf(List<int> bytes) => 'sha256:${sha256.convert(bytes)}';

  PhoneHost makeHost({
    Directory? root,
    HostPlatform? platform,
    _FakeRunner? runner,
    http.Client? httpClient,
    http.Client Function()? downloadClientFactory,
    Future<String?> Function()? addressLookup,
    Map<String, String>? environment,
    String? resolvedExecutable,
    String Function()? localHostname,
    String? sunshineDigest,
  }) {
    final payload = payloadOf('fake sunshine');
    return PhoneHost(
      dir: DataDir((root ?? temp).path),
      platform: platform ?? const HostPlatform(HostOs.linux),
      runCommand: runner?.call,
      httpClient: httpClient,
      downloadClientFactory:
          downloadClientFactory ??
          () => MockClient.streaming((_, _) async {
            return http.StreamedResponse(
              Stream.value(payload),
              200,
              contentLength: payload.length,
            );
          }),
      addressLookup: addressLookup ?? () async => '192.168.1.20',
      wait: (_) async {},
      environment: environment,
      resolvedExecutable: resolvedExecutable,
      localHostname: localHostname ?? () => 'testpc',
      isX64: true,
      sunshineVersion: _testVersion,
      sunshineUrl: 'https://example.com/sunshine.AppImage',
      sunshineSize: payload.length,
      sunshineDigest: sunshineDigest ?? digestOf(payload),
    );
  }

  Future<ProcessResult> notRunning(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    if (executable == 'systemctl' && args.contains('is-active')) {
      return ProcessResult(0, 3, '', '');
    }
    return ProcessResult(0, 0, '', '');
  }

  void fakeInstalled(Directory root) {
    final bin = File(
      p.join(
        root.path,
        'phone',
        'host',
        'app-$_testVersion',
        'squashfs-root',
        'usr',
        'bin',
        'sunshine',
      ),
    );
    bin.parent.createSync(recursive: true);
    bin.writeAsStringSync('#!/bin/sh\n');
  }

  void seedLogin() {
    final state = File(
      p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
    );
    state.parent.createSync(recursive: true);
    state.writeAsStringSync('{"username":"u"}');
  }

  Directory hostDirOf(Directory root) =>
      Directory(p.join(root.path, 'phone', 'host'));

  group('install', () {
    test('success leaves only the finished folder', () async {
      final runner = _FakeRunner(
        handler: (executable, args, {workingDirectory, environment}) async {
          expect(args, ['--appimage-extract']);
          final bin = File(
            p.join(
              workingDirectory!,
              'squashfs-root',
              'usr',
              'bin',
              'sunshine',
            ),
          );
          await bin.parent.create(recursive: true);
          await bin.writeAsString('#!/bin/sh\n');
          return ProcessResult(0, 0, '', '');
        },
      );
      final host = makeHost(runner: runner);
      var last = 0;
      await host.install(onProgress: (received, _) => last = received);
      expect(host.isInstalled, isTrue);
      expect(last, payloadOf('fake sunshine').length);
      expect(
        hostDirOf(temp).listSync().map((e) => p.basename(e.path)).toList(),
        ['app-$_testVersion'],
      );
    });

    test('wrong digest and cancel leave no finished folder', () async {
      final payload = payloadOf('fake sunshine');
      final bad = makeHost(
        downloadClientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(payload),
            200,
            contentLength: payload.length,
          );
        }),
        sunshineDigest: digestOf(payloadOf('other')),
      );
      await expectLater(bad.install(), throwsA(isA<PhoneHostException>()));
      expect(
        Directory(p.join(temp.path, 'phone', 'host', 'app-$_testVersion'))
            .existsSync(),
        isFalse,
      );

      final controller = StreamController<List<int>>();
      final cancelHost = makeHost(
        downloadClientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(controller.stream, 200);
        }),
      );
      final seen = <int>[];
      final installing = cancelHost.install(
        onProgress: (received, _) => seen.add(received),
      );
      controller.add(payload.sublist(0, 4));
      while (seen.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      cancelHost.cancelInstall();
      controller.add(payload.sublist(4));
      await expectLater(
        installing,
        throwsA(
          isA<PhoneHostException>().having(
            (e) => e.message,
            'message',
            contains('cancelled'),
          ),
        ),
      );
      await controller.close();
      expect(
        Directory(p.join(temp.path, 'phone', 'host', 'app-$_testVersion'))
            .existsSync(),
        isFalse,
      );
    });
  });

  group('start', () {
    test('start without Sunshine installed fails before writing', () async {
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await expectLater(
        host.start(_screenScript),
        throwsA(
          isA<PhoneHostException>().having(
            (e) => e.message,
            'message',
            'Sunshine is not installed.',
          ),
        ),
      );
      expect(hostDirOf(temp).existsSync(), isFalse);
      expect(
        runner.calls.where((call) => call.executable == 'systemd-run'),
        isEmpty,
      );
    });

    test('command carries the private folder and never touches sudo', () async {
      fakeInstalled(temp);
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await host.start(_screenScript);
      final launched = runner.calls.firstWhere(
        (call) => call.executable == 'systemd-run',
      );
      expect(launched.args, contains('--setenv=SUNSHINE_MIGRATE_CONFIG=0'));
      expect(
        launched.args,
        contains(
          '--setenv=CONFIGURATION_DIRECTORY=${p.join(temp.path, 'phone', 'host')}',
        ),
      );
      expect(
        launched.args,
        contains(
          'WorkingDirectory=${p.join(temp.path, 'phone', 'host', 'app-$_testVersion', 'squashfs-root')}',
        ),
      );
      expect(launched.args.sublist(launched.args.length - 5), [
        p.join(temp.path, 'phone', 'phone-screen.sh'),
        'guard',
        PhoneHost.unitService,
        '--',
        endsWith('usr/bin/sunshine'),
      ]);
      for (final call in runner.calls) {
        expect(call.executable, isNot('AppRun'));
        for (final arg in call.args) {
          expect(arg, isNot(contains('AppRun')));
          expect(arg, isNot(contains('--install')));
          expect(arg, isNot(contains('--remove')));
          expect(arg, isNot(contains('--creds')));
        }
        expect(call.executable.endsWith('usr/bin/sunshine'), isFalse);
      }
    });

    test('login is written to the state file without starting a process',
        () async {
      fakeInstalled(temp);
      final seed = File(
        p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
      );
      seed.parent.createSync(recursive: true);
      seed.writeAsStringSync(jsonEncode({
        'other': 1,
        'root': {'uniqueid': 'r1', 'named_devices': []},
      }));
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await host.start(_screenScript);
      expect(
        runner.calls
            .where((call) => call.executable.endsWith('usr/bin/sunshine')),
        isEmpty,
      );
      final state =
          jsonDecode(seed.readAsStringSync()) as Map<String, dynamic>;
      expect(state['other'], 1);
      expect((state['root'] as Map)['uniqueid'], 'r1');
      expect(state['username'], isA<String>());
      expect((state['username'] as String).length, greaterThanOrEqualTo(24));
      expect(state['salt'], matches(RegExp(r'^[A-Za-z0-9]{16}$')));
      expect(state['password'], matches(RegExp(r'^[0-9A-F]{64}$')));
      expect(
        FileStat.statSync(seed.path).mode & 0x1FF,
        0x180,
      );
    });

    test('settings file holds the exact keys and the home address', () async {
      fakeInstalled(temp);
      final state = File(
        p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
      );
      state.parent.createSync(recursive: true);
      state.writeAsStringSync('{"username":"u"}');
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await host.start(_screenScript);
      final settings = File(
        p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine.conf'),
      ).readAsStringSync();
      expect(
        settings,
        'port = 28089\n'
        'bind_address = 192.168.1.20\n'
        'origin_web_ui_allowed = pc\n'
        'upnp = disabled\n'
        'system_tray = disabled\n'
        'sunshine_name = testpc (Tsumige)\n'
        'capture = kwin\n'
        'output_name = Virtual-tsumige\n'
        'audio_sink = tsumige-phone\n'
        'lan_encryption_mode = 2\n'
        'wan_encryption_mode = 2\n',
      );
      final apps = jsonDecode(
        File(p.join(temp.path, 'phone', 'host', 'sunshine', 'apps.json'))
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      final entry = (apps['apps'] as List).single as Map<String, dynamic>;
      final hostPath = p.join(temp.path, 'phone', 'host');
      expect(entry['name'], 'Tsumige');
      expect(entry['cmd'], '"${p.join(hostPath, 'sunshine-play.sh')}"');
      expect((entry['prep-cmd'] as List).single, {
        'do': '"${p.join(hostPath, 'sunshine-prep.sh')}"',
        'undo': '"${p.join(hostPath, 'sunshine-finish.sh')}"',
      });
      expect(entry['auto-detach'], isFalse);
      expect(entry['wait-all'], isTrue);
      expect(entry['exit-timeout'], 15);

      runner.handler = (executable, args, {workingDirectory, environment}) =>
          executable == 'pactl'
          ? throw const ProcessException('pactl', [])
          : notRunning(executable, args);
      await host.start(_screenScript);
      expect(
        File(
          p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine.conf'),
        ).readAsStringSync(),
        contains('audio_sink = tsumige-phone\n'),
      );
    });

    test('no network means start fails and nothing is started', () async {
      fakeInstalled(temp);
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(runner: runner, addressLookup: () async => null);
      await expectLater(
        host.start(_screenScript),
        throwsA(
          isA<PhoneHostException>().having(
            (e) => e.message,
            'message',
            'This PC is not connected to a network.',
          ),
        ),
      );
      expect(
        runner.calls.where((call) => call.executable == 'systemd-run'),
        isEmpty,
      );
    });

    test('start timeout stops the unit and throws', () async {
      fakeInstalled(temp);
      final seeded = File(
        p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
      );
      seeded.parent.createSync(recursive: true);
      seeded.writeAsStringSync('{"username":"u"}');
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('busy', 500)),
      );
      await expectLater(
        host.start(_screenScript),
        throwsA(isA<PhoneHostException>()),
      );
      final startedAt = runner.calls.indexWhere(
        (call) => call.executable == 'systemd-run',
      );
      final stoppedAt = runner.calls.indexWhere(
        (call) => call.executable == 'systemctl' && call.args.contains('stop'),
      );
      expect(startedAt, greaterThanOrEqualTo(0));
      expect(stoppedAt, greaterThan(startedAt));
    });

    test('stop ends a start that is waiting for Sunshine', () async {
      fakeInstalled(temp);
      seedLogin();
      final runner = _FakeRunner(handler: notRunning);
      final asked = Completer<void>();
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async {
          if (!asked.isCompleted) asked.complete();
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return http.Response('busy', 500);
        }),
      );
      final starting = expectLater(
        host.start(_screenScript),
        throwsA(isA<PhoneHostException>()),
      );
      await asked.future;
      await host.stop().timeout(const Duration(seconds: 5));
      await starting;
      expect(runner.calls[runner.calls.length - 2].args, [
        '--user',
        'stop',
        PhoneHost.unitService,
      ]);
    });

    test(
      'quitting stops without waiting and keeps a start from launching',
      () async {
        fakeInstalled(temp);
        seedLogin();
        final runner = _FakeRunner(handler: notRunning);
        final host = makeHost(
          runner: runner,
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        );
        final starting = expectLater(
          host.start(_screenScript),
          throwsA(isA<PhoneHostException>()),
        );
        await host.stopSoon();
        await starting;
        expect(
          runner.calls.singleWhere((call) => call.args.contains('stop')).args,
          ['--user', 'stop', '--no-block', PhoneHost.unitService],
        );
        expect(
          runner.calls.where((call) => call.executable == 'systemd-run'),
          isEmpty,
        );
      },
    );
  });

  test('poke stops once Sunshine reports no current game', () async {
    Future<ProcessResult> running(
      String executable,
      List<String> args, {
      String? workingDirectory,
      Map<String, String>? environment,
    }) async {
      if (executable == 'systemctl' && args.contains('is-active')) {
        return ProcessResult(0, 0, '', '');
      }
      return ProcessResult(0, 0, '', '');
    }

    var calls = 0;
    final runner = _FakeRunner(handler: running);
    final host = makeHost(
      runner: runner,
      httpClient: MockClient((_) async {
        calls++;
        if (calls == 1) {
          return http.Response(
            '<root><currentgame>881448767</currentgame></root>',
            200,
          );
        }
        return http.Response('<root><currentgame>0</currentgame></root>', 200);
      }),
    );
    await host.pokeAfterPhonePlay();
    expect(calls, 2);
    expect(
      runner.calls.where((call) => call.executable == 'systemd-run'),
      isEmpty,
    );
    expect(
      runner.calls.where(
        (call) => call.executable == 'systemctl' && call.args.contains('stop'),
      ),
      isEmpty,
    );
  });

  test('address lookup picks the default route and skips tunnels', () {
    const table =
        'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n'
        'tailscale0\t00000000\t00000000\t0003\t0\t0\t10\t00000000\t0\t0\t0\n'
        'docker0\t00000000\t010011AC\t0003\t0\t0\t2000\t00000000\t0\t0\t0\n'
        'eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n'
        'eth0\t0001A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0\n';
    const types = {'tailscale0': 65534, 'docker0': 1, 'eth0': 1};
    expect(
      pickBindAddress(table, {
        'tailscale0': ['100.64.0.2'],
        'docker0': ['172.17.0.1'],
        'eth0': ['192.168.1.10', 'fe80::1'],
      }, types),
      '192.168.1.10',
    );
    expect(pickBindAddress('Iface\tDestination\n', const {}, const {}), isNull);
    expect(
      pickBindAddress(table, const {
        'eth0': ['127.0.0.1'],
      }, types),
      isNull,
    );
  });

  test('address lookup ignores VPN masks and link-local addresses', () {
    const table =
        'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n'
        'vpn0\t00000000\t00000000\t0003\t0\t0\t5\t00000080\t0\t0\t0\n'
        'tun0\t00000000\t00000000\t0003\t0\t0\t6\t00000000\t0\t0\t0\n'
        'eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n';
    const types = {'vpn0': 1, 'tun0': 65534, 'eth0': 1};
    expect(
      pickBindAddress(table, const {
        'vpn0': ['10.8.0.2'],
        'tun0': ['10.9.0.2'],
        'eth0': ['169.254.5.6'],
      }, types),
      isNull,
    );
    expect(
      pickBindAddress(table, const {
        'vpn0': ['10.8.0.2'],
        'tun0': ['10.9.0.2'],
        'eth0': ['169.254.5.6', '192.168.1.11'],
      }, types),
      '192.168.1.11',
    );
  });

  test('address lookup only binds home networks, never the internet', () {
    const table =
        'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n'
        'eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n';
    const types = {'eth0': 1};
    expect(
      pickBindAddress(table, const {
        'eth0': ['8.8.8.8'],
      }, types),
      isNull,
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['8.8.8.8', '10.1.2.3'],
      }, types),
      '10.1.2.3',
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['172.15.0.1'],
      }, types),
      isNull,
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['172.16.0.1'],
      }, types),
      '172.16.0.1',
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['172.31.255.255'],
      }, types),
      '172.31.255.255',
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['172.32.0.1'],
      }, types),
      isNull,
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['192.167.1.1'],
      }, types),
      isNull,
    );
    expect(
      pickBindAddress(table, const {
        'eth0': ['100.64.0.2'],
      }, types),
      isNull,
    );
  });

  test('wrappers survive a space and a quote, and \$ is refused', () async {
    final tricky = Directory(p.join(temp.path, "a b'c"))..createSync();
    final screenArgs = File(p.join(temp.path, 'screen-args.txt'));
    final screen = File(p.join(temp.path, 'screen.sh'))
      ..writeAsStringSync(
        "#!/bin/sh\nprintf '%s\\n' \"\$@\" > '${screenArgs.path}'\n",
      );
    final playArgs = File(p.join(temp.path, 'play-args.txt'));
    final tsumige = File(p.join(temp.path, 'tsumige.sh'))
      ..writeAsStringSync(
        "#!/bin/sh\nprintf '%s\\n' \"\$@\" > '${playArgs.path}'\n",
      );
    for (final file in [screen, tsumige]) {
      expect(Process.runSync('chmod', ['700', file.path]).exitCode, 0);
    }
    fakeInstalled(tricky);
    final trickyState = File(
      p.join(tricky.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
    );
    trickyState.parent.createSync(recursive: true);
    trickyState.writeAsStringSync('{"username":"u"}');
    final runner = _FakeRunner(handler: notRunning);
    final host = makeHost(
      root: tricky,
      runner: runner,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
      resolvedExecutable: tsumige.path,
    );
    await host.start(screen.readAsStringSync());
    final hostPath = p.join(tricky.path, 'phone', 'host');
    for (final name in [
      'sunshine-prep.sh',
      'sunshine-play.sh',
      'sunshine-finish.sh',
    ]) {
      expect(FileStat.statSync(p.join(hostPath, name)).mode & 0x1FF, 0x1C0);
    }
    var result = Process.runSync(
      'bash',
      [p.join(hostPath, 'sunshine-prep.sh')],
      environment: {
        'SUNSHINE_CLIENT_WIDTH': '1280',
        'SUNSHINE_CLIENT_HEIGHT': '800',
      },
    );
    expect(result.exitCode, 0);
    expect(screenArgs.readAsStringSync(), 'up\n1280\n800\n');
    result = Process.runSync(
      'bash',
      [p.join(hostPath, 'sunshine-play.sh')],
      environment: {
        'SUNSHINE_CLIENT_WIDTH': '1280',
        'SUNSHINE_CLIENT_HEIGHT': '800',
      },
    );
    expect(result.exitCode, 0);
    expect(playArgs.readAsStringSync(), '--phone-play\n1280x800\n');

    final dollar = makeHost(root: Directory(p.join(temp.path, 'a\$b')));
    await expectLater(
      dollar.start(_screenScript),
      throwsA(
        isA<PhoneHostException>().having(
          (e) => e.message,
          'message',
          contains(r'$'),
        ),
      ),
    );
    final quoted = makeHost(root: Directory(p.join(temp.path, 'a"b')));
    await expectLater(
      quoted.start(_screenScript),
      throwsA(
        isA<PhoneHostException>().having(
          (e) => e.message,
          'message',
          contains('double quote'),
        ),
      ),
    );
  });

  List<String> splitBoostCommands(String command) {
    final parts = <String>[];
    final current = StringBuffer();
    var inQuotes = false;
    var hasCurrent = false;
    for (var i = 0; i < command.length; i++) {
      final char = command[i];
      if (char == '"') {
        inQuotes = !inQuotes;
        hasCurrent = true;
        continue;
      }
      if (char == ' ' && !inQuotes) {
        if (hasCurrent) {
          parts.add(current.toString());
          current.clear();
          hasCurrent = false;
        }
        continue;
      }
      current.write(char);
      hasCurrent = true;
    }
    if (hasCurrent) parts.add(current.toString());
    return parts;
  }

  test('apps file commands split into one existing file', () async {
    final tricky = Directory(p.join(temp.path, "a b'c"))..createSync();
    fakeInstalled(tricky);
    final state = File(
      p.join(tricky.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
    );
    state.parent.createSync(recursive: true);
    state.writeAsStringSync('{"username":"u"}');
    final runner = _FakeRunner(handler: notRunning);
    final host = makeHost(
      root: tricky,
      runner: runner,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    await host.start(_screenScript);
    final apps = jsonDecode(
      File(p.join(tricky.path, 'phone', 'host', 'sunshine', 'apps.json'))
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final entry = (apps['apps'] as List).single as Map<String, dynamic>;
    final commands = [
      entry['cmd'] as String,
      ...((entry['prep-cmd'] as List).single as Map<String, dynamic>).values
          .cast<String>(),
    ];
    for (final command in commands) {
      final parts = splitBoostCommands(command);
      expect(parts, hasLength(1));
      expect(File(parts.single).existsSync(), isTrue);
    }
  });

  test('flatpak runs host commands through flatpak-spawn', () async {
    fakeInstalled(temp);
    final flatpakState = File(
      p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
    );
    flatpakState.parent.createSync(recursive: true);
    flatpakState.writeAsStringSync('{"username":"u"}');
    Future<ProcessResult> flatpakNotRunning(
      String executable,
      List<String> args, {
      String? workingDirectory,
      Map<String, String>? environment,
    }) async {
      if (args.contains('is-active')) return ProcessResult(0, 3, '', '');
      return ProcessResult(0, 0, '', '');
    }

    final runner = _FakeRunner(handler: flatpakNotRunning);
    final host = makeHost(
      runner: runner,
      platform: const HostPlatform(HostOs.linux, inFlatpak: true),
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    await host.start(_screenScript);
    expect(runner.calls, isNotEmpty);
    for (final call in runner.calls) {
      expect(call.executable, 'flatpak-spawn');
      expect(call.args.first, '--host');
    }
    expect(
      runner.calls.any((call) => call.args.contains('systemd-run')),
      isTrue,
    );
    expect(
      File(p.join(temp.path, 'phone', 'host', 'sunshine-play.sh'))
          .readAsStringSync(),
      contains('flatpak run app.tsumige.Tsumige'),
    );
  });

  group('phones', () {
    void seedState(Map<String, dynamic> state) {
      final file = File(
        p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
      );
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(state));
    }

    Map<String, dynamic> readState() {
      return jsonDecode(
        File(
          p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine_state.json'),
        ).readAsStringSync(),
      ) as Map<String, dynamic>;
    }

    test('add creates root, keeps keys, dedupes and refuses bad pem', () async {
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(runner: runner);
      seedState({
        'username': 'u',
        'salt': 's',
        'password': 'p',
        'other': 1,
        'root': {'uniqueid': 'r1', 'extra': true, 'named_devices': []},
      });
      final added = await host.addPhone('  Pixel\t9\n', _certA);
      expect(added.name, 'Pixel9');
      expect(added.id, isNotEmpty);
      var phones = await host.phones();
      expect(phones.map((p) => p.name), ['Pixel9']);
      expect(phones.single.id, added.id);
      var state = readState();
      expect(state['username'], 'u');
      expect(state['other'], 1);
      expect((state['root'] as Map)['uniqueid'], 'r1');
      expect((state['root'] as Map)['extra'], isTrue);
      final devices = (state['root'] as Map)['named_devices'] as List;
      expect(devices.single['cert'], _certA.trim());
      expect(devices.single['enabled'], isTrue);
      expect(
        FileStat.statSync(
              p.join(
                temp.path,
                'phone',
                'host',
                'sunshine',
                'sunshine_state.json',
              ),
            ).mode &
            0x1FF,
        0x180,
      );

      final renamed = await host.addPhone('Renamed', _certA);
      expect(renamed.id, added.id);
      expect(renamed.name, 'Renamed');
      phones = await host.phones();
      expect(phones, hasLength(1));
      expect(phones.single.name, 'Renamed');

      await expectLater(
        host.addPhone('Bad', 'not a certificate'),
        throwsA(isA<PhoneHostException>()),
      );
      await expectLater(
        host.addPhone('Two', '$_certA\n$_certB'),
        throwsA(isA<PhoneHostException>()),
      );
      expect(await host.phones(), hasLength(1));
    });

    test('stop failure throws and leaves the phone list alone', () async {
      seedState({
        'root': {
          'uniqueid': 'r1',
          'named_devices': [
            {'name': 'A', 'cert': _certA, 'uuid': 'id-a', 'enabled': true},
          ],
        },
      });
      Future<ProcessResult> alwaysActive(
        String executable,
        List<String> args, {
        String? workingDirectory,
        Map<String, String>? environment,
      }) async {
        return ProcessResult(0, 0, '', '');
      }

      final runner = _FakeRunner(handler: alwaysActive);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await expectLater(
        host.stop(),
        throwsA(
          isA<PhoneHostException>().having(
            (e) => e.message,
            'message',
            'Could not stop Sunshine.',
          ),
        ),
      );
      final before = readState();
      await expectLater(
        host.addPhone('New', _certB),
        throwsA(
          isA<PhoneHostException>().having(
            (e) => e.message,
            'message',
            'Could not stop Sunshine.',
          ),
        ),
      );
      expect(readState()['root'], before['root']);
      expect(
        runner.calls.where((call) => call.executable == 'systemd-run'),
        isEmpty,
      );
    });

    test('edit restart rewrites the settings with the current address', () async {
      seedState({
        'username': 'u',
        'root': {'uniqueid': 'r1', 'named_devices': []},
      });
      var active = true;
      Future<ProcessResult> flapping(
        String executable,
        List<String> args, {
        String? workingDirectory,
        Map<String, String>? environment,
      }) async {
        if (executable == 'systemctl' && args.contains('is-active')) {
          return ProcessResult(0, active ? 0 : 3, '', '');
        }
        if (executable == 'systemctl' && args.contains('stop')) {
          active = false;
          return ProcessResult(0, 0, '', '');
        }
        if (executable == 'systemd-run') {
          active = true;
          return ProcessResult(0, 0, '', '');
        }
        return ProcessResult(0, 0, '', '');
      }

      final runner = _FakeRunner(handler: flapping);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
        addressLookup: () async => '192.168.1.99',
      );
      await host.addPhone('Pixel', _certA);
      expect(await host.phones(), hasLength(1));
      final launched = runner.calls.lastWhere(
        (call) => call.executable == 'systemd-run',
      );
      expect(
        launched.args,
        contains(
          '--setenv=CONFIGURATION_DIRECTORY=${p.join(temp.path, 'phone', 'host')}',
        ),
      );
      expect(
        File(p.join(temp.path, 'phone', 'host', 'sunshine', 'sunshine.conf'))
            .readAsStringSync(),
        contains('bind_address = 192.168.1.99\n'),
      );
    });

    test('edits stop first, start after, even when the edit fails', () async {
      seedState({
        'username': 'u',
        'root': {'uniqueid': 'r1', 'named_devices': []},
      });
      var active = true;
      Future<ProcessResult> running(
        String executable,
        List<String> args, {
        String? workingDirectory,
        Map<String, String>? environment,
      }) async {
        if (executable == 'systemctl' && args.contains('is-active')) {
          return ProcessResult(0, active ? 0 : 3, '', '');
        }
        if (executable == 'systemctl' && args.contains('stop')) {
          active = false;
          return ProcessResult(0, 0, '', '');
        }
        if (executable == 'systemd-run') {
          active = true;
          return ProcessResult(0, 0, '', '');
        }
        return ProcessResult(0, 0, '', '');
      }

      final runner = _FakeRunner(handler: running);
      final host = makeHost(
        runner: runner,
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );
      await host.addPhone('Pixel', _certB);
      final stoppedAt = runner.calls.indexWhere(
        (call) => call.executable == 'systemctl' && call.args.contains('stop'),
      );
      final startedAt = runner.calls.indexWhere(
        (call) => call.executable == 'systemd-run',
      );
      expect(stoppedAt, greaterThanOrEqualTo(0));
      expect(startedAt, greaterThan(stoppedAt));
      expect(await host.phones(), hasLength(1));

      runner.calls.clear();
      await expectLater(
        host.addPhone('Bad', 'garbage'),
        throwsA(isA<PhoneHostException>()),
      );
      expect(
        runner.calls.any((call) => call.executable == 'systemd-run'),
        isTrue,
      );
    });

    test('remove drops one entry and ignores unknown ids', () async {
      final runner = _FakeRunner(handler: notRunning);
      final host = makeHost(runner: runner);
      seedState({
        'root': {
          'uniqueid': 'r1',
          'named_devices': [
            {'name': 'A', 'cert': _certA, 'uuid': 'id-a', 'enabled': true},
            {'name': 'B', 'cert': _certB, 'uuid': 'id-b', 'enabled': true},
          ],
        },
      });
      await host.removePhone('id-a');
      expect((await host.phones()).map((p) => p.id), ['id-b']);
      await host.removePhone('missing');
      expect((await host.phones()).map((p) => p.id), ['id-b']);
    });
  });

  test('certificate and key are exposed as files', () {
    final host = makeHost();
    expect(
      host.certificateFile.path,
      p.join(
        temp.path,
        'phone',
        'host',
        'sunshine',
        'credentials',
        'cacert.pem',
      ),
    );
    expect(
      host.privateKeyFile.path,
      p.join(
        temp.path,
        'phone',
        'host',
        'sunshine',
        'credentials',
        'cakey.pem',
      ),
    );
  });

  test('two overlapping calls run one after the other', () async {
    final order = <String>[];
    final runner = _FakeRunner(
      handler: (executable, args, {workingDirectory, environment}) async {
        if (executable == 'systemctl' && args.contains('is-active')) {
          return ProcessResult(0, 3, '', '');
        }
        order.add('begin');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        order.add('end');
        return ProcessResult(0, 0, '', '');
      },
    );
    final host = makeHost(runner: runner);
    await Future.wait([host.stop(), host.stop()]);
    expect(order, ['begin', 'end', 'begin', 'end']);
  });
}
