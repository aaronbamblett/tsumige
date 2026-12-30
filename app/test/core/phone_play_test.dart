// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/phone_play.dart';

const _linux = HostPlatform(HostOs.linux);
const _flatpak = HostPlatform(HostOs.linux, inFlatpak: true);

void main() {
  late Directory temp;
  late DataDir dir;
  late DateTime now;
  final t0 = DateTime.utc(2026, 12, 30, 12);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('tsumige_phone_play_');
    dir = DataDir(temp.path);
    now = t0;
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  PhoneSelection selection() => PhoneSelection(dir: dir, clock: () => now);

  File nextFile() => File(p.join(temp.path, 'phone', 'next.json'));

  group('PhoneSelection', () {
    test('write then take returns the game once', () async {
      await selection().write('g1');
      final stored = jsonDecode(nextFile().readAsStringSync());
      expect(stored['gameId'], 'g1');
      expect(DateTime.parse(stored['requestedAt'] as String).isUtc, isTrue);

      expect(await selection().take(), 'g1');
      expect(nextFile().readAsStringSync(), '{}');
    });

    test('a request can be taken only once', () async {
      await selection().write('g1');
      expect(await selection().take(), 'g1');
      expect(await selection().take(), isNull);
    });

    test('take returns null when nothing was requested', () async {
      expect(await selection().take(), isNull);
    });

    test('take returns null for a stale request', () async {
      await selection().write('g1');
      now = t0.add(const Duration(minutes: 2, seconds: 1));
      expect(await selection().take(), isNull);
    });

    test('take honours a request exactly two minutes old', () async {
      await selection().write('g1');
      now = t0.add(const Duration(minutes: 2));
      expect(await selection().take(), 'g1');
    });

    test('take returns null for a request from the future', () async {
      now = t0.add(const Duration(minutes: 2, seconds: 1));
      await selection().write('g1');
      now = t0;
      expect(await selection().take(), isNull);
    });

    test('take honours a request two minutes in the future', () async {
      now = t0.add(const Duration(minutes: 2));
      await selection().write('g1');
      now = t0;
      expect(await selection().take(), 'g1');
    });

    test('take returns null for malformed files', () async {
      Directory(p.join(temp.path, 'phone')).createSync(recursive: true);
      for (final body in ['not json', '[1, 2]', '"g1"', '42', 'null']) {
        nextFile().writeAsStringSync(body);
        expect(await selection().take(), isNull, reason: body);
      }
    });

    test('take returns null for wrong types', () async {
      await nextFile().parent.create(recursive: true);
      final cases = [
        {'gameId': 42, 'requestedAt': t0.toIso8601String()},
        {'gameId': 'g1', 'requestedAt': 123},
        {'gameId': 'g1'},
        {'requestedAt': t0.toIso8601String()},
        {'gameId': 'g1', 'requestedAt': 'yesterday'},
      ];
      for (final body in cases) {
        nextFile().writeAsStringSync(jsonEncode(body));
        expect(await selection().take(), isNull, reason: '$body');
      }
    });

    test('take returns null when the overwrite fails', () async {
      await selection().write('g1');
      final folder = Directory(p.join(temp.path, 'phone'));
      Process.runSync('chmod', ['555', folder.path]);
      addTearDown(() {
        Process.runSync('chmod', ['755', folder.path]);
      });
      expect(await selection().take(), isNull);
    });
  });

  group('PhoneScreenHost', () {
    PhoneScreenHost host({
      HostPlatform platform = _linux,
      Future<ProcessResult> Function(String, List<String>)? run,
    }) => PhoneScreenHost(dir: dir, platform: platform, runProcess: run);

    test('install writes the script with mode 700', () async {
      final path = await host().install('#!/usr/bin/env bash\n');
      expect(path, p.join(temp.path, 'phone', phoneScreenScriptName));
      expect(File(path).readAsStringSync(), '#!/usr/bin/env bash\n');
      expect(FileStat.statSync(path).mode & 0x1FF, 0x1C0);
    });

    test('install replaces changed content', () async {
      await host().install('old\n');
      await host().install('new\n');
      final path = p.join(temp.path, 'phone', phoneScreenScriptName);
      expect(File(path).readAsStringSync(), 'new\n');
      expect(FileStat.statSync(path).mode & 0x1FF, 0x1C0);
    });

    test('install skips an identical executable script', () async {
      await host().install('same\n');
      final file = File(p.join(temp.path, 'phone', phoneScreenScriptName));
      final ancient = DateTime(2020);
      file.setLastModifiedSync(ancient);
      await host().install('same\n');
      expect(
        file.statSync().modified.microsecondsSinceEpoch,
        ancient.microsecondsSinceEpoch,
      );
    });

    test('place and close run the script with the phone tag', () async {
      final seen = <(String, List<String>)>[];
      Future<ProcessResult> run(String exe, List<String> args) async {
        seen.add((exe, args));
        return ProcessResult(1, 0, '', '');
      }

      final h = host(run: run);
      final path = await h.install('#!/usr/bin/env bash\n');
      expect((await h.place()).success, isTrue);
      expect((await h.close()).success, isTrue);
      expect(seen.length, 2);
      expect(seen[0].$1, path);
      expect(seen[0].$2, ['place', phoneRunTag]);
      expect(seen[1].$1, path);
      expect(seen[1].$2, ['close', phoneRunTag]);
    });

    test('inside Flatpak the script runs through flatpak-spawn', () async {
      final seen = <(String, List<String>)>[];
      Future<ProcessResult> run(String exe, List<String> args) async {
        seen.add((exe, args));
        return ProcessResult(1, 0, '', '');
      }

      final h = host(platform: _flatpak, run: run);
      final path = await h.install('#!/usr/bin/env bash\n');
      expect((await h.place()).success, isTrue);
      expect((await h.close()).success, isTrue);
      expect(seen.length, 2);
      expect(seen[0].$1, 'flatpak-spawn');
      expect(seen[0].$2, ['--host', path, 'place', phoneRunTag]);
      expect(seen[1].$1, 'flatpak-spawn');
      expect(seen[1].$2, ['--host', path, 'close', phoneRunTag]);
    });

    test('a non-zero exit reports success false with trimmed stderr', () async {
      Future<ProcessResult> run(String exe, List<String> args) async =>
          ProcessResult(1, 1, '', '  boom\n');
      final result = await host(run: run).place();
      expect(result.success, isFalse);
      expect(result.stderr, 'boom');
    });

    test('a start failure reports success false with the reason', () async {
      Future<ProcessResult> run(String exe, List<String> args) async =>
          throw const ProcessException('phone-screen.sh', ['place', 'phone']);
      final result = await host(run: run).close();
      expect(result.success, isFalse);
      expect(result.stderr, isNotEmpty);
    });
  });
}
