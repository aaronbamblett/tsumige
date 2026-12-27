// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:tsumige/src/core/covers.dart';
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/launch/args.dart';
import 'package:tsumige/src/core/launch/game_runner.dart';
import 'package:tsumige/src/core/launch/launch_command.dart';
import 'package:tsumige/src/core/launch/log_files.dart';
import 'package:tsumige/src/core/launch/process_table.dart';
import 'package:tsumige/src/core/launch/session_recorder.dart';
import 'package:tsumige/src/core/launch/steam_registry.dart';
import 'package:tsumige/src/core/model.dart';
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/store.dart';
import 'package:tsumige/src/core/trash.dart';
import 'package:tsumige/src/features/library/domain/steam_library.dart';
import 'package:uuid/uuid.dart';

class _MemStore implements SessionStore {
  _MemStore(this.loaded);
  LoadedLibrary loaded;

  @override
  Future<LoadedLibrary> load() async => LoadedLibrary(
    library: Library(
      games: [for (final g in loaded.library.games) Game.fromJson(g.toJson())],
    ),
    stamp: loaded.stamp,
  );

  @override
  Future<void> save(LoadedLibrary next) async {
    loaded = next;
  }
}

class _FakeProc implements StartedProcess {
  _FakeProc({required this.exitCode, required this.logClosed});

  @override
  final int pid = 999;

  @override
  final Future<int> exitCode;

  @override
  final Future<void> logClosed;
}

class _FakeStarter implements ProcessStarter {
  _FakeStarter(this._fn);
  final Future<StartedProcess> Function(LaunchCommand, File) _fn;

  @override
  Future<StartedProcess> start(LaunchCommand command, File log) =>
      _fn(command, log);
}

class _SeqTable implements ProcessTable {
  _SeqTable(this.seq);
  final List<bool> seq;
  var i = 0;

  @override
  Future<List<int>> pidsWithEnv(String key, String value) async {
    final active = seq[i < seq.length ? i : seq.length - 1];
    i++;
    return active ? [1234] : [];
  }
}

Uint8List _validPng() {
  final image = img.Image(width: 16, height: 16);
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  setUp(resetBackupSessionForTest);

  group('store integrity & serialization', () {
    test('concurrent saveLibrary calls serialize without tmp collision', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-conc-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final loaded = LoadedLibrary(
        library: Library(games: [Game(id: const Uuid().v4(), title: 'A')]),
      );
      await saveLibrary(dir, loaded);
      // Two overlapping saves on the same LoadedLibrary serialize safely.
      await Future.wait([
        saveLibrary(dir, loaded),
        saveLibrary(dir, loaded),
      ]);
      final reloaded = await loadLibrary(dir);
      expect(reloaded.library.games, hasLength(1));
    });

    test('non-int schema_version and non-List games throw InvalidJson', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-schema-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));

      await dir.libraryJson.writeAsString(
        jsonEncode({'schema_version': '2', 'games': []}),
      );
      await expectLater(loadLibrary(dir), throwsA(isA<InvalidJson>()));

      await dir.libraryJson.writeAsString(
        jsonEncode({'schema_version': 3.0, 'games': []}),
      );
      await expectLater(loadLibrary(dir), throwsA(isA<NewerSchema>()));

      await dir.libraryJson.writeAsString(
        jsonEncode({'schema_version': 1, 'games': 'corrupt'}),
      );
      await expectLater(loadLibrary(dir), throwsA(isA<InvalidJson>()));
    });

    test('duplicate game ids and malformed groups are recorded as skipped', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-dup-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final id = const Uuid().v4();
      await dir.libraryJson.writeAsString(jsonEncode({
        'schema_version': 1,
        'games': [
          {'id': id, 'title': 'First'},
          {'id': id, 'title': 'Duplicate'},
        ],
        'groups': [
          {'bad': true},
        ],
      }));
      final loaded = await loadLibrary(dir);
      expect(loaded.library.games, hasLength(1));
      expect(loaded.skipped, hasLength(2));
      await expectLater(
        saveLibrary(dir, loaded),
        throwsA(isA<SkippedEntriesPresent>()),
      );
    });
  });

  group('art path safety & decode validation', () {
    test('path traversal in cover/background is stripped on load and ignored in trash', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-trav-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      await dir.libraryJson.writeAsString('keep');
      final parsed = Game.fromJson({
        'id': const Uuid().v4(),
        'cover': '../../library.json',
        'background': '/etc/passwd',
      });
      expect(parsed.cover, isNull);
      expect(parsed.background, isNull);

      final unsafe = Game(
        id: const Uuid().v4(),
        cover: '../../library.json',
        background: 'game.json',
      );
      await moveToTrash(dir, unsafe);
      expect(await dir.libraryJson.readAsString(), 'keep');
    });

    test('corrupt image bytes do not destroy an existing valid cover', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-corrupt-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final id = const Uuid().v4();
      final good = await storeOriginal(dir, id, _validPng());
      await writeThumbnails(dir, id, good);

      // Valid PNG magic header followed by garbage.
      final badPng = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 1, 2, 3,
      ]);
      await expectLater(
        storeOriginal(dir, id, badPng),
        throwsA(isA<CoverException>().having(
          (e) => e.error,
          'error',
          CoverError.decodeFailed,
        )),
      );
      expect(File(p.join(dir.coversOriginal.path, good)).existsSync(), isTrue);
      expect(File(thumbPath(dir, id, 256)).existsSync(), isTrue);
    });
  });

  group('paths, args & steam parsing', () {
    test('realPath expands ~/ using HOME instead of CWD', () {
      final home = Directory.systemTemp
          .createTempSync('tsumige-home-')
          .resolveSymbolicLinksSync();
      addTearDown(() => Directory(home).deleteSync(recursive: true));
      expect(
        realPath('~/Games/vn/start.sh', env: {'HOME': home}),
        p.join(home, 'Games', 'vn', 'start.sh'),
      );
    });

    test('splitArgs handles backslash-led tokens and quoted Windows paths', () {
      expect(splitArgs(r'\a'), ['a']);
      expect(splitArgs(r'\a b'), ['a', 'b']);
      expect(splitArgs(r'"C:\Games\VN\save"'), [r'C:\Games\VN\save']);
      expect(splitArgs(r'"C:\\Program Files\\x.exe"'), [r'C:\Program Files\x.exe']);
    });

    test('parseAppRunningFlag reads per-app Running DWORD', () {
      expect(
        parseAppRunningFlag(
          'HKEY_CURRENT_USER\\Software\\Valve\\Steam\\Apps\\123\r\n'
          '    Running    REG_DWORD    0x1\r\n',
        ),
        isTrue,
      );
      expect(
        parseAppRunningFlag('    Running    REG_DWORD    0x0\r\n'),
        isFalse,
      );
      expect(parseAppRunningFlag('ERROR: not found'), isNull);
    });

    test('parseAppManifest ignores nested section keys', () {
      const acf = '''
"AppState"
{
\t"appid"\t\t"1234"
\t"name"\t\t"Real Game"
\t"installdir"\t\t"RealDir"
\t"StateFlags"\t\t"4"
\t"InstalledDepots"
\t{
\t\t"1235"
\t\t{
\t\t\t"name"\t\t"Shadowed Name"
\t\t\t"appid"\t\t"9999"
\t\t}
\t}
}
''';
      final parsed = parseAppManifest(acf);
      expect(parsed, isNotNull);
      expect(parsed!.appId, 1234);
      expect(parsed.name, 'Real Game');
      expect(parsed.installDir, 'RealDir');
    });
  });

  group('launch command & runner hardening', () {
    test('empty string overrides fall back to defaults and Wine ignores Proton default', () {
      final game = Game(
        id: 'g1',
        launch: LaunchOverrides(
          mode: LaunchMode.wine,
          executable: '/g/game.exe',
          runner: '',
          prefix: '',
        ),
      );
      final cmd = buildLaunchCommand(
        game,
        const LaunchDefaults(
          prefix: '/def/pfx',
          runner: '/opt/proton-ge',
          locale: '',
          umuGameId: 'umu-default',
        ),
        hostEnv: const {},
      );
      expect(cmd.executable, 'wine');
      expect(cmd.env['WINEPREFIX'], '/def/pfx');
    });

    test('flatpakSteam flag launches Flatpak Steam', () {
      final game = Game(
        id: 'g1',
        launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 555),
      );
      final cmd = buildLaunchCommand(
        game,
        const LaunchDefaults(prefix: '/p', locale: '', umuGameId: 'umu-default'),
        hostEnv: const {},
        flatpakSteam: true,
      );
      expect(cmd.executable, 'flatpak');
      expect(cmd.args, ['run', 'com.valvesoftware.Steam', '-applaunch', '555']);
    });

    test('macOS .app detection handles trailing slash and uppercase', () {
      final game = Game(
        id: 'g1',
        launch: LaunchOverrides(
          mode: LaunchMode.native,
          executable: '/Applications/MyVN.APP/',
        ),
      );
      final cmd = buildLaunchCommand(
        game,
        const LaunchDefaults(prefix: '/p', locale: '', umuGameId: 'umu-default'),
        hostEnv: const {},
        platform: const HostPlatform(HostOs.macos),
      );
      expect(cmd.executable, 'open');
      expect(cmd.args, ['-W', '-n', '/Applications/MyVN.APP', '--args']);
    });

    test('same-second launch logs get unique filenames', () {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-log-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final t = DateTime.utc(2026, 12, 27, 1, 2, 3);
      final a = newLaunchLog(dir, Game(id: '1', title: '日本語'), t);
      final b = newLaunchLog(dir, Game(id: '2', title: '別の題名'), t);
      expect(a.path, isNot(equals(b.path)));
    });

    test('Steam launch does not hang when Steam stays open, and deletes marker', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-steam-hang-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final game = Game(
        id: 'g1',
        title: 'Steam VN',
        launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 42),
      );
      final store = _MemStore(LoadedLibrary(library: Library(games: [game])));
      var now = DateTime.utc(2026, 12, 27, 1, 0, 0);
      final neverClosed = Completer<void>();
      final neverExited = Completer<int>();
      final phases = <LaunchPhase>[];

      final runner = GameRunner(
        dir: dir,
        store: store,
        starter: _FakeStarter((_, _) async => _FakeProc(
          exitCode: neverExited.future,
          logClosed: neverClosed.future,
        )),
        processTable: _SeqTable([true, false]),
        hostEnv: const {},
        platform: const HostPlatform(HostOs.linux),
        clock: () => now,
        sleep: (d) async {
          now = now.add(d);
        },
        steamPollInterval: const Duration(seconds: 10),
      );

      final result = await runner.launch(
        game,
        const LaunchDefaults(prefix: '/p', locale: '', umuGameId: 'umu-default'),
        onPhase: phases.add,
      );
      expect(result.sessionSeconds, 10);
      expect(phases, [LaunchPhase.starting, LaunchPhase.running, LaunchPhase.ended]);
      expect(File(p.join(runningDir(dir).path, 'g1.json')).existsSync(), isFalse);
    });

    test('Steam launcher failing immediately aborts instead of polling 3 min', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-steam-fail-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final game = Game(
        id: 'g1',
        title: 'Steam VN',
        launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 42),
      );
      final store = _MemStore(LoadedLibrary(library: Library(games: [game])));
      var polls = 0;

      final runner = GameRunner(
        dir: dir,
        store: store,
        starter: _FakeStarter((_, _) async => _FakeProc(
          exitCode: Future.value(127),
          logClosed: Future.value(),
        )),
        processTable: _SeqTable([false, false, false]),
        hostEnv: const {},
        platform: const HostPlatform(HostOs.linux),
        sleep: (_) async {
          polls++;
        },
      );

      final result = await runner.launch(
        game,
        const LaunchDefaults(prefix: '/p', locale: '', umuGameId: 'umu-default'),
      );
      expect(result.quickFailure, isTrue);
      expect(result.exitCode, 127);
      expect(polls, lessThanOrEqualTo(1));
    });

    test('overrideExe writes no running marker', () async {
      final dir = DataDir(
        Directory.systemTemp.createTempSync('tsumige-override-').path,
      );
      addTearDown(() => Directory(dir.root).deleteSync(recursive: true));
      final game = Game(
        id: 'g1',
        title: 'Patchable VN',
        launch: LaunchOverrides(mode: LaunchMode.wine, executable: '/g/game.exe'),
      );
      final store = _MemStore(LoadedLibrary(library: Library(games: [game])));
      final gate = Completer<int>();
      var markerExistedDuringRun = false;

      final runner = GameRunner(
        dir: dir,
        store: store,
        starter: _FakeStarter((_, _) async => _FakeProc(
          exitCode: gate.future,
          logClosed: Future.value(),
        )),
        processTable: _SeqTable([false]),
        hostEnv: const {},
        platform: const HostPlatform(HostOs.linux),
      );

      final future = runner.launch(
        game,
        const LaunchDefaults(prefix: '/p', locale: '', umuGameId: 'umu-default'),
        overrideExe: '/g/patch.exe',
        onPhase: (phase) {
          if (phase == LaunchPhase.running) {
            markerExistedDuringRun =
                File(p.join(runningDir(dir).path, 'g1.json')).existsSync();
            gate.complete(0);
          }
        },
      );
      await future;
      expect(markerExistedDuringRun, isFalse);
    });
  });
}
