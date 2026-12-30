// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _stubNames = [
  'systemd-run',
  'systemctl',
  'kscreen-doctor',
  'busctl',
  'bwrap',
  'krfb-virtualmonitor',
  'gamescope',
];

const _realTools = [
  'awk',
  'sed',
  'grep',
  'head',
  'base64',
  'tr',
  'cat',
  'cp',
  'sleep',
  'mkdir',
  'chmod',
];

const _stubHeader = r'''#!/bin/bash
{ printf 'CALL %s\n' "${0##*/}"; for a in "$@"; do printf 'ARG %s\n' "$a"; done; } >> "$TSUMIGE_TEST_LOG"
D=$TSUMIGE_STUB_DIR
''';

const _stubBodies = <String, String>{
  'systemd-run': r'''
case " $* " in
  *" --unit=tsumige-screen "*) [ -f "$D/kscreen-after.txt" ] && cp "$D/kscreen-after.txt" "$D/kscreen.txt" ;;
esac
exit 0
''',
  'systemctl': r'''
case " $* " in
  *" show-environment "*) echo WAYLAND_DISPLAY=wayland-1 ;;
esac
exit 0
''',
  'kscreen-doctor': r'''
case " $* " in
  *" -o "*) cat "$D/kscreen.txt" ;;
  *priority.1*) [ -f "$D/kscreen-restored.txt" ] && cp "$D/kscreen-restored.txt" "$D/kscreen.txt" ;;
esac
exit 0
''',
  'busctl': r'''
case " $* " in
  *" list"*) cat "$D/busctl-list.txt" ;;
  *" loadScript "*) echo "i 7" ;;
  *" Match "*) cat "$D/match.txt" 2>/dev/null ;;
  *" getWindowInfo "*)
    u=${!#}
    f=$D/info-${u//[\{\}]/}.txt
    if [ -f "$f" ]; then cat "$f"; else exit 1; fi
    ;;
esac
exit 0
''',
  'bwrap': 'exit 0\n',
  'krfb-virtualmonitor': 'exit 0\n',
  'gamescope': 'exit 0\n',
};

String? _findReal(String name) {
  for (final dir in (Platform.environment['PATH'] ?? '').split(':')) {
    final f = File(p.join(dir, name));
    if (f.existsSync()) return f.path;
  }
  return null;
}

String kscreen(List<(String, int, String, String)> outputs) {
  final b = StringBuffer();
  for (final (name, prio, origin, size) in outputs) {
    b.write('\x1b[01;32mOutput: \x1b[0;0m1 $name 242db0df-dff7-4df8-91ed-2357abd517df\n');
    if (!name.startsWith('Virtual')) {
      b.write('\t\x1b[01;32menabled\x1b[0;0m\n');
    }
    b.write('\t\x1b[01;32mconnected\x1b[0;0m\n');
    b.write('\t\x1b[01;32mpriority $prio\x1b[0;0m\n');
    b.write('\t\x1b[01;33mDisplayPort\x1b[0;0m\n');
    b.write('\t\x1b[01;33mGeometry: \x1b[0;0m$origin $size\n');
  }
  return b.toString();
}

class Phone {
  Phone({Set<String> omit = const {}}) {
    root = Directory.systemTemp.createTempSync('tsumige_phone_');
    bin = Directory(p.join(root.path, 'bin'))..createSync();
    stub = Directory(p.join(root.path, 'stub'))..createSync();
    xdg = Directory(p.join(root.path, 'xdg'))..createSync();
    proc = Directory(p.join(root.path, 'proc'))..createSync();
    log = File(p.join(root.path, 'calls.log'));
    for (final name in _stubNames) {
      if (omit.contains(name)) continue;
      final f = File(p.join(bin.path, name));
      f.writeAsStringSync('$_stubHeader${_stubBodies[name]}');
      Process.runSync('chmod', ['755', f.path]);
    }
    for (final name in _realTools) {
      final target = _findReal(name);
      if (target != null) Link(p.join(bin.path, name)).createSync(target);
    }
    busctlList('org.kde.KWin');
  }

  late final Directory root;
  late final Directory bin;
  late final Directory stub;
  late final Directory xdg;
  late final Directory proc;
  late final File log;

  Map<String, String> get env => {
    'PATH': bin.path,
    'XDG_RUNTIME_DIR': xdg.path,
    'TSUMIGE_PROC_ROOT': proc.path,
    'TSUMIGE_TICK': '0.01',
    'TSUMIGE_TEST_LOG': log.path,
    'TSUMIGE_STUB_DIR': stub.path,
    'WAYLAND_DISPLAY': 'wayland-1',
  };

  String get stateDir => p.join(xdg.path, 'tsumige-phone');

  void put(String name, String text) {
    File(p.join(stub.path, name)).writeAsStringSync(text);
  }

  void busctlList(String names) {
    put('busctl-list.txt', '$names\n');
  }

  void addProcess(
    String pid, {
    required List<String> environ,
    required String comm,
    required int ppid,
  }) {
    final dir = Directory(p.join(proc.path, pid))..createSync(recursive: true);
    final bytes = <int>[];
    for (final entry in environ) {
      bytes
        ..addAll(entry.codeUnits)
        ..add(0);
    }
    File(p.join(dir.path, 'environ')).writeAsBytesSync(bytes);
    File(p.join(dir.path, 'comm')).writeAsStringSync('$comm\n');
    File(p.join(dir.path, 'status')).writeAsStringSync('Name:\t$comm\nPPid:\t$ppid\n');
  }

  List<List<String>> calls() {
    final out = <List<String>>[];
    if (!log.existsSync()) return out;
    for (final line in log.readAsLinesSync()) {
      if (line.startsWith('CALL ')) {
        out.add([line.substring(5)]);
      } else if (line.startsWith('ARG ') && out.isNotEmpty) {
        out.last.add(line.substring(4));
      }
    }
    return out;
  }

  List<List<String>> callsTo(String name) =>
      calls().where((c) => c.first == name).map((c) => c.sublist(1)).toList();

  Future<ProcessResult> script(List<String> args, {Map<String, String>? extraEnv}) {
    return Process.run(
      '/bin/bash',
      [scriptPath, ...args],
      environment: {...env, ...?extraEnv},
      includeParentEnvironment: false,
    );
  }
}

final String scriptPath = File('assets/linux/phone-screen.sh').absolute.path;

String kscreenBefore() => kscreen([('DP-1', 1, '0,0', '5120x1440')]);

String kscreenAfter(String size, {String primary = 'DP-1'}) => kscreen([
  ('Virtual-tsumige', 1, '5120,0', size),
  (primary, 2, '0,0', '5120x1440'),
]);

String kscreenRestored({String primary = 'DP-1'}) => kscreen([
  (primary, 1, '0,0', '5120x1440'),
  ('Virtual-tsumige', 2, '5120,0', '1920x1080'),
]);

String hookOf(List<String> args) =>
    args.firstWhere((a) => a.startsWith('ExecStopPost=')).substring('ExecStopPost='.length);

Future<Phone> _upWithSunshine() async {
  final f = Phone();
  f.put('kscreen.txt', kscreenBefore());
  f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
  f.put('kscreen-restored.txt', kscreenRestored());
  final r = await f.script(['up', '1920', '1080'], extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'});
  expect(r.exitCode, 0, reason: '${r.stderr}');
  return f;
}

Future<Process> _phoneGame(Phone f) async {
  final dir = Directory(p.join(f.root.path, 'gs-hook'))..createSync();
  Link(p.join(dir.path, 'gamescope')).createSync(_findReal('sleep')!);
  final game = await Process.start(p.join(dir.path, 'gamescope'), ['300']);
  addTearDown(() => game.kill(ProcessSignal.sigkill));
  f.addProcess('4001', environ: ['TSUMIGE_RUN=phone'], comm: 'gamescopereaper', ppid: game.pid);
  return game;
}

void _stubSystemctlReportingGame(Phone f) {
  File(p.join(f.bin.path, 'systemctl')).writeAsStringSync(r'''#!/bin/bash
{ printf 'CALL %s\n' "${0##*/}"; for a in "$@"; do printf 'ARG %s\n' "$a"; done; } >> "$TSUMIGE_TEST_LOG"
case " $* " in
  *" --no-block "*) kill -0 "$GAME_PID" 2>/dev/null && printf 'GAME_ALIVE\n' >> "$TSUMIGE_TEST_LOG" ;;
esac
exit 0
''');
  Process.runSync('chmod', ['755', p.join(f.bin.path, 'systemctl')]);
}

Future<ProcessResult> _runHook(Phone f, Process game) async {
  final command = hookOf(f.callsTo('systemd-run').single);
  f.log.writeAsStringSync('');
  return Process.run(
    '/bin/sh',
    ['-c', command],
    environment: {...f.env, 'GAME_PID': '${game.pid}'},
    includeParentEnvironment: false,
  );
}

void main() {
  final linux = Platform.isLinux;

  group('phone-screen.sh', skip: linux ? false : 'needs Linux and /bin/bash', () {
    test('rejects bad sizes and unknown commands with exit 2', () async {
      final f = Phone();
      for (final args in [
        ['up', '319', '1080'],
        ['up', '1920', '7681'],
        ['up', '0800', '1080'],
        ['up', 'wide', '1080'],
        ['up', '1920'],
        ['place', 'a b'],
        ['place', ''],
        ['close', 'x' * 65],
        ['finish'],
        ['finish', 'a b'],
        ['finish', 'x' * 65],
        ['bogus'],
        <String>[],
      ]) {
        final r = await f.script(args);
        expect(r.exitCode, 2, reason: 'args $args');
      }
      expect(f.callsTo('systemd-run'), isEmpty);
    });

    test('check passes when every tool and KWin are present', () async {
      final f = Phone();
      final r = await f.script(['check']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    });

    test('check names the first missing tool', () async {
      final f = Phone(omit: {'gamescope'});
      final r = await f.script(['check']);
      expect(r.exitCode, isNot(0));
      expect(r.stderr, contains('gamescope'));
    });

    test('check fails when KWin is not on the session bus', () async {
      final f = Phone();
      f.busctlList('org.freedesktop.systemd1');
      final r = await f.script(['check']);
      expect(r.exitCode, isNot(0));
      expect(r.stderr, contains('KWin'));
    });

    test('up starts the unit with no network and a hidden password', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');

      final run = f.callsTo('systemd-run').single;
      expect(run, containsAllInOrder(['--unit=tsumige-screen']));
      expect(run, contains('--unshare-net'));
      expect(run, containsAllInOrder(['--resolution', '1920x1080']));
      expect(run, containsAllInOrder(['--port', '5999']));
      expect(run, contains('WAYLAND_DISPLAY=wayland-1'));
      expect(run, contains('QT_QPA_PLATFORM=wayland'));
      expect(run.contains('BindsTo=sunshine.service'), isFalse);
      expect(run, contains('TimeoutStopSec=30'));
      expect(hookOf(run), contains('close phone'));

      final password = run[run.indexOf('--password') + 1];
      expect(password.length, greaterThanOrEqualTo(20));
      expect(r.stdout, isNot(contains(password)));
      expect(r.stderr, isNot(contains(password)));
    });

    test('up restores a primary that is not DP-1 and only when it changed', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreen([('HDMI-A-2', 1, '0,0', '2560x1440')]));
      f.put(
        'kscreen-after.txt',
        kscreen([
          ('Virtual-tsumige', 1, '2560,0', '1920x1080'),
          ('HDMI-A-2', 2, '0,0', '2560x1440'),
        ]),
      );
      f.put('kscreen-restored.txt', kscreen([('HDMI-A-2', 1, '0,0', '2560x1440')]));
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final restore = f.callsTo('kscreen-doctor').where((a) => a.any((x) => x.contains('priority.1')));
      expect(restore.single, ['output.HDMI-A-2.priority.1', 'output.Virtual-tsumige.priority.2']);
    });

    test('up does not touch priorities when the real primary kept priority 1', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put(
        'kscreen-after.txt',
        kscreen([
          ('DP-1', 1, '0,0', '5120x1440'),
          ('Virtual-tsumige', 2, '5120,0', '1920x1080'),
        ]),
      );
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(f.callsTo('kscreen-doctor').where((a) => a.any((x) => x.contains('priority.1'))), isEmpty);
    });

    test('up with the wrong size fails and stops the unit', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1280x720'));
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 1);
      expect(f.callsTo('systemctl').any((a) => a.contains('stop') && a.contains('tsumige-screen.service')), isTrue);
    });

    test('up when the screen never appears fails and stops the unit', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 1);
      expect(f.callsTo('systemctl').any((a) => a.contains('stop') && a.contains('tsumige-screen.service')), isTrue);
    });

    test('up cancels a pending delayed removal before starting', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final calls = f.calls();
      final cancel = calls.indexWhere((c) => c.first == 'systemctl' && c.contains('tsumige-screen-stop.timer'));
      final start = calls.indexWhere((c) => c.first == 'systemd-run');
      expect(cancel, isNonNegative);
      expect(cancel, lessThan(start));
    });

    test('BindsTo is only added with TSUMIGE_SUNSHINE_UNIT and the hook is always present', () async {
      final f = await _upWithSunshine();
      final withSunshine = f.callsTo('systemd-run').single;
      expect(withSunshine, contains('BindsTo=sunshine.service'));
      expect(withSunshine, contains('After=sunshine.service'));
      expect(hookOf(withSunshine), contains('sunshine.service'));

      final without = Phone();
      without.put('kscreen.txt', kscreenBefore());
      without.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      without.put('kscreen-restored.txt', kscreenRestored());
      await without.script(['up', '1920', '1080']);
      final run = without.callsTo('systemd-run').single;
      expect(run.any((a) => a.startsWith('BindsTo=')), isFalse);
      expect(run.any((a) => a.startsWith('After=')), isFalse);
      expect(hookOf(run), contains('close phone'));
    });

    test('the recorded hook stops Sunshine first and then closes the phone game', () async {
      final f = await _upWithSunshine();
      final game = await _phoneGame(f);
      File(p.join(f.stateDir, 'stopping')).writeAsStringSync('no\n');
      _stubSystemctlReportingGame(f);

      final r = await _runHook(f, game);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(f.callsTo('systemctl').single, containsAllInOrder(['--user', 'stop', '--no-block', 'sunshine.service']));
      expect(f.log.readAsStringSync(), contains('GAME_ALIVE\n'));
      await game.exitCode.timeout(const Duration(seconds: 5));
    });

    test('the recorded hook without a Sunshine unit only closes the phone game', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      await f.script(['up', '1920', '1080']);
      final game = await _phoneGame(f);
      File(p.join(f.stateDir, 'stopping')).writeAsStringSync('no\n');
      _stubSystemctlReportingGame(f);

      final r = await _runHook(f, game);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(f.callsTo('systemctl'), isEmpty);
      await game.exitCode.timeout(const Duration(seconds: 5));
    });

    test('the recorded hook does nothing on a deliberate stop', () async {
      final f = await _upWithSunshine();
      final game = await _phoneGame(f);
      File(p.join(f.stateDir, 'stopping')).writeAsStringSync('yes\n');
      _stubSystemctlReportingGame(f);

      final r = await _runHook(f, game);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(f.callsTo('systemctl'), isEmpty);
      var gone = false;
      game.exitCode.then((_) => gone = true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(gone, isFalse);
    });

    test('up refuses a script path with a space before stopping anything', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      final dir = Directory(p.join(f.root.path, 'my dir'))..createSync();
      final copy = File(p.join(dir.path, 'phone-screen.sh'))
        ..writeAsStringSync(File(scriptPath).readAsStringSync());
      final r = await Process.run(
        '/bin/bash',
        [copy.path, 'up', '1920', '1080'],
        environment: f.env,
        includeParentEnvironment: false,
      );
      expect(r.exitCode, isNot(0));
      expect(r.stderr, contains('script path'));
      expect(f.callsTo('systemd-run'), isEmpty);
      expect(f.callsTo('systemctl').any((a) => a.contains('stop')), isFalse);
    });

    test('down writes yes and schedules the removal 3 seconds later', () async {
      final f = Phone();
      final r = await f.script(['down']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(File(p.join(f.stateDir, 'stopping')).readAsStringSync().trim(), 'yes');
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
      expect(sched, contains('--unit=tsumige-screen-stop'));
      expect(sched, containsAllInOrder(['systemctl', '--user', 'stop', 'tsumige-screen.service']));
    });

    test('down --now stops the unit at once with no delayed removal', () async {
      final f = Phone();
      final r = await f.script(['down', '--now']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(File(p.join(f.stateDir, 'stopping')).readAsStringSync().trim(), 'yes');
      expect(f.callsTo('systemd-run'), isEmpty);
      expect(f.callsTo('systemctl').any((a) => a.contains('tsumige-screen.service')), isTrue);
    });

    test('state folder is created with mode 700', () async {
      final f = Phone();
      await f.script(['down']);
      final mode = FileStat.statSync(f.stateDir).mode & 0x1FF;
      expect(mode, 0x1C0);
    });

    test('place moves only the window of the matching tag and confirms it', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      f.addProcess('4001', environ: ['TSUMIGE_RUN=t2'], comm: 'gamescopereaper', ppid: 4242);
      f.addProcess('4002', environ: ['TSUMIGE_RUN=t22'], comm: 'gamescopereaper', ppid: 5555);
      f.addProcess('4003', environ: ['TSUMIGE_RUN=t2'], comm: 'bash', ppid: 6666);
      f.put('match.txt', 'a(sssida{sv}) 2 "0_{aaaa-1111}" "Game" "" 0 1.0 0 "1_{bbbb-2222}" "Other" "" 0 1.0 0\n');
      f.put('info-aaaa-1111.txt', 'a{sv} 5 "pid" i 4242 "fullscreen" b true "x" i 5120 "y" i 0 "width" i 1280 "height" i 720\n');
      f.put('info-bbbb-2222.txt', 'a{sv} 5 "pid" i 5555 "fullscreen" b true "x" i 5120 "y" i 0 "width" i 1280 "height" i 720\n');
      final r = await f.script(['place', 't2']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final js = File(p.join(f.stateDir, 'place.js')).readAsStringSync();
      expect(js, contains('var pids = [4242];'));
      expect(js, contains('"Virtual-tsumige"'));
      expect(js, isNot(contains('5555')));
    });

    test('place fails when the window is not on the virtual screen', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      f.addProcess('4001', environ: ['TSUMIGE_RUN=t2'], comm: 'gamescopereaper', ppid: 4242);
      f.put('match.txt', 'a(sssida{sv}) 1 "0_{aaaa-1111}" "Game" "" 0 1.0 0\n');
      f.put('info-aaaa-1111.txt', 'a{sv} 5 "pid" i 4242 "fullscreen" b true "x" i 0 "y" i 0 "width" i 1280 "height" i 720\n');
      final r = await f.script(['place', 't2']);
      expect(r.exitCode, 1);
    });

    test('place fails when the virtual screen is not present', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      final r = await f.script(['place', 't2']);
      expect(r.exitCode, 1);
    });

    test('close signals only the gamescope of the matching tag', () async {
      final f = Phone();
      final dirA = Directory(p.join(f.root.path, 'gs-a'))..createSync();
      final dirB = Directory(p.join(f.root.path, 'gs-b'))..createSync();
      final sleep = _findReal('sleep')!;
      Link(p.join(dirA.path, 'gamescope')).createSync(sleep);
      Link(p.join(dirB.path, 'gamescope')).createSync(sleep);
      final a = await Process.start(p.join(dirA.path, 'gamescope'), ['300']);
      final b = await Process.start(p.join(dirB.path, 'gamescope'), ['300']);
      addTearDown(() {
        a.kill();
        b.kill();
      });
      f.addProcess('4001', environ: ['TSUMIGE_RUN=t2'], comm: 'gamescopereaper', ppid: a.pid);
      f.addProcess('4002', environ: ['TSUMIGE_RUN=t22'], comm: 'gamescopereaper', ppid: b.pid);

      var bGone = false;
      b.exitCode.then((_) => bGone = true);
      final r = await f.script(['close', 't2']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      await a.exitCode.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(bGone, isFalse);
    });

    test('close exits 0 when nothing matches', () async {
      final f = Phone();
      final r = await f.script(['close', 't9']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    });

    test('up leaves no in the stopping file on success and yes on failure',
        () async {
      final ok = Phone();
      ok.put('kscreen.txt', kscreenBefore());
      ok.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      ok.put('kscreen-restored.txt', kscreenRestored());
      expect((await ok.script(['up', '1920', '1080'])).exitCode, 0);
      expect(
        File(p.join(ok.stateDir, 'stopping')).readAsStringSync().trim(),
        'no',
      );

      final failed = Phone();
      failed.put('kscreen.txt', kscreenBefore());
      final r = await failed.script(['up', '1920', '1080']);
      expect(r.exitCode, 1);
      expect(
        File(p.join(failed.stateDir, 'stopping')).readAsStringSync().trim(),
        'yes',
      );
    });

    test('up marks the old screen as stopping before it stops', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      File(p.join(f.bin.path, 'systemctl')).writeAsStringSync(
        '''#!/bin/bash
{ printf 'CALL %s\\n' "\${0##*/}"; for a in "\$@"; do printf 'ARG %s\\n' "\$a"; done; } >> "\$TSUMIGE_TEST_LOG"
case " \$* " in
  *" show-environment "*) echo WAYLAND_DISPLAY=wayland-1 ;;
  *" tsumige-screen.service"*)
    if [ -f "\$XDG_RUNTIME_DIR/tsumige-phone/stopping" ]; then
      cat "\$XDG_RUNTIME_DIR/tsumige-phone/stopping" >> "\$TSUMIGE_STUB_DIR/stopping-seen.txt"
    else
      printf 'missing\\n' >> "\$TSUMIGE_STUB_DIR/stopping-seen.txt"
    fi
    ;;
esac
exit 0
''',
      );
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(
        File(p.join(f.stub.path, 'stopping-seen.txt')).readAsStringSync(),
        'yes\n',
      );
    });

    test('finish closes the game and schedules the removal', () async {
      final f = Phone();
      final dir = Directory(p.join(f.root.path, 'gs-finish'))..createSync();
      final sleep = _findReal('sleep')!;
      Link(p.join(dir.path, 'gamescope')).createSync(sleep);
      final proc = await Process.start(p.join(dir.path, 'gamescope'), ['300']);
      addTearDown(() => proc.kill());
      f.addProcess('4001', environ: ['TSUMIGE_RUN=t2'], comm: 'gamescopereaper', ppid: proc.pid);

      final r = await f.script(['finish', 't2']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      await proc.exitCode.timeout(const Duration(seconds: 5));
      expect(
        File(p.join(f.stateDir, 'stopping')).readAsStringSync().trim(),
        'yes',
      );
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
      expect(sched, contains('--unit=tsumige-screen-stop'));
    });

    test('finish still removes the screen when close fails', () async {
      final f = Phone();
      final dir = Directory(p.join(f.root.path, 'gs-stubborn-finish'))
        ..createSync();
      final file = File(p.join(dir.path, 'gamescope'))
        ..writeAsStringSync("#!/bin/bash\ntrap '' TERM\nwhile true; do sleep 1; done\n");
      Process.runSync('chmod', ['755', file.path]);
      final proc = await Process.start(file.path, const []);
      addTearDown(() => proc.kill(ProcessSignal.sigkill));
      f.addProcess('4001', environ: ['TSUMIGE_RUN=t2'], comm: 'gamescopereaper', ppid: proc.pid);

      var gone = false;
      proc.exitCode.then((_) => gone = true);
      final r = await f.script(['finish', 't2']);
      expect(r.exitCode, 1);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(gone, isFalse);
      expect(
        File(p.join(f.stateDir, 'stopping')).readAsStringSync().trim(),
        'yes',
      );
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
    });

    test('close exits 1 and never kills with SIGKILL when gamescope ignores SIGTERM', () async {
      final f = Phone();
      final dir = Directory(p.join(f.root.path, 'gs-stubborn'))..createSync();
      final file = File(p.join(dir.path, 'gamescope'))
        ..writeAsStringSync("#!/bin/bash\ntrap '' TERM\nwhile true; do sleep 1; done\n");
      Process.runSync('chmod', ['755', file.path]);
      final proc = await Process.start(file.path, const []);
      addTearDown(() => proc.kill(ProcessSignal.sigkill));
      f.addProcess('4001', environ: ['TSUMIGE_RUN=t2'], comm: 'gamescopereaper', ppid: proc.pid);

      var gone = false;
      proc.exitCode.then((_) => gone = true);
      final r = await f.script(['close', 't2']);
      expect(r.exitCode, 1);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(gone, isFalse);
    });
  });
}
