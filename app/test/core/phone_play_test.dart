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
    PhoneScreenHost host() => PhoneScreenHost(dir: dir);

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

    test('scriptPath names the installed script', () {
      expect(
        host().scriptPath,
        p.join(temp.path, 'phone', phoneScreenScriptName),
      );
    });

    test('attach, close and release fail gracefully with no script', () async {
      expect(await host().attach(), 125);
      expect(await host().closeGame(), isFalse);
      expect(await host().releaseGame(), isFalse);
      expect(await host().shown(), isFalse);
    });

    test('attach, close and release run the installed script', () async {
      final h = host();
      await h.install('#!/bin/sh\nexit 0\n');
      expect(await h.attach(), 0);
      expect(await h.closeGame(), isTrue);
      expect(await h.releaseGame(), isTrue);
      expect(await h.shown(), isTrue);
      await h.install('#!/bin/sh\nexit 3\n');
      expect(await h.attach(), 3);
      expect(await h.closeGame(), isFalse);
      expect(await h.releaseGame(), isFalse);
      expect(await h.shown(), isFalse);
    });

    test('install leaves no temp files behind', () async {
      final path = await host().install('#!/usr/bin/env bash\n');
      await host().install('#!/usr/bin/env bash\nchanged\n');
      expect(File(path).readAsStringSync(), '#!/usr/bin/env bash\nchanged\n');
      expect(FileStat.statSync(path).mode & 0x1FF, 0x1C0);
      final leftovers = Directory(p.join(temp.path, 'phone'))
          .listSync()
          .where((entry) => entry.path.contains('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('attach, close and release run on the host inside a Flatpak',
        () async {
      final seen = <List<String>>[];
      Future<ProcessResult> fakeRunner(String exe, List<String> args) async {
        seen.add([exe, ...args]);
        return ProcessResult(0, 0, '', '');
      }

      final host = PhoneScreenHost(
        dir: dir,
        platform: const HostPlatform(HostOs.linux, inFlatpak: true),
        runCommand: fakeRunner,
      );
      expect(await host.attach(), 0);
      expect(await host.closeGame(), isTrue);
      expect(await host.releaseGame(), isTrue);
      expect(await host.shown(), isTrue);
      expect(seen, [
        [
          'flatpak-spawn',
          '--host',
          '--watch-bus',
          '--',
          host.scriptPath,
          'attach',
        ],
        ['flatpak-spawn', '--host', '--', host.scriptPath, 'close'],
        ['flatpak-spawn', '--host', '--', host.scriptPath, 'release'],
        ['flatpak-spawn', '--host', '--', host.scriptPath, 'shown'],
      ]);
    });

    test('attach, close and release run the script directly outside a Flatpak',
        () async {
      final seen = <List<String>>[];
      Future<ProcessResult> fakeRunner(String exe, List<String> args) async {
        seen.add([exe, ...args]);
        return ProcessResult(0, 0, '', '');
      }

      final host = PhoneScreenHost(
        dir: dir,
        platform: const HostPlatform(HostOs.linux),
        runCommand: fakeRunner,
      );
      expect(await host.attach(), 0);
      expect(await host.closeGame(), isTrue);
      expect(await host.releaseGame(), isTrue);
      expect(await host.shown(), isTrue);
      expect(seen, [
        [host.scriptPath, 'attach'],
        [host.scriptPath, 'close'],
        [host.scriptPath, 'release'],
        [host.scriptPath, 'shown'],
      ]);
    });

    test('a failed rename leaves no temp file behind', () async {
      final path = await host().install('old\n');
      File(path).deleteSync();
      Directory(path).createSync();
      await expectLater(host().install('new\n'), throwsA(anything));
      expect(Directory(path).existsSync(), isTrue);
      final leftovers = Directory(p.join(temp.path, 'phone'))
          .listSync()
          .where((entry) => entry.path.contains('.tmp'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
