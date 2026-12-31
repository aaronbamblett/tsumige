// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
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
  'flock',
  'mv',
  'rm',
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
  *" --user list"*) cat "$D/busctl-list.txt" ;;
  *" org.kde.KWin /KWin org.kde.KWin getWindowInfo "*)
    u=${!#}
    f=$D/info-${u//[\{\}]/}.txt
    if [ -f "$f" ]; then cat "$f"; else exit 1; fi
    ;;
  *" org.kde.KWin /WindowsRunner org.kde.krunner1 Match "*) cat "$D/match.txt" 2>/dev/null ;;
  *" org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript "*) echo "i 7" ;;
  *" org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript "*) ;;
  *" org.kde.KWin /Scripting/Script"*" org.kde.kwin.Script run"*) ;;
  *) printf 'No such interface\n' >&2; exit 1 ;;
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
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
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
  expect(_readLive(f), isNotNull);
  return f;
}

String? _readLive(Phone f) {
  final file = File(p.join(f.stateDir, 'live'));
  return file.existsSync() ? file.readAsStringSync().trim() : null;
}

void _writeLive(Phone f, String value) {
  Directory(f.stateDir).createSync(recursive: true);
  File(p.join(f.stateDir, 'live')).writeAsStringSync('$value\n');
}

void _placeWindow(
  Phone f,
  int pid,
  String uuid, {
  String position = '"x" i 5120 "y" i 0',
}) {
  f.put('match.txt', 's "42_{$uuid}"\n');
  final pos = position.isEmpty ? '' : ' $position';
  f.put('info-$uuid.txt', '"pid" u $pid$pos "fullscreen" b true\n');
}

int _windowInfoCalls(Phone f) =>
    f.callsTo('busctl').where((a) => a.contains('getWindowInfo')).length;

Future<void> _waitForPlaced(Phone f) async {
  for (var i = 0; i < 300; i++) {
    if (_windowInfoCalls(f) > 0) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  throw StateError('no getWindowInfo call was made');
}

Future<void> _waitForQuiescent(Phone f) async {
  await _waitForPlaced(f);
  for (var i = 0; i < 15; i++) {
    final before = _windowInfoCalls(f);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (_windowInfoCalls(f) == before) return;
  }
  throw StateError('window checks never stopped, so placed never held');
}

void _useExecGamescope(Phone f) {
  final file = File(p.join(f.bin.path, 'gamescope'));
  file.writeAsStringSync(
    '$_stubHeader'
    r'echo "$$" > "$TSUMIGE_STUB_DIR/gamescope.pid"' '\n'
    r'while [ $# -gt 0 ]; do [ "$1" = "--" ] && { shift; break; }; shift; done' '\n'
    r'exec "$@"' '\n',
  );
  Process.runSync('chmod', ['755', file.path]);
}

Future<Process> _startRun(Phone f, List<String> args) {
  return Process.start(
    '/bin/bash',
    [scriptPath, ...args],
    environment: f.env,
    includeParentEnvironment: false,
  );
}

Future<void> _waitForLog(Phone f, String pattern) async {
  for (var i = 0; i < 250; i++) {
    if (f.log.existsSync() &&
        f.log.readAsStringSync().contains(pattern)) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  throw StateError('log never contained $pattern');
}

int _gamescopePid(Phone f) => int.parse(
  File(p.join(f.stub.path, 'gamescope.pid')).readAsStringSync().trim(),
);

bool _pidAlive(int pid) => Directory('/proc/$pid').existsSync();

Future<void> _waitPidGone(int pid) async {
  for (var i = 0; i < 250; i++) {
    if (!_pidAlive(pid)) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  throw StateError('pid $pid still alive');
}

Future<Process> _startedSleep(Phone f) async {
  final proc = await Process.start(
    'sleep',
    ['30'],
    environment: f.env,
    includeParentEnvironment: false,
  );
  addTearDown(() {
    try {
      proc.kill(ProcessSignal.sigkill);
    } catch (_) {}
  });
  return proc;
}

Future<bool> _isAlive(Process proc) async {
  var gone = false;
  unawaited(proc.exitCode.then((_) => gone = true));
  await Future<void>.delayed(const Duration(milliseconds: 200));
  return !gone;
}

Future<ProcessResult> _runHook(Phone f) {
  final command = hookOf(f.callsTo('systemd-run').single);
  f.log.writeAsStringSync('');
  return Process.run(
    '/bin/sh',
    ['-c', command],
    environment: f.env,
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
        ['run', '319', '1080', '--', 'sleep', '1'],
        ['run', '1920', '7681', '--', 'sleep', '1'],
        ['run', '1920'],
        ['run', '1920', '1080'],
        ['run', '1920', '1080', 'sleep', '1'],
        ['run', '1920', '1080', '--'],
        ['finish', 'x'],
        ['down'],
        ['down', '--now'],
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
      expect(hookOf(run), contains('live'));
      expect(hookOf(run), isNot(contains('close phone')));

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
      expect(_readLive(f), isNull);
      expect(f.callsTo('systemctl').any((a) => a.contains('stop') && a.contains('tsumige-screen.service')), isTrue);
    });

    test('up when the screen never appears fails and stops the unit', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 1);
      expect(_readLive(f), isNull);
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
      expect(hookOf(run), contains('live'));
      expect(hookOf(run), isNot(contains('close phone')));
    });

    test('the recorded hook stops Sunshine when the end was unexpected', () async {
      final f = await _upWithSunshine();
      _writeLive(f, 'token-1');
      final game = await _startedSleep(f);

      final r = await _runHook(f);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(
        f.callsTo('systemctl').single,
        containsAllInOrder(['--user', 'stop', '--no-block', 'sunshine.service']),
      );
      expect(await _isAlive(game), isTrue);
    });

    test('the recorded hook without a Sunshine unit only clears live', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      await f.script(['up', '1920', '1080']);
      _writeLive(f, 'token-1');
      final game = await _startedSleep(f);

      final r = await _runHook(f);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(f.callsTo('systemctl'), isEmpty);
      expect(await _isAlive(game), isTrue);
    });

    test('the recorded hook does nothing on a deliberate stop', () async {
      final f = await _upWithSunshine();
      final game = await _startedSleep(f);
      File(p.join(f.stateDir, 'live')).deleteSync();

      final r = await _runHook(f);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(f.callsTo('systemctl'), isEmpty);
      expect(await _isAlive(game), isTrue);
    });

    test('finish removes live and schedules the screen stop', () async {
      final f = Phone();
      _writeLive(f, 'token-1');
      final r = await f.script(['finish']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
      expect(sched, contains('--unit=tsumige-screen-stop'));
      expect(sched, containsAllInOrder(['systemctl', '--user', 'stop', 'tsumige-screen.service']));
    });

    test('state folder is created with mode 700', () async {
      final f = Phone();
      await f.script(['finish']);
      final mode = FileStat.statSync(f.stateDir).mode & 0x1FF;
      expect(mode, 0x1C0);
    });

    test('up removes live before stopping the old unit and writes a new value', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      _writeLive(f, 'old-token');
      File(p.join(f.bin.path, 'systemctl')).writeAsStringSync(
        '$_stubHeader'
        r'case " $* " in'
        '\n'
        r'  *" show-environment "*) echo WAYLAND_DISPLAY=wayland-1 ;;'
        '\n'
        r'  *" tsumige-screen.service"*)'
        '\n'
        r'    if [ -f "$XDG_RUNTIME_DIR/tsumige-phone/live" ]; then'
        '\n'
        r'      cat "$XDG_RUNTIME_DIR/tsumige-phone/live" >> "$TSUMIGE_STUB_DIR/seen.txt"'
        '\n'
        r'    else'
        '\n'
        r"      printf 'missing\n' >> "
        r'"$TSUMIGE_STUB_DIR/seen.txt"'
        '\n'
        r'    fi'
        '\n'
        r'    ;;'
        '\n'
        r'esac'
        '\n'
        r'exit 0'
        '\n',
      );
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(
        File(p.join(f.stub.path, 'seen.txt')).readAsStringSync(),
        'missing\n',
      );
      final live = _readLive(f);
      expect(live, isNotNull);
      expect(live, isNot('old-token'));
    });

    test('run refuses and starts nothing when live is missing', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _useExecGamescope(f);
      final r = await f.script(['run', '1280', '720', '--', 'sleep', '30']);
      expect(r.exitCode, 125);
      expect(r.stderr, contains('live'));
      expect(f.callsTo('gamescope'), isEmpty);
    });

    test('run refuses when the virtual screen is absent', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final r = await f.script(['run', '1280', '720', '--', 'sleep', '30']);
      expect(r.exitCode, 125);
      expect(r.stderr, contains('not present'));
      expect(f.callsTo('gamescope'), isEmpty);
    });

    test('run passes through the child exit code and output', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'game.sh'))
        ..writeAsStringSync('#!/bin/bash\necho hello-game\nsleep 0.1\nexit 42\n');
      Process.runSync('chmod', ['755', prog.path]);
      final r = await f.script(['run', '1280', '720', '--', prog.path]);
      expect(r.exitCode, 42);
      expect(r.stdout, contains('hello-game'));
    });

    test('live removed mid-run ends the child within 1 s', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      expect(_pidAlive(pid), isTrue);
      File(p.join(f.stateDir, 'live')).deleteSync();
      final watch = Stopwatch()..start();
      final code = await run.exitCode.timeout(const Duration(seconds: 5));
      watch.stop();
      expect(code, 143);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      await _waitPidGone(pid);
    });

    test('a placement failure closes the child and exits 125', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final watch = Stopwatch()..start();
      final r = await f.script(['run', '1280', '720', '--', 'sleep', '30']);
      watch.stop();
      expect(r.exitCode, 125);
      expect(r.stderr, contains('not confirmed'));
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      await _waitPidGone(_gamescopePid(f));
    });

    test('the fake busctl only answers the exact KWin calls', () async {
      final f = Phone();
      final bin = p.join(f.bin.path, 'busctl');
      Future<ProcessResult> call(List<String> args) => Process.run(
        bin,
        args,
        environment: f.env,
        includeParentEnvironment: false,
      );
      final ok = await call([
        '--user',
        'call',
        'org.kde.KWin',
        '/KWin',
        'org.kde.KWin',
        'getWindowInfo',
        's',
        'missing',
      ]);
      expect(ok.exitCode, 1);
      final bad = await call([
        '--user',
        'call',
        'org.kde.KWin',
        '/KWin',
        'org.kde.kwin',
        'getWindowInfo',
        's',
        'missing',
      ]);
      expect(bad.exitCode, 1);
      expect(bad.stderr, contains('No such interface'));
      final badList = await call(['--user', 'call', 'org.kde.KWin', 'list']);
      expect(badList.exitCode, 1);
    });

    test('a window at the virtual origin counts as placed', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(await _isAlive(run), isTrue);
      File(p.join(f.stateDir, 'live')).deleteSync();
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 143);
      await _waitPidGone(_gamescopePid(f));
    });

    test('a window with no position is not placed when the origin is 0,0',
        () async {
      final f = Phone();
      f.put(
        'kscreen.txt',
        kscreen([
          ('Virtual-tsumige', 2, '0,0', '1280x720'),
          ('DP-1', 1, '0,0', '5120x1440'),
        ]),
      );
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid, position: '');
      final watch = Stopwatch()..start();
      expect(await run.exitCode.timeout(const Duration(seconds: 20)), 125);
      watch.stop();
      expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 1)));
      await _waitPidGone(_gamescopePid(f));
    });

    test('SIGTERM to run closes the child', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      run.kill();
      final code = await run.exitCode.timeout(const Duration(seconds: 5));
      expect(code, 143);
      await _waitPidGone(pid);
    });

    test('a child ignoring SIGTERM is killed, and the screen waits for it',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'stubborn.sh'))
        ..writeAsStringSync(
          "#!/bin/bash\ntrap '' TERM\nwhile true; do sleep 0.05; done\n",
        );
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(f, ['run', '1280', '720', '--', prog.path]);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      final finish = await _startRun(f, ['finish']);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(_pidAlive(pid), isTrue);
      expect(f.callsTo('systemd-run'), isEmpty);
      expect(
        await finish.exitCode.timeout(const Duration(seconds: 15)),
        0,
      );
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 137);
      await _waitPidGone(pid);
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
    });

    test('finish during startup ends the child and removes the screen after',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'slow-game.sh'))
        ..writeAsStringSync(
          '#!/bin/bash\n'
          r"trap 'sleep 0.3; kill $(jobs -p) 2>/dev/null; exit 0' TERM"
          '\n'
          'sleep 30 &\n'
          'wait\n',
        );
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(f, ['run', '1280', '720', '--', prog.path]);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      final finish = await _startRun(f, ['finish']);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(_pidAlive(pid), isTrue);
      expect(f.callsTo('systemd-run'), isEmpty);
      expect(await finish.exitCode.timeout(const Duration(seconds: 10)), 0);
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 0);
      await _waitPidGone(pid);
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
    });

    test('finish keeps the screen up when a run still holds the lock',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      Directory(f.stateDir).createSync(recursive: true);
      final holder = await Process.start(
        'flock',
        [p.join(f.stateDir, 'run.lock'), 'sleep', '30'],
        environment: f.env,
        includeParentEnvironment: false,
      );
      addTearDown(() {
        try {
          holder.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final r = await f.script(['finish']);
      expect(r.exitCode, 125);
      expect(r.stderr, contains('still running'));
      expect(f.callsTo('systemd-run'), isEmpty);
      expect(_readLive(f), isNull);
      holder.kill(ProcessSignal.sigkill);
    });

    test('up over an existing run ends the old child and keeps Sunshine',
        () async {
      final f = await _upWithSunshine();
      final live1 = _readLive(f);
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1920', '1080', '--', 'sleep', '30']);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      expect(_pidAlive(pid), isTrue);
      final r = await f.script(
        ['up', '1920', '1080'],
        extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'},
      );
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 143);
      await _waitPidGone(pid);
      final stops = f
          .callsTo('systemctl')
          .where((a) => a.contains('sunshine'));
      expect(stops, isEmpty);
      final live2 = _readLive(f);
      expect(live2, isNotNull);
      expect(live2, isNot(live1));
    });

    test('up waits for the old game before stopping the old screen', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      var r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'stubborn.sh'))
        ..writeAsStringSync(
          "#!/bin/bash\ntrap '' TERM\nwhile true; do sleep 0.05; done\n",
        );
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(f, ['run', '1920', '1080', '--', prog.path]);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      expect(_pidAlive(pid), isTrue);
      f.log.writeAsStringSync('');
      final up = await _startRun(f, ['up', '1920', '1080']);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(_pidAlive(pid), isTrue);
      expect(f.callsTo('systemctl'), isEmpty);
      expect(f.callsTo('systemd-run'), isEmpty);
      expect(await run.exitCode.timeout(const Duration(seconds: 15)), 137);
      await _waitPidGone(pid);
      final upCode = await up.exitCode.timeout(const Duration(seconds: 15));
      expect(upCode, 0);
      expect(
        f.callsTo('systemctl').any((a) => a.contains('tsumige-screen.service')),
        isTrue,
      );
      expect(_readLive(f), isNot('token-1'));
    });

  });
}
