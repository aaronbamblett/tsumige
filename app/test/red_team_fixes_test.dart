// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/covers.dart' as covers;
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/launch/args.dart';
import 'package:tsumige/src/core/launch/game_runner.dart';
import 'package:tsumige/src/core/launch/launch_command.dart';
import 'package:tsumige/src/core/launch/process_table.dart';
import 'package:tsumige/src/core/launch/session_recorder.dart';
import 'package:tsumige/src/core/launch/steam_registry.dart';
import 'package:tsumige/src/core/legacy_migration.dart';
import 'package:tsumige/src/core/model.dart' as core;
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/store.dart';
import 'package:tsumige/src/core/vndb.dart' as vndb;
import 'package:tsumige/src/features/library/data/library_repository.dart';
import 'package:tsumige/src/features/library/domain/folder_import.dart';
import 'package:tsumige/src/features/library/domain/game_editor.dart';
import 'package:tsumige/src/features/library/domain/installed_state.dart';
import 'package:tsumige/src/features/library/domain/steam_library.dart';
import 'package:tsumige/src/features/library/domain/vndb_markup.dart';
import 'package:tsumige/src/features/library/presentation/widgets/art_store.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';
import 'package:uuid/uuid.dart';

class _StubProcess implements StartedProcess {
  _StubProcess(this._exit, this._log);

  final Future<int> _exit;
  final Future<void> _log;

  @override
  int get pid => 1234;

  @override
  Future<int> get exitCode => _exit;

  @override
  Future<void> get logClosed => _log;
}

class _StubStarter implements ProcessStarter {
  _StubStarter(this.process);

  final StartedProcess process;

  @override
  Future<StartedProcess> start(LaunchCommand command, File logFile) async =>
      process;
}

class _ScriptedSteamRegistry implements SteamRegistry {
  _ScriptedSteamRegistry(this._states);

  final List<bool> _states;
  var _i = 0;

  @override
  Future<int?> runningAppId() async => null;

  @override
  Future<bool> isAppRunning(int appId) async {
    if (_i >= _states.length) return false;
    return _states[_i++];
  }
}

class _EmptyProcessTable implements ProcessTable {
  @override
  Future<List<int>> pidsWithEnv(String key, String value) async => const [];
}

class _DirSessionStore implements SessionStore {
  _DirSessionStore(this.dir);

  final DataDir dir;

  @override
  Future<core.LoadedLibrary> load() => loadLibrary(dir);

  @override
  Future<void> save(core.LoadedLibrary loaded) => saveLibrary(dir, loaded);
}

class _ReloadingRepo implements LibraryRepository {
  _ReloadingRepo(this.initial);

  core.LoadedLibrary initial;
  Completer<core.LoadedLibrary>? nextLoad;
  var failSave = false;
  var saveCount = 0;

  @override
  Future<core.LoadedLibrary> load() async {
    final pending = nextLoad;
    if (pending != null) {
      nextLoad = null;
      return pending.future;
    }
    return initial;
  }

  @override
  Future<void> save(core.LoadedLibrary loaded) async {
    saveCount++;
    if (failSave) throw ChangedOnDisk('/fake/library.json');
    initial = loaded;
  }

  @override
  Future<vndb.VndbRefreshReport> refreshVndbData(
    core.LoadedLibrary loaded,
  ) async => const vndb.VndbRefreshReport();

  @override
  Future<covers.ThumbReport> ensureThumbnails(core.Library library) async =>
      covers.ThumbReport();
}

void main() {
  group('H2/AGY-1 & M1: Windows Steam exit 1 and early session notification', () {
    test('Windows Steam launch tracks playtime even when explorer.exe exits 1', () async {
      final temp = Directory.systemTemp.createTempSync('tsumige_win_steam_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final dir = DataDir(temp.path);
      final id = const Uuid().v4();
      final game = core.Game(
        id: id,
        title: 'Steam VN',
        launch: core.LaunchOverrides(mode: core.LaunchMode.steam, steamAppId: 42),
      );
      await saveLibrary(dir, core.LoadedLibrary(library: core.Library(games: [game])));

      var now = DateTime.utc(2026, 12, 27, 12, 0, 0);
      final logClosed = Completer<void>();
      var notifiedBeforeLogClosed = false;

      final runner = GameRunner(
        dir: dir,
        store: _DirSessionStore(dir),
        starter: _StubStarter(_StubProcess(Future.value(1), logClosed.future)),
        platform: const HostPlatform(HostOs.windows),
        processTable: _EmptyProcessTable(),
        steamRegistry: _ScriptedSteamRegistry([false, true, true, false]),
        clock: () => now,
        sleep: (d) async => now = now.add(d),
        steamPollInterval: const Duration(seconds: 5),
      );

      final result = await runner.launch(
        game,
        const LaunchDefaults(
          prefix: '',
          locale: 'ja_JP.UTF-8',
          umuGameId: 'umu-default',
        ),
        onSessionRecorded: () {
          notifiedBeforeLogClosed = !logClosed.isCompleted;
          logClosed.complete();
        },
      );

      expect(result.quickFailure, isFalse);
      expect(result.exitCode, 0);
      expect(result.sessionSeconds, 10);
      expect(notifiedBeforeLogClosed, isTrue);
    });
  });

  group('H1/AGY-2 & M4: unreadable Steam and local paths stay unknown', () {
    test('real-disk unreadable steamapps and libraryfolders.vdf increment unreadableLibraries', () async {
      if (Platform.isWindows) return;
      final temp = Directory.systemTemp.createTempSync('tsumige_unreadable_steam_');
      addTearDown(() async {
        await Process.run('chmod', ['-R', '700', temp.path]);
        temp.deleteSync(recursive: true);
      });
      final steamRoot = Directory(p.join(temp.path, '.local', 'share', 'Steam'))
        ..createSync(recursive: true);
      final steamapps = Directory(p.join(steamRoot.path, 'steamapps'))
        ..createSync();
      final vdf = File(p.join(steamapps.path, 'libraryfolders.vdf'))
        ..writeAsStringSync('"libraryfolders" {}');

      // Make libraryfolders.vdf unreadable -> must count as unreadable library.
      await Process.run('chmod', ['000', vdf.path]);
      final vdfScan = await scanSteamLibraries(
        const HostPlatform(HostOs.linux),
        env: {'HOME': temp.path},
      );
      expect(vdfScan.hadRoots, isTrue);
      expect(vdfScan.unreadableLibraries, greaterThanOrEqualTo(1));

      // Restore vdf, make steamapps unreadable -> must count as unreadable library.
      await Process.run('chmod', ['600', vdf.path]);
      await Process.run('chmod', ['000', steamapps.path]);
      final dirScan = await scanSteamLibraries(
        const HostPlatform(HostOs.linux),
        env: {'HOME': temp.path},
      );
      expect(dirScan.hadRoots, isTrue);
      expect(dirScan.unreadableLibraries, greaterThanOrEqualTo(1));
    });

    test('Flatpak-masked paths and unreadable local folders resolve to unknown', () async {
      final states = await computeInstalledStates(
        games: [
          core.Game(
            id: 'g1',
            launch: core.LaunchOverrides(
              mode: core.LaunchMode.native,
              executable: '/usr/bin/my-vn',
            ),
          ),
          core.Game(
            id: 'g2',
            launch: core.LaunchOverrides(
              mode: core.LaunchMode.native,
              executable: '/tmp/my-vn',
            ),
          ),
        ],
        platform: const HostPlatform(HostOs.linux, inFlatpak: true),
        scanSteam: () async => throw StateError('no steam'),
        checkPathType: (_) async => FileSystemEntityType.notFound,
      );
      expect(states['g1'], InstalledState.unknown);
      expect(states['g2'], InstalledState.unknown);

      if (!Platform.isWindows) {
        final temp = Directory.systemTemp.createTempSync('tsumige_perm_');
        addTearDown(() async {
          await Process.run('chmod', ['-R', '700', temp.path]);
          temp.deleteSync(recursive: true);
        });
        final locked = Directory(p.join(temp.path, 'locked'))..createSync();
        await Process.run('chmod', ['000', locked.path]);
        expect(
          await checkLocalPathInstalled(p.join(locked.path, 'game.exe')),
          InstalledState.unknown,
        );
      }
    });
  });

  group('AGY-3 & M2: GameEditor reload wait and cover save rollback', () {
    test('GameEditor._currentLoaded waits for invalidated library reload', () async {
      final staleGame = core.Game(id: 'g1', title: 'Stale');
      final freshGame = core.Game(id: 'g1', title: 'Fresh');
      final repo = _ReloadingRepo(
        core.LoadedLibrary(library: core.Library(games: [staleGame])),
      );
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          libraryRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      await container.read(libraryProvider.future);
      final reloadCompleter = Completer<core.LoadedLibrary>();
      repo.nextLoad = reloadCompleter;
      container.invalidate(libraryProvider);

      final editFuture = container.read(gameEditorProvider).update(
        'g1',
        (g) => g.playStatus = core.PlayStatus.finished,
      );
      await Future<void>.delayed(Duration.zero);
      // Should still be waiting for the fresh load, not mutating staleGame.
      expect(staleGame.playStatus, isNull);

      reloadCompleter.complete(
        core.LoadedLibrary(library: core.Library(games: [freshGame])),
      );
      final ok = await editFuture;
      expect(ok, isTrue);
      expect(freshGame.playStatus, core.PlayStatus.finished);
      expect(staleGame.playStatus, isNull);
    });

    testWidgets('storeCoverBytes preserves old cover when library save fails',
        (tester) async {
      final temp = Directory.systemTemp.createTempSync('tsumige_cover_rb_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final dir = DataDir(temp.path);
      final oldPng = img.encodePng(img.Image(width: 8, height: 8));
      final newJpg = img.encodeJpg(img.Image(width: 8, height: 8));
      await tester.runAsync(() => covers.storeOriginal(dir, 'g1', oldPng));
      final game = core.Game(id: 'g1', title: 'Alpha', cover: 'g1.png');
      final repo = _ReloadingRepo(
        core.LoadedLibrary(library: core.Library(games: [game])),
      )..failSave = true;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      late BuildContext capturedContext;
      late WidgetRef capturedRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            dataDirProvider.overrideWithValue(dir),
            libraryRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                ref.watch(libraryProvider);
                capturedContext = context;
                capturedRef = ref;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.runAsync(() async {
        await storeCoverBytes(capturedContext, capturedRef, game, newJpg, 'file');
      });

      expect(File(p.join(dir.coversOriginal.path, 'g1.png')).existsSync(), isTrue);
      expect(File(p.join(dir.coversOriginal.path, 'g1.jpg')).existsSync(), isFalse);
    });
  });

  group('M7, AGY-6, AGY-9, L1 & L2 fixes', () {
    test('splitArgs preserves unquoted Windows backslashes', () {
      expect(
        splitArgs(r'--dir C:\Games\VN --flag', windows: true),
        ['--dir', r'C:\Games\VN', '--flag'],
      );
      expect(
        splitArgs(r'--dir "C:\Games\My VN"', windows: true),
        ['--dir', r'C:\Games\My VN'],
      );
    });

    test('scanImportFolder and countImportGames ignore symlink aliases/cycles', () async {
      if (Platform.isWindows) return;
      final temp = Directory.systemTemp.createTempSync('tsumige_sym_import_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final gameDir = Directory(p.join(temp.path, 'GameA'))..createSync();
      File(p.join(gameDir.path, 'game.exe')).writeAsBytesSync([1, 2, 3]);
      Link(p.join(temp.path, 'GameA_alias')).createSync(gameDir.path);
      Link(p.join(temp.path, 'loop')).createSync(temp.path);

      const linux = HostPlatform(HostOs.linux);
      final scanned = await scanImportFolder(temp.path, linux);
      expect(scanned, hasLength(1));
      expect(await countImportGames(temp.path, linux), 1);
    });

    test('unclosed inline tag inside [spoiler] never leaks spoiler text', () {
      final nodes = parseVndbMarkup('[spoiler]He [i]dies[/spoiler]');
      expect(nodes, hasLength(1));
      expect(nodes.single, isA<SpoilerNode>());
      expect(vndbPlainText('[spoiler]He [i]dies[/spoiler]'), 'He [i]dies');
    });

    testWidgets('nested spoiler inside hidden spoiler reveals outer on tap',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: VndbMarkupText(
              text: '[spoiler][spoiler]deep secret[/spoiler][/spoiler]',
            ),
          ),
        ),
      );
      await tester.tap(find.byType(VndbMarkupText));
      await tester.pump();
      final rich = tester.widget<Text>(find.byType(Text)).textSpan! as TextSpan;
      // After tapping, outer spoiler is revealed (no longer painted solid onSurface).
      TextSpan? leaf(InlineSpan span) {
        if (span is TextSpan && span.text == 'deep secret') return span;
        if (span is TextSpan && span.children != null) {
          for (final child in span.children!) {
            final found = leaf(child);
            if (found != null) return found;
          }
        }
        return null;
      }
      expect(leaf(rich)?.style?.backgroundColor, isNotNull);
      // Second tap reveals inner spoiler.
      await tester.tap(find.byType(VndbMarkupText));
      await tester.pump();
      final rich2 = tester.widget<Text>(find.byType(Text)).textSpan! as TextSpan;
      expect(leaf(rich2)?.style?.backgroundColor, isNull);
    });

    test('migrateLegacyDataDir succeeds on retry when .migrating contains a symlink', () async {
      if (Platform.isWindows) return;
      final temp = Directory.systemTemp.createTempSync('tsumige_mig_link_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final dataHome = p.join(temp.path, 'data');
      final legacy = Directory(p.join(dataHome, 'vnl'))
        ..createSync(recursive: true);
      File(p.join(legacy.path, 'library.json')).writeAsStringSync('{}');
      Link(p.join(legacy.path, 'link')).createSync(p.join(legacy.path, 'library.json'));
      // Simulate interrupted prior copy leaving symlink inside .migrating.
      final env = {'XDG_DATA_HOME': dataHome};
      final targetDir = DataDir.resolve(env);
      final migrating = Directory('${targetDir.root}.migrating')
        ..createSync(recursive: true);
      Link(p.join(migrating.path, 'link')).createSync(p.join(legacy.path, 'library.json'));

      await migrateLegacyDataDir(
        env,
        rename: (_, _) => throw const FileSystemException('EXDEV'),
      );
      expect(File(p.join(targetDir.root, 'library.json')).existsSync(), isTrue);
      expect(Link(p.join(targetDir.root, 'link')).existsSync(), isTrue);
    });
  });
}
