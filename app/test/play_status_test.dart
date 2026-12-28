// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/covers.dart' as covers;
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/model.dart';
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/store.dart';
import 'package:tsumige/src/core/vndb.dart' as vndb;
import 'package:tsumige/src/features/library/data/library_repository.dart'
    hide Library;
import 'package:tsumige/src/features/library/domain/cover_source.dart';
import 'package:tsumige/src/features/library/domain/installed_state.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/library/domain/selection.dart';
import 'package:tsumige/src/features/library/domain/steam_library.dart';
import 'package:tsumige/src/features/library/presentation/library_screen.dart';
import 'package:tsumige/src/features/library/presentation/widgets/game_cover_tile.dart';
import 'package:tsumige/src/features/library/presentation/widgets/game_menu.dart';
import 'package:tsumige/src/features/library/presentation/widgets/library_toolbar.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';
import 'package:uuid/uuid.dart';

class _MemRepo implements LibraryRepository {
  _MemRepo(this.library);

  final Library library;

  @override
  Future<LoadedLibrary> load() async => LoadedLibrary(library: library);

  @override
  Future<void> save(LoadedLibrary loaded) async {}

  @override
  Future<vndb.VndbRefreshReport> refreshVndbData(LoadedLibrary loaded) async =>
      const vndb.VndbRefreshReport();

  @override
  Future<covers.ThumbReport> ensureThumbnails(Library library) async =>
      covers.ThumbReport();
}

Future<ProviderContainer> _pumpLibrary(
  WidgetTester tester,
  Library library, {
  Map<String, InstalledState> installedStates = const {},
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
    const MethodChannel('window_manager'),
    (call) async => false,
  );
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
  });
  final temp = Directory.systemTemp.createTempSync('tsumige_play_status_');
  addTearDown(() => temp.deleteSync(recursive: true));
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        dataDirProvider.overrideWithValue(DataDir(temp.path)),
        libraryRepositoryProvider.overrideWithValue(_MemRepo(library)),
        coverExistsProvider.overrideWithValue((_) => false),
        umuRunPathProvider.overrideWithValue('/usr/bin/umu-run'),
        installedStateScannerProvider.overrideWithValue(
          (_, _, _) async => installedStates,
        ),
      ],
      child: const MaterialApp(home: LibraryScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(LibraryScreen)));
}

void main() {
  group('Slice 1: play_status model and schema v2', () {
    test('play_status round-trips through save and reload as schema v2', () async {
      final temp = Directory.systemTemp.createTempSync('tsumige_v2_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final dir = DataDir(temp.path);
      final g1 = Game(
        id: const Uuid().v4(),
        title: 'The Shell Part I',
        playStatus: PlayStatus.finished,
      );
      final g2 = Game(id: const Uuid().v4(), title: 'Unstarted');
      await saveLibrary(dir, LoadedLibrary(library: Library(games: [g1, g2])));

      final raw = jsonDecode(await dir.libraryJson.readAsString()) as Map;
      expect(raw['schema_version'], 2);

      final loaded = await loadLibrary(dir);
      expect(loaded.library.schemaVersion, 2);
      expect(loaded.library.games[0].playStatus, PlayStatus.finished);
      expect(loaded.library.games[1].playStatus, isNull);
    });

    test('v1 library loads unchanged and unknown play_status reads as none', () async {
      final temp = Directory.systemTemp.createTempSync('tsumige_v1_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final dir = DataDir(temp.path);
      final id = const Uuid().v4();
      await dir.libraryJson.writeAsString(jsonEncode({
        'schema_version': 1,
        'games': [
          {'id': id, 'title': 'Legacy VN', 'play_status': 'wishlist'},
        ],
      }));
      final loaded = await loadLibrary(dir);
      expect(loaded.library.schemaVersion, 1);
      expect(loaded.library.games.single.playStatus, isNull);

      loaded.library.games.single.playStatus = PlayStatus.playing;
      await saveLibrary(dir, loaded);
      final raw = jsonDecode(await dir.libraryJson.readAsString()) as Map;
      expect(raw['schema_version'], 2);
      final reloaded = await loadLibrary(dir);
      expect(reloaded.library.games.single.playStatus, PlayStatus.playing);
    });
  });

  group('Slice 2: tri-state installed detection', () {
    const linux = HostPlatform(HostOs.linux);

    test('Steam detection: installed, not installed, incomplete, unreadable and no-root', () async {
      final installed = Game(
        id: 's1',
        title: 'Installed Steam',
        launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 100),
      );
      final missing = Game(
        id: 's2',
        title: 'Removed Steam',
        launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 200),
      );
      final updating = Game(
        id: 's3',
        title: 'Updating Steam',
        launch: LaunchOverrides(mode: LaunchMode.steam, steamAppId: 300),
      );
      final noId = Game(
        id: 's4',
        title: 'No Steam Id',
        launch: LaunchOverrides(mode: LaunchMode.steam),
      );

      var scanCalls = 0;
      final clean = await computeInstalledStates(
        games: [installed, missing, updating, noId],
        platform: linux,
        scanSteam: () async {
          scanCalls++;
          return const SteamLibraryScan(
            hadRoots: true,
            installedAppIds: {100},
            incompleteAppIds: {300},
            unreadableLibraries: 0,
            games: [],
          );
        },
        checkPathType: (_) async => FileSystemEntityType.notFound,
      );
      expect(scanCalls, 1);
      expect(clean['s1'], InstalledState.installed);
      expect(clean['s2'], InstalledState.notInstalled);
      expect(clean['s3'], InstalledState.unknown);
      expect(clean['s4'], InstalledState.unknown);

      // Unreadable secondary library makes missing games unknown (not false notInstalled).
      final unreadable = await computeInstalledStates(
        games: [installed, missing],
        platform: linux,
        scanSteam: () async => const SteamLibraryScan(
          hadRoots: true,
          installedAppIds: {100},
          incompleteAppIds: {},
          unreadableLibraries: 1,
          games: [],
        ),
        checkPathType: (_) async => FileSystemEntityType.notFound,
      );
      expect(unreadable['s1'], InstalledState.installed);
      expect(unreadable['s2'], InstalledState.unknown);

      // No Steam root makes Steam games unknown.
      final noRoots = await computeInstalledStates(
        games: [missing],
        platform: linux,
        scanSteam: () async => const SteamLibraryScan(
          hadRoots: false,
          installedAppIds: {},
          incompleteAppIds: {},
          unreadableLibraries: 0,
          games: [],
        ),
        checkPathType: (_) async => FileSystemEntityType.notFound,
      );
      expect(noRoots['s2'], InstalledState.unknown);
    });

    test('non-Steam detection: tilde expansion, .app dir, foreign paths, timeout', () async {
      final present = Game(
        id: 'n1',
        launch: LaunchOverrides(mode: LaunchMode.native, executable: '~/Games/a.sh'),
      );
      final absent = Game(
        id: 'n2',
        launch: LaunchOverrides(mode: LaunchMode.proton, executable: '/games/gone.exe'),
      );
      final macApp = Game(
        id: 'n3',
        launch: LaunchOverrides(mode: LaunchMode.native, executable: '/Applications/VN.app'),
      );
      final foreign = Game(
        id: 'n4',
        launch: LaunchOverrides(mode: LaunchMode.proton, executable: r'C:\Games\vn.exe'),
      );
      final relative = Game(
        id: 'n5',
        launch: LaunchOverrides(mode: LaunchMode.native, executable: 'bin/game'),
      );
      final slow = Game(
        id: 'n6',
        launch: LaunchOverrides(mode: LaunchMode.native, executable: '/mnt/nas/slow.exe'),
      );

      final states = await computeInstalledStates(
        games: [present, absent, macApp, foreign, relative, slow],
        platform: linux,
        env: const {'HOME': '/home/aaron'},
        pathTimeout: const Duration(milliseconds: 30),
        scanSteam: () async => throw StateError('should not scan Steam'),
        checkPathType: (path) async {
          if (path == '/home/aaron/Games/a.sh') return FileSystemEntityType.file;
          if (path == '/Applications/VN.app') return FileSystemEntityType.directory;
          if (path == '/mnt/nas/slow.exe') {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            return FileSystemEntityType.file;
          }
          return FileSystemEntityType.notFound;
        },
      );
      expect(states['n1'], InstalledState.installed);
      expect(states['n2'], InstalledState.notInstalled);
      expect(states['n3'], InstalledState.installed);
      expect(states['n4'], InstalledState.unknown);
      expect(states['n5'], InstalledState.unknown);
      expect(states['n6'], InstalledState.unknown);
    });

    test('scanSteamLibraries reports unreadable listed library folders', () async {
      final scan = await scanSteamLibraries(
        linux,
        env: const {'HOME': '/home/aaron'},
        dirExists: (path) =>
            path == '/home/aaron/.local/share/Steam' ||
            path == '/home/aaron/.local/share/Steam/steamapps',
        resolvePath: (path) => path,
        readFile: (path) {
          if (path.endsWith('libraryfolders.vdf')) {
            return '"libraryfolders"\n{\n"0"\n{"path" "/home/aaron/.local/share/Steam"}\n"1"\n{"path" "/run/media/sd/SteamLibrary"}\n}';
          }
          return null;
        },
        listDir: (_) => const [],
      );
      expect(scan.hadRoots, isTrue);
      expect(scan.unreadableLibraries, 1);
    });

    test('InstalledStates provider debounces non-forced refresh by 10 seconds', () async {
      var now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      var calls = 0;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          libraryRepositoryProvider.overrideWithValue(
            _MemRepo(Library(games: [Game(id: 'g1', title: 'One')])),
          ),
          installedStateClockProvider.overrideWithValue(() => now),
          installedStateScannerProvider.overrideWithValue((games, _, _) async {
            calls++;
            return {'g1': InstalledState.notInstalled};
          }),
        ],
      );
      addTearDown(container.dispose);

      await container.read(libraryProvider.future);
      container.read(installedStatesProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);

      now = now.add(const Duration(seconds: 5));
      await container.read(installedStatesProvider.notifier).refresh();
      expect(calls, 1);

      now = now.add(const Duration(seconds: 6));
      await container.read(installedStatesProvider.notifier).refresh();
      expect(calls, 2);
    });
  });

  group('Slice 3 & 4: menus, filters, chips and display', () {
    testWidgets('right-click tile opens menu without changing selection and sets status',
        (tester) async {
      final game = Game(
        id: 'g1',
        title: 'The Shell Part I',
        launch: LaunchOverrides(mode: LaunchMode.native, executable: '/gone'),
      );
      final container = await _pumpLibrary(
        tester,
        Library(games: [game]),
        installedStates: const {'g1': InstalledState.notInstalled},
      );

      // Not installed label shows on the tile.
      expect(find.text('Not installed'), findsOneWidget);

      // Right-click opens menu without selecting or opening pane.
      final center = tester.getCenter(find.byType(GameCoverTile));
      await tester.tapAt(center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      expect(container.read(selectedGameIdProvider), isNull);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Add to Favourites'), findsOneWidget);
      expect(find.text('Edit…'), findsOneWidget);
      expect(find.text('Change art…'), findsOneWidget);
      expect(find.text('Set status'), findsOneWidget);
      expect(find.text('Remove from library…'), findsOneWidget);

      // Set status → Finished.
      await tester.tap(find.text('Set status'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finished'));
      await tester.pumpAndSettle();
      expect(game.playStatus, PlayStatus.finished);

      // Open detail pane: shows Status fact and Not installed next to clickable Play.
      await tester.tap(find.byType(GameCoverTile));
      await tester.pumpAndSettle();
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('Finished'), findsOneWidget);
      expect(find.text('Not installed'), findsNWidgets(2));

      // Remove dialog shows the updated warning body.
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from library…'));
      await tester.pumpAndSettle();
      expect(find.text(removeGameConfirmationBody), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('group tile right-click labels member in Remove and shows Not installed only when all are missing',
        (tester) async {
      final ep1 = Game(id: 'ep1', title: 'Part I');
      final ep2 = Game(id: 'ep2', title: 'Part II');
      final group = GameGroup(
        id: 'grp1',
        name: 'The Shell',
        memberIds: ['ep1', 'ep2'],
        lastPickedId: 'ep2',
      );
      await _pumpLibrary(
        tester,
        Library(games: [ep1, ep2], groups: [group]),
        installedStates: const {
          'ep1': InstalledState.installed,
          'ep2': InstalledState.notInstalled,
        },
      );
      // Only one member is not installed → group tile does NOT show Not installed.
      expect(find.text('Not installed'), findsNothing);

      final center = tester.getCenter(find.byType(GameCoverTile));
      await tester.tapAt(center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('Remove Part II from library…'), findsOneWidget);
      expect(find.text('Rename group…'), findsOneWidget);
      expect(find.text('Ungroup'), findsOneWidget);
    });

    testWidgets('Installed and Status filters filter grid, show chips, count badge and Clear all',
        (tester) async {
      final g1 = Game(id: 'g1', title: 'Alpha', playStatus: PlayStatus.finished);
      final g2 = Game(id: 'g2', title: 'Beta', playStatus: PlayStatus.playing);
      final g3 = Game(id: 'g3', title: 'Gamma');
      await _pumpLibrary(
        tester,
        Library(games: [g1, g2, g3]),
        installedStates: const {
          'g1': InstalledState.notInstalled,
          'g2': InstalledState.installed,
          'g3': InstalledState.unknown,
        },
      );

      // Open Filter panel.
      await tester.tap(find.byKey(const ValueKey('toolbar-filter')));
      await tester.pumpAndSettle();

      // Installed → Installed keeps Beta (installed) and Gamma (unknown), hides Alpha.
      await tester.tap(find.widgetWithText(ToolbarSegment, 'Installed'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Gamma'), findsOneWidget);

      // Status → None (include) leaves only Gamma, and chip reads "No status".
      await tester.tap(find.widgetWithText(InkWell, 'None'));
      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsNothing);
      expect(find.text('Gamma'), findsOneWidget);
      expect(find.text('No status'), findsOneWidget);

      // Close Filter panel, then Clear all resets both Installed and Status.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('active-filters-clear')));
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('Gamma'), findsOneWidget);
    });
  });
}
