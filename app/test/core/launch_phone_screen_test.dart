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
  'pactl',
];

const _realTools = [
  'awk',
  'bash',
  'sed',
  'grep',
  'head',
  'base64',
  'tr',
  'cat',
  'cp',
  'env',
  'sleep',
  'mkdir',
  'chmod',
  'flock',
  'mv',
  'rm',
  'timeout',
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
if [ -z "$WAYLAND_DISPLAY" ]; then exit 3; fi
case " $* " in
  *" -o "*) cat "$D/kscreen.txt" ;;
  *priority.1*) [ -f "$D/kscreen-restored.txt" ] && cp "$D/kscreen-restored.txt" "$D/kscreen.txt" ;;
esac
exit 0
''',
  'busctl': r'''
case " $* " in
  *" --user list"*) cat "$D/busctl-list.txt" ;;
  *" NameHasOwner s app.tsumige.Tsumige "*) cat "$D/app.txt" ;;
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
  'pactl': r'''
M=$D/modules.txt
case "$1" in
  list) cat "$M" 2>/dev/null ;;
  load-module) printf '77\t%s\t%s\t\n' "$2" "$3" >> "$M"; echo 77 ;;
  unload-module) sed -i "/^$2\t/d" "$M" ;;
esac
exit 0
''',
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
  Phone({Set<String> omit = const {}, String? prefix}) {
    root = Directory.systemTemp.createTempSync(prefix ?? 'tsumige_phone_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    bin = Directory(p.join(root.path, 'bin'))..createSync();
    stub = Directory(p.join(root.path, 'stub'))..createSync();
    xdg = Directory(p.join(root.path, 'xdg'))..createSync();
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
  late final File log;

  Map<String, String> get env => {
    'PATH': bin.path,
    'XDG_RUNTIME_DIR': xdg.path,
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

  Future<ProcessResult> script(
    List<String> args, {
    Map<String, String>? extraEnv,
    bool stripWayland = false,
  }) {
    final base = {...env, ...?extraEnv};
    if (stripWayland) base.remove('WAYLAND_DISPLAY');
    return Process.run(
      '/bin/bash',
      [scriptPath, ...args],
      environment: base,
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

String hookOf(List<String> args, [String name = 'ExecStopPost']) =>
    args.firstWhere((a) => a.startsWith('$name=')).substring(name.length + 1);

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

const _otherSink = '5\tmodule-null-sink\tsink_name=other\t\n';

bool _hasPhoneSink(Phone f) {
  final modules = File(p.join(f.stub.path, 'modules.txt'));
  final text = modules.existsSync() ? modules.readAsStringSync() : '';
  return 'sink_name=tsumige-phone '.allMatches(text).length == 1;
}

String _readPhase(Phone f) {
  final file = File(p.join(f.stateDir, 'phase'));
  return file.existsSync() ? file.readAsStringSync().trim() : '';
}

Future<void> _waitForPhase(Phone f, String want) async {
  for (var i = 0; i < 250; i++) {
    if (_readPhase(f) == want) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  throw StateError('phase never became $want (is ${_readPhase(f)})');
}

int _unloadCalls(Phone f) => f
    .callsTo('busctl')
    .where((a) => a.contains('unloadScript'))
    .length;

Future<void> _killRunAndGame(Process run, Phone f) async {
  var child = -1;
  try {
    child = _gamescopePid(f);
  } catch (_) {}
  try {
    run.kill(ProcessSignal.sigkill);
  } catch (_) {}
  if (child != -1) Process.killPid(child);
  try {
    await run.exitCode.timeout(const Duration(seconds: 5));
  } catch (_) {}
  if (child != -1) await _waitPidGone(child);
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

Future<Process> _startRun(
  Phone f,
  List<String> args, {
  bool stripWayland = false,
  Map<String, String>? extraEnv,
}) {
  final env = {...f.env, ...?extraEnv};
  if (stripWayland) env.remove('WAYLAND_DISPLAY');
  return Process.start(
    '/bin/bash',
    [scriptPath, ...args],
    environment: env,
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

Future<Process> _holdRunLock(Phone f) async {
  Directory(f.stateDir).createSync(recursive: true);
  // -o keeps the lock out of sleep, so killing flock frees it.
  final holder = await Process.start(
    'flock',
    ['-o', p.join(f.stateDir, 'run.lock'), 'sleep', '30'],
    environment: f.env,
    includeParentEnvironment: false,
  );
  addTearDown(() => holder.kill(ProcessSignal.sigkill));
  await Future<void>.delayed(const Duration(milliseconds: 100));
  return holder;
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

Future<bool> _isAlive(Process proc) async {
  var gone = false;
  unawaited(proc.exitCode.then((_) => gone = true));
  await Future<void>.delayed(const Duration(milliseconds: 200));
  return !gone;
}

Future<ProcessResult> _runUnitCommand(
  Phone f,
  String command, {
  Map<String, String>? extraEnv,
}) {
  f.log.writeAsStringSync('');
  return Process.run(
    '/bin/sh',
    ['-c', command.replaceAll(r'$$', r'$')],
    environment: {
      ...f.env,
      // systemd hands the unit hooks the script path through -E.
      'TSUMIGE_PHONE_SCRIPT': scriptPath,
      ...?extraEnv,
    },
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
        ['attach', 'x'],
        ['release', 'x'],
        ['close', 'x'],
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
      final f = Phone(omit: {'krfb-virtualmonitor'});
      f.busctlList('org.freedesktop.systemd1');
      final r = await f.script(['check']);
      expect(r.exitCode, isNot(0));
      expect(r.stderr, contains('Remote Play needs KDE Plasma.'));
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
      expect(run.any((a) => a.startsWith('ExecStop=')), isTrue);
      expect(run.any((a) => a.startsWith('ExecStopPost=')), isTrue);
      expect(hookOf(run), contains('TSUMIGE_PHONE_SCRIPT'));
      expect(hookOf(run, 'ExecStop'), contains('TSUMIGE_PHONE_SCRIPT'));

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

    test('up keeps every monitor number and parks the hidden screen last', () async {
      final f = Phone();
      f.put(
        'kscreen.txt',
        kscreen([
          ('DP-1', 1, '0,0', '5120x1440'),
          ('HDMI-A-1', 2, '5120,0', '2560x1440'),
          ('DP-2', 0, '0,0', '1920x1080'),
        ]),
      );
      f.put(
        'kscreen-after.txt',
        kscreen([
          ('Virtual-tsumige', 1, '7680,0', '1920x1080'),
          ('DP-1', 2, '0,0', '5120x1440'),
          ('HDMI-A-1', 3, '5120,0', '2560x1440'),
        ]),
      );
      f.put(
        'kscreen-restored.txt',
        kscreen([
          ('DP-1', 1, '0,0', '5120x1440'),
          ('HDMI-A-1', 2, '5120,0', '2560x1440'),
          ('Virtual-tsumige', 3, '7680,0', '1920x1080'),
        ]),
      );
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final restore = f.callsTo('kscreen-doctor').where((a) => a.any((x) => x.contains('priority.')));
      expect(restore.single, [
        'output.DP-1.priority.1',
        'output.HDMI-A-1.priority.2',
        'output.Virtual-tsumige.priority.3',
      ]);
    });

    test('up finds WAYLAND_DISPLAY through systemd for its own screen tools', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      final r = await f.script(['up', '1920', '1080'], stripWayland: true);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNotNull);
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

    test('up cancels a pending delayed stop before starting', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      final r = await f.script(['up', '1920', '1080']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final calls = f.calls();
      final cancelTimer = calls.indexWhere((c) => c.first == 'systemctl' && c.contains('tsumige-screen-stop.timer'));
      final cancelService = calls.indexWhere((c) => c.first == 'systemctl' && c.contains('tsumige-screen-stop.service'));
      final start = calls.indexWhere((c) => c.first == 'systemd-run');
      expect(cancelTimer, isNonNegative);
      expect(cancelService, isNonNegative);
      expect(cancelTimer, lessThan(start));
      expect(cancelService, lessThan(start));
    });

    test('finish during up leaves no live and does schedule the stop', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      File(p.join(f.bin.path, 'systemd-run')).writeAsStringSync(
        '$_stubHeader'
        'sleep 1\n'
        '${_stubBodies['systemd-run']}',
      );
      final up = await _startRun(f, ['up', '1920', '1080']);
      addTearDown(() {
        try {
          up.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL systemd-run');
      final finish = await f.script(['finish']);
      expect(finish.exitCode, 0, reason: '${finish.stderr}');
      expect(await up.exitCode.timeout(const Duration(seconds: 15)), 0);
      expect(_readLive(f), isNull);
      final sched = f.callsTo('systemd-run').where((a) => a.contains('--on-active=3'));
      expect(sched.length, 1);
      expect(sched.single, containsAllInOrder(['systemctl', '--user', 'stop', 'tsumige-screen.service']));
    });

    test('BindsTo is only added with TSUMIGE_SUNSHINE_UNIT and the hook is always present', () async {
      final f = await _upWithSunshine();
      final withSunshine = f.callsTo('systemd-run').single;
      expect(withSunshine, contains('BindsTo=sunshine.service'));
      expect(withSunshine, contains('After=sunshine.service'));
      expect(withSunshine.any((a) => a.startsWith('ExecStop=')), isTrue);
      expect(hookOf(withSunshine), contains('sunshine.service'));

      final without = Phone();
      without.put('kscreen.txt', kscreenBefore());
      without.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      without.put('kscreen-restored.txt', kscreenRestored());
      await without.script(['up', '1920', '1080']);
      final run = without.callsTo('systemd-run').single;
      expect(run.any((a) => a.startsWith('BindsTo=')), isFalse);
      expect(run.any((a) => a.startsWith('After=')), isFalse);
      expect(hookOf(run), contains('TSUMIGE_PHONE_SCRIPT'));
      expect(hookOf(run, 'ExecStop'), contains('TSUMIGE_PHONE_SCRIPT'));
    });

    test('the recorded ExecStopPost stops Sunshine when the end was unexpected', () async {
      final f = await _upWithSunshine();
      _writeLive(f, 'token-1');
      final command = hookOf(f.callsTo('systemd-run').single);

      final r = await _runUnitCommand(f, command, extraEnv: {'MAINPID': '4242'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(
        f.callsTo('systemctl').single,
        containsAllInOrder(['--user', 'stop', '--no-block', 'sunshine.service']),
      );
    });

    test('the recorded ExecStopPost without a Sunshine unit only clears live', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      await f.script(['up', '1920', '1080']);
      _writeLive(f, 'token-1');
      final command = hookOf(f.callsTo('systemd-run').single);

      final r = await _runUnitCommand(f, command, extraEnv: {'MAINPID': '4242'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(f.callsTo('systemctl'), isEmpty);
    });

    test('up needs its sink and the recorded ExecStopPost removes only that one', () async {
      final f = await _upWithSunshine();
      f.put(
        'modules.txt',
        '$_otherSink${File(p.join(f.stub.path, 'modules.txt')).readAsStringSync()}',
      );
      expect(_hasPhoneSink(f), isTrue);
      final command = hookOf(f.callsTo('systemd-run').single);
      File(p.join(f.stateDir, 'live')).deleteSync();

      final r = await _runUnitCommand(f, command, extraEnv: {'MAINPID': '4242'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(f.callsTo('systemctl'), isEmpty);
      expect(
        File(p.join(f.stub.path, 'modules.txt')).readAsStringSync(),
        _otherSink,
      );

      final pactl = File(p.join(f.bin.path, 'pactl'))
        ..writeAsStringSync('#!/bin/bash\nexit 1\n');
      f.log.writeAsStringSync('');
      final refused = await f.script(['up', '1920', '1080']);
      expect(refused.exitCode, 1);
      expect(
        refused.stderr,
        contains("The phone's sound output could not be created."),
      );
      expect(_readLive(f), isNull);
      expect(f.callsTo('systemctl').last, ['--user', 'stop', 'tsumige-screen.service']);

      pactl.deleteSync();
      final silent = await f.script(['up', '1920', '1080']);
      expect(silent.exitCode, 1);
      expect(
        silent.stderr,
        contains("The phone's sound output could not be created."),
      );
      expect(_readLive(f), isNull);
    });

    test('the recorded ExecStop removes live and stops Sunshine while krfb is alive', () async {
      final f = await _upWithSunshine();
      _writeLive(f, 'token-1');
      final command = hookOf(f.callsTo('systemd-run').single, 'ExecStop');

      final r = await _runUnitCommand(f, command, extraEnv: {'MAINPID': '4242'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), isNull);
      expect(
        f.callsTo('systemctl').single,
        containsAllInOrder(['--user', 'stop', '--no-block', 'sunshine.service']),
      );
    });

    test('the recorded ExecStop does nothing once krfb has crashed', () async {
      final f = await _upWithSunshine();
      _writeLive(f, 'token-1');
      final command = hookOf(f.callsTo('systemd-run').single, 'ExecStop');

      final r = await _runUnitCommand(f, command);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(_readLive(f), 'token-1');
      expect(f.callsTo('systemctl'), isEmpty);
    });

    test('the recorded ExecStop does nothing without live', () async {
      final f = await _upWithSunshine();
      final command = hookOf(f.callsTo('systemd-run').single, 'ExecStop');
      File(p.join(f.stateDir, 'live')).deleteSync();

      final r = await _runUnitCommand(f, command, extraEnv: {'MAINPID': '4242'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(f.callsTo('systemctl'), isEmpty);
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
      expect(r.stderr, contains('not valid'));
      expect(f.callsTo('gamescope'), isEmpty);
    });

    test('run refuses when the screen position is missing', () async {
      final f = Phone();
      f.put(
        'kscreen.txt',
        kscreen([
          ('Virtual-tsumige', 2, '-', '1280x720'),
          ('DP-1', 1, '0,0', '5120x1440'),
        ]),
      );
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final r = await f.script(['run', '1280', '720', '--', 'sleep', '30']);
      expect(r.exitCode, 125);
      expect(f.callsTo('gamescope'), isEmpty);
    });

    test('run reports 125 when the game ends before placement', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'game.sh'))
        ..writeAsStringSync('#!/bin/bash\necho hello-game\nsleep 0.1\nexit 42\n');
      Process.runSync('chmod', ['755', prog.path]);
      final r = await f.script(['run', '1280', '720', '--', prog.path]);
      expect(r.exitCode, 125);
    });

    test('run passes through the child exit code after placement', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'game.sh'))
        ..writeAsStringSync('#!/bin/bash\necho hello-game\nsleep 0.5\nexit 42\n');
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(
        f,
        ['run', '1280', '720', '--', prog.path],
        stripWayland: true,
      );
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      expect(await run.exitCode.timeout(const Duration(seconds: 20)), 42);
      expect(_hasPhoneSink(f), isTrue, reason: 'the session is still live');
    });

    for (final missing in [true, false]) {
      test('the game refuses without its sound when pactl ${missing ? 'is missing' : 'fails'}',
          () async {
        final f = Phone(omit: {if (missing) 'pactl'});
        if (!missing) {
          File(p.join(f.bin.path, 'pactl')).writeAsStringSync('#!/bin/bash\nexit 1\n');
        }
        f.put('kscreen.txt', kscreenAfter('1280x720'));
        _writeLive(f, 'token-1');
        final r = await f.script(['run', '1280', '720', '--', 'my-game']);
        expect(r.exitCode, 125);
        expect(
          r.stderr,
          contains("The phone's sound output could not be created."),
        );
        expect(f.callsTo('gamescope'), isEmpty);
      });
    }

    test('a child exit of 125 after placement becomes 1', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'game.sh'))
        ..writeAsStringSync('#!/bin/bash\nsleep 0.5\nexit 125\n');
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(f, ['run', '1280', '720', '--', prog.path]);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      expect(await run.exitCode.timeout(const Duration(seconds: 20)), 1);
    });

    test('run waits for a slow first window instead of timing out', () async {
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
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(await _isAlive(run), isTrue);
      File(p.join(f.stateDir, 'live')).deleteSync();
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 125);
      await _waitPidGone(_gamescopePid(f));
    });

    test('run gives up when a window never reaches the hidden screen', () async {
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
      _placeWindow(f, _gamescopePid(f), uuid, position: '"x" i 0 "y" i 0');
      final watch = Stopwatch()..start();
      expect(await run.exitCode.timeout(const Duration(seconds: 20)), 125);
      watch.stop();
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      await _waitPidGone(_gamescopePid(f));
    });

    test('live removed mid-run ends the child with 125 before placement', () async {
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
      expect(code, 125);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      await _waitPidGone(pid);
    });

    test('a window at the virtual origin counts as placed', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(await _isAlive(run), isTrue);
      expect(_readPhase(f), 'placed token-1');
      final unloads = _unloadCalls(f);
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
      expect(_unloadCalls(f), greaterThan(unloads));
    });

    test('a failed first placement is retried and the window is placed',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final busctl = File(p.join(f.bin.path, 'busctl'));
      busctl.writeAsStringSync(
        busctl.readAsStringSync().replaceFirst(
          r'*" org.kde.KWin /Scripting/Script"*" org.kde.kwin.Script run"*) ;;',
          r'''*" org.kde.KWin /Scripting/Script"*" org.kde.kwin.Script run"*)
    c=$(cat "$D/run-count.txt" 2>/dev/null || echo 0)
    c=$((c + 1))
    echo "$c" > "$D/run-count.txt"
    if [ "$c" -eq 1 ]; then exit 1; fi ;;''',
        ),
      );
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(await _isAlive(run), isTrue);
      final runs = f
          .callsTo('busctl')
          .where((a) => a.join(' ').contains('org.kde.kwin.Script run'))
          .length;
      expect(runs, greaterThanOrEqualTo(2));
      expect(
        f.callsTo('busctl').any((a) => a.contains('unloadScript')),
        isTrue,
      );
      expect(_readPhase(f), 'placed token-1');
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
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
      expect(await run.exitCode.timeout(const Duration(seconds: 20)), 125);
      await _waitPidGone(_gamescopePid(f));
    });

    test('SIGTERM to run before placement exits 125', () async {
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
      expect(code, 125);
      await _waitPidGone(pid);
    });

    test('SIGTERM to run after placement closes the child', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'term-game.sh'))
        ..writeAsStringSync(
          "#!/bin/bash\n"
          "trap 'printf \"GOTTERM\\n\" >> \"\$TSUMIGE_TEST_LOG\"; exit 0' TERM\n"
          "sleep 30 &\n"
          "wait\n",
        );
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(f, ['run', '1280', '720', '--', prog.path]);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      final pid = _gamescopePid(f);
      run.kill();
      final code = await run.exitCode.timeout(const Duration(seconds: 5));
      expect(code, 143);
      await _waitPidGone(pid);
      final lines = f.log.readAsLinesSync();
      final termIdx = lines.indexWhere((l) => l == 'GOTTERM');
      final unloadIdx = lines.indexWhere((l) => l == 'ARG unloadScript');
      expect(termIdx, isNonNegative);
      expect(unloadIdx, isNonNegative);
      expect(termIdx, lessThan(unloadIdx));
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
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 125);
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
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 125);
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
      expect(await run.exitCode.timeout(const Duration(seconds: 5)), 125);
      await _waitPidGone(pid);
      final stops = f
          .callsTo('systemctl')
          .where((a) => a.contains('sunshine'));
      expect(stops, isEmpty);
      final live2 = _readLive(f);
      expect(live2, isNotNull);
      expect(live2, isNot(live1));
    });

    test('up over a placed game leaves it running on the new screen',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      var r = await f.script(['up', '1920', '1080'],
          extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final live1 = _readLive(f);
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1920', '1080', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed $live1');
      f.log.writeAsStringSync('');
      r = await f.script(['up', '1920', '1080'],
          extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'});
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final live2 = _readLive(f);
      expect(live2, isNotNull);
      expect(live2, isNot(live1));
      await _waitForPhase(f, 'placed $live2');
      expect(_hasPhoneSink(f), isTrue);
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
      expect(
        f.callsTo('systemctl').where((a) => a.contains('sunshine')),
        isEmpty,
      );
    });

    test('a new token after release places the game again', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed token-1');
      expect(_hasPhoneSink(f), isTrue);
      expect(
        f.callsTo('gamescope').single,
        containsAllInOrder([
          '--',
          'env',
          'PULSE_SINK=tsumige-phone',
          'PIPEWIRE_NODE=tsumige-phone',
          'sleep',
        ]),
      );
      File(p.join(f.stub.path, 'modules.txt')).writeAsStringSync('');
      for (var i = 0; i < 250 && !_hasPhoneSink(f); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(_hasPhoneSink(f), isTrue);
      expect(_readPhase(f), 'placed token-1');
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      expect(_hasPhoneSink(f), isFalse);
      _writeLive(f, 'token-2');
      await _waitForPhase(f, 'placed token-2');
      expect(_hasPhoneSink(f), isTrue);
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
    });

    test('a failed second placement releases without retrying the token',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed token-1');
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      _placeWindow(f, _gamescopePid(f), uuid, position: '"x" i 0 "y" i 0');
      _writeLive(f, 'token-2');
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(_readPhase(f), 'released');
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
      final loads = f
          .callsTo('busctl')
          .where((a) => a.join(' ').contains('org.kde.kwin.Script run'))
          .length;
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(
        f
            .callsTo('busctl')
            .where((a) => a.join(' ').contains('org.kde.kwin.Script run'))
            .length,
        loads,
      );
      _placeWindow(f, _gamescopePid(f), uuid);
      _writeLive(f, 'token-3');
      await _waitForPhase(f, 'placed token-3');
      expect(await _isAlive(run), isTrue);
    });

    test('close before placement ends the child with 125', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      final pid = _gamescopePid(f);
      expect(_readPhase(f), 'starting');
      final close = await f.script(['close']);
      expect(close.exitCode, 0, reason: '${close.stderr}');
      expect(await run.exitCode.timeout(const Duration(seconds: 10)), 125);
      await _waitPidGone(pid);
    });

    test('close after placement ends the child with its exit code', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed token-1');
      final pid = _gamescopePid(f);
      final close = await f.script(['close']);
      expect(close.exitCode, 0, reason: '${close.stderr}');
      expect(await run.exitCode.timeout(const Duration(seconds: 10)), 143);
      await _waitPidGone(pid);
    });

    test('close while released ends the child', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      final pid = _gamescopePid(f);
      final close = await f.script(['close']);
      expect(close.exitCode, 0, reason: '${close.stderr}');
      expect(await run.exitCode.timeout(const Duration(seconds: 10)), 143);
      await _waitPidGone(pid);
    });

    test('close with no game running exits 0', () async {
      final f = Phone();
      final r = await f.script(['close']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    });

    test('the child exit code after a release passes through', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final prog = File(p.join(f.root.path, 'game.sh'))
        ..writeAsStringSync('#!/bin/bash\nsleep 2\nexit 42\n');
      Process.runSync('chmod', ['755', prog.path]);
      final run = await _startRun(f, ['run', '1280', '720', '--', prog.path]);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed token-1');
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      expect(await run.exitCode.timeout(const Duration(seconds: 20)), 42);
    });

    test('finish after placement returns quickly and closes nothing',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      final watch = Stopwatch()..start();
      final finish = await f.script(['finish']);
      watch.stop();
      expect(finish.exitCode, 0, reason: '${finish.stderr}');
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      expect(_readLive(f), isNull);
      await _waitForPhase(f, 'released');
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
      final sched = f.callsTo('systemd-run').single;
      expect(sched, contains('--on-active=3'));
    });

    test('release removes live and waits for the game to settle', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      final release = await f.script(['release']);
      expect(release.exitCode, 0, reason: '${release.stderr}');
      expect(_readLive(f), isNull);
      await _waitForPhase(f, 'released');
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
    });

    test('attach needs a live session', () async {
      final f = Phone();
      final r = await f.script(['attach']);
      expect(r.exitCode, 125);
      expect(r.stderr, contains('live'));
    });

    test('attach needs a running game', () async {
      final f = Phone();
      _writeLive(f, 'token-1');
      final r = await f.script(['attach']);
      expect(r.exitCode, 125);
      expect(r.stderr, contains('running'));
    });

    test('attach waits through starting then returns when the session ends',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      final attach = await _startRun(f, ['attach']);
      addTearDown(() {
        try {
          attach.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await _isAlive(attach), isTrue);
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForPhase(f, 'placed token-1');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await _isAlive(attach), isTrue);
      File(p.join(f.stateDir, 'live')).deleteSync();
      expect(await attach.exitCode.timeout(const Duration(seconds: 10)), 0);
      expect(await _isAlive(run), isTrue);
      expect(_pidAlive(_gamescopePid(f)), isTrue);
    });

    test('attach times out when the game never places', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      _placeWindow(f, _gamescopePid(f), uuid, position: '"x" i 0 "y" i 0');
      _writeLive(f, 'token-2');
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(_readPhase(f), 'released');
      final attach = await f.script(['attach']);
      expect(attach.exitCode, 125);
      expect(await _isAlive(run), isTrue);
    });

    test('two overlapping up calls leave Sunshine running', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      File(p.join(f.bin.path, 'systemd-run')).writeAsStringSync(
        '$_stubHeader'
        'sleep 1\n'
        '${_stubBodies['systemd-run']}',
      );
      final first = await _startRun(f, ['up', '1920', '1080'],
          extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'});
      addTearDown(() {
        try {
          first.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await _waitForLog(f, 'CALL systemd-run');
      final second = await f.script(['up', '1920', '1080'],
          extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'});
      expect(second.exitCode, 0, reason: '${second.stderr}');
      expect(await first.exitCode.timeout(const Duration(seconds: 20)), 0);
      expect(_readLive(f), isNotNull);
      expect(
        f.callsTo('systemctl').where((a) => a.contains('sunshine')),
        isEmpty,
      );
    });

    test('attach waits for a supervisor that starts a second later', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final attach = await _startRun(f, ['attach']);
      addTearDown(() {
        try {
          attach.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await _isAlive(attach), isTrue);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForPhase(f, 'placed token-1');
      expect(await _isAlive(attach), isTrue);
      File(p.join(f.stateDir, 'live')).deleteSync();
      expect(await attach.exitCode.timeout(const Duration(seconds: 10)), 0);
      expect(await _isAlive(run), isTrue);
    });

    test('finish waits while a fresh run still reports starting', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      File(p.join(f.bin.path, 'kscreen-doctor')).writeAsStringSync(
        '$_stubHeader'
        r'case " $* " in *" -o "*) sleep 2;; esac'
        '\n'
        '${_stubBodies['kscreen-doctor']}',
      );
      _writeLive(f, 'token-1');
      File(p.join(f.stateDir, 'phase')).writeAsStringSync('released\n');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() {
        try {
          run.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      for (var i = 0; i < 250; i++) {
        final probe = await Process.run(
          'flock',
          ['-n', p.join(f.stateDir, 'run.lock'), 'true'],
          environment: f.env,
          includeParentEnvironment: false,
        );
        if (probe.exitCode != 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(_readPhase(f), 'starting');
      final watch = Stopwatch()..start();
      final finish = await f.script(['finish']);
      watch.stop();
      expect(finish.exitCode, 0, reason: '${finish.stderr}');
      expect(
        watch.elapsed,
        greaterThanOrEqualTo(const Duration(seconds: 1)),
      );
      expect(await run.exitCode.timeout(const Duration(seconds: 10)), 125);
    });

    test('a retrying second placement reports placing until it unloads',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed token-1');
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      _placeWindow(f, _gamescopePid(f), uuid, position: '"x" i 0 "y" i 0');
      _writeLive(f, 'token-2');
      await _waitForPhase(f, 'placing token-2');
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForPhase(f, 'placed token-2');
      expect(await _isAlive(run), isTrue);
    });

    test('attach waits while its own token is placing', () async {
      final f = Phone();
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
      _writeLive(f, 'token-1');
      File(p.join(f.stateDir, 'phase')).writeAsStringSync('placing token-1\n');
      final attach = await _startRun(f, ['attach']);
      addTearDown(() {
        try {
          attach.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(await _isAlive(attach), isTrue);
      File(p.join(f.stateDir, 'phase')).writeAsStringSync('placed token-1\n');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await _isAlive(attach), isTrue);
      File(p.join(f.stateDir, 'live')).deleteSync();
      expect(await attach.exitCode.timeout(const Duration(seconds: 10)), 0);
      holder.kill(ProcessSignal.sigkill);
    });

    test('up during a retry waits for the placement script to unload',
        () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      final first = await f.script(['up', '1920', '1080']);
      expect(first.exitCode, 0, reason: '${first.stderr}');
      final live1 = _readLive(f);
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1920', '1080', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed $live1');
      final busctl = File(p.join(f.bin.path, 'busctl'));
      busctl.writeAsStringSync(
        busctl.readAsStringSync().replaceFirst(
              r'*" org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript "*) ;;',
              r'''*" org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript "*)
    sleep 0.5
    printf 'UNLOADED\n' >> "$TSUMIGE_TEST_LOG" ;;''',
            ).replaceFirst(
              r'*" org.kde.KWin /KWin org.kde.KWin getWindowInfo "*)',
              r'*" org.kde.KWin /KWin org.kde.KWin getWindowInfo "*) sleep 0.2; ',
            ),
      );
      File(p.join(f.stateDir, 'live')).deleteSync();
      await _waitForPhase(f, 'released');
      _placeWindow(f, _gamescopePid(f), uuid, position: '"x" i 0 "y" i 0');
      _writeLive(f, 'token-2');
      await _waitForPhase(f, 'placing token-2');
      f.log.writeAsStringSync('');
      final up = await _startRun(f, ['up', '1920', '1080']);
      addTearDown(() {
        try {
          up.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      expect(await up.exitCode.timeout(const Duration(seconds: 20)), 0);
      final lines = f.log.readAsLinesSync();
      final unloadedAt = lines.indexWhere((l) => l == 'UNLOADED');
      var stopAt = -1;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i] != 'CALL systemctl') continue;
        final args = <String>[];
        var j = i + 1;
        while (j < lines.length && lines[j].startsWith('ARG ')) {
          args.add(lines[j].substring(4));
          j++;
        }
        if (args.contains('stop') &&
            args.contains('tsumige-screen.service')) {
          stopAt = i;
          break;
        }
      }
      expect(unloadedAt, isNonNegative);
      expect(stopAt, isNonNegative);
      expect(stopAt, greaterThan(unloadedAt));
    });

    test('run waits for a lock probe to finish instead of refusing', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final holder = await Process.start(
        'flock',
        [p.join(f.stateDir, 'run.lock'), 'sleep', '0.1'],
        environment: f.env,
        includeParentEnvironment: false,
      );
      addTearDown(() {
        try {
          holder.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      expect(await _isAlive(run), isTrue);
      expect(_readPhase(f), 'starting');
    });

    test('release exits 125 when the game does not settle', () async {
      final f = Phone();
      _writeLive(f, 'token-1');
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
      final release = await f.script(['release']);
      expect(release.exitCode, 125);
      expect(_readLive(f), isNull);
      holder.kill(ProcessSignal.sigkill);
    });

    test('a game ending during attach reports 3', () async {
      final f = Phone();
      f.put('kscreen.txt', kscreenAfter('1280x720'));
      _writeLive(f, 'token-1');
      _useExecGamescope(f);
      final run = await _startRun(f, ['run', '1280', '720', '--', 'sleep', '30']);
      addTearDown(() => _killRunAndGame(run, f));
      await _waitForLog(f, 'CALL gamescope');
      const uuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      _placeWindow(f, _gamescopePid(f), uuid);
      await _waitForQuiescent(f);
      expect(_readPhase(f), 'placed token-1');
      final attach = await _startRun(f, ['attach']);
      addTearDown(() {
        try {
          attach.kill(ProcessSignal.sigkill);
        } catch (_) {}
      });
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await _isAlive(attach), isTrue);
      Process.killPid(_gamescopePid(f));
      expect(await attach.exitCode.timeout(const Duration(seconds: 10)), 3);
      expect(await run.exitCode.timeout(const Duration(seconds: 10)), 143);
    });

    test('running and wait follow the run lock', () async {
      final f = Phone();
      expect((await f.script(['running'])).exitCode, 1);
      final holder = await _holdRunLock(f);
      expect((await f.script(['running'])).exitCode, 0);
      final wait = await _startRun(f, ['wait']);
      expect(await _isAlive(wait), isTrue);
      holder.kill(ProcessSignal.sigkill);
      expect(await wait.exitCode.timeout(const Duration(seconds: 10)), 0);
      expect((await f.script(['running'])).exitCode, 1);
    });

    test('guard stops Sunshine only with no Tsumige and no game', () async {
      const unit = 'tsumige-sunshine.service';
      final f = Phone();
      f.put('app.txt', 'b true\n');
      final sunshine = await _startRun(f, ['guard', unit, '--', 'sleep', '30']);
      addTearDown(() => sunshine.kill(ProcessSignal.sigkill));
      Future<void> expectNoStop() async {
        f.log.writeAsStringSync('');
        await _waitForLog(f, 'CALL busctl');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(f.callsTo('systemctl'), isEmpty);
      }

      await expectNoStop();
      expect(
        File('/proc/${sunshine.pid}/cmdline').readAsStringSync(),
        'sleep\x0030\x00',
      );
      f.put('app.txt', '');
      await expectNoStop();

      final holder = await _holdRunLock(f);
      f.put('app.txt', 'b false\n');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(f.callsTo('systemctl'), isEmpty);

      holder.kill(ProcessSignal.sigkill);
      await _waitForLog(f, 'CALL systemctl');
      expect(
        f.callsTo('systemctl').first,
        ['--user', 'stop', '--no-block', unit],
      );
    });

    test('shown takes no arguments and is listed in the usage', () async {
      final f = Phone();
      final r = await f.script(['shown', 'x']);
      expect(r.exitCode, 2);
      expect(r.stderr, contains('shown'));
      final usage = await f.script([]);
      expect(usage.exitCode, 2);
      expect(usage.stderr, contains('shown'));
    });

    test('shown is 0 only for a placed game with the live token', () async {
      final f = Phone();
      var r = await f.script(['shown']);
      expect(r.exitCode, 1);

      Directory(f.stateDir).createSync(recursive: true);
      r = await f.script(['shown']);
      expect(r.exitCode, 1);

      _writeLive(f, 'token-1');
      File(p.join(f.stateDir, 'phase')).writeAsStringSync('starting\n');
      r = await f.script(['shown']);
      expect(r.exitCode, 1);

      File(p.join(f.stateDir, 'phase')).writeAsStringSync('placed token-1\n');
      r = await f.script(['shown']);
      expect(r.exitCode, 1);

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

      final watch = Stopwatch()..start();
      r = await f.script(['shown']);
      watch.stop();
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      // The probe changes nothing and asks nothing of the stubbed tools.
      expect(_readLive(f), 'token-1');
      expect(_readPhase(f), 'placed token-1');
      expect(File(p.join(f.stateDir, 'close')).existsSync(), isFalse);
      expect(f.calls(), isEmpty);

      _writeLive(f, 'token-2');
      r = await f.script(['shown']);
      expect(r.exitCode, 1);

      _writeLive(f, 'token-1');
      File(p.join(f.stateDir, 'phase')).writeAsStringSync('released\n');
      r = await f.script(['shown']);
      expect(r.exitCode, 1);

      File(p.join(f.stateDir, 'phase')).writeAsStringSync('placing token-1\n');
      r = await f.script(['shown']);
      expect(r.exitCode, 1);
      holder.kill(ProcessSignal.sigkill);
    });

    test('hooks work when folders contain spaces, quotes, % and \$', () async {
      final f = Phone(prefix: 'odd \'sq\' %pct% \$dol ');
      f.put('kscreen.txt', kscreenBefore());
      f.put('kscreen-after.txt', kscreenAfter('1920x1080'));
      f.put('kscreen-restored.txt', kscreenRestored());
      final r = await f.script(
        ['up', '1920', '1080'],
        extraEnv: {'TSUMIGE_SUNSHINE_UNIT': 'sunshine.service'},
      );
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final run = f.callsTo('systemd-run').single;
      expect(run.any((a) => a.startsWith('ExecStop=')), isTrue);
      expect(run.any((a) => a.startsWith('ExecStopPost=')), isTrue);
      expect(run.any((a) => a.contains('TSUMIGE_PHONE_SCRIPT')), isTrue);
      expect(run.any((a) => a.contains(f.stateDir)), isFalse);
      for (final name in ['ExecStopPost', 'ExecStop']) {
        _writeLive(f, 'token-1');
        final hookResult = await _runUnitCommand(
          f,
          hookOf(run, name),
          extraEnv: {'MAINPID': '4242'},
        );
        expect(hookResult.exitCode, 0, reason: '${hookResult.stderr}');
        expect(_readLive(f), isNull);
        expect(
          f.callsTo('systemctl').single,
          containsAllInOrder(
              ['--user', 'stop', '--no-block', 'sunshine.service']),
        );
        f.log.writeAsStringSync('');
      }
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
      expect(await run.exitCode.timeout(const Duration(seconds: 15)), 125);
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
