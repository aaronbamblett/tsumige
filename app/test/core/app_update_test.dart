// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/app_update.dart';
import 'package:tsumige/src/core/launch/game_runner.dart';
import 'package:tsumige/src/features/library/domain/running_games.dart';
import 'package:tsumige/src/features/settings/presentation/sections/about_section.dart';
import 'package:tsumige/src/features/settings/presentation/sections/app_update_dialog.dart';
import 'package:tsumige/src/utils/desktop/app_instance.dart';
import 'package:tsumige/src/utils/prefs/app_prefs.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

String _sha256Digest(List<int> bytes) => 'sha256:${sha256.convert(bytes)}';

void main() {
  group('parseLatestRelease', () {
    final validDigest = _sha256Digest([1, 2, 3]);

    test('returns update info when remote tag is newer', () {
      final info = parseLatestRelease(
        {
          'tag_name': 'v0.2.0',
          'html_url': 'https://github.com/aaronbamblett/tsumige/releases/tag/v0.2.0',
          'assets': [
            {
              'name': 'Tsumige-v0.2.0-x86_64.AppImage',
              'browser_download_url': 'https://example.com/app.AppImage',
              'size': 3,
              'digest': validDigest,
            },
            {
              'name': 'Tsumige-v0.2.0-windows-x64.zip',
              'browser_download_url': 'https://example.com/win.zip',
              'size': 3,
              'digest': validDigest,
            },
          ],
        },
        currentVersion: '0.1.1',
        isWindows: false,
        isLinux64: true,
      );
      expect(info, isNotNull);
      expect(info!.version, Version(0, 2, 0));
      expect(info.asset?.downloadUrl, 'https://example.com/app.AppImage');
    });

    test('picks Windows zip on Windows and skips assets without valid digest', () {
      final info = parseLatestRelease(
        {
          'tag_name': 'v1.0.0',
          'assets': [
            {
              'name': 'Tsumige-v1.0.0-windows-x64.zip',
              'browser_download_url': 'https://example.com/bad.zip',
              'size': 10,
              'digest': 'md5:abc',
            },
            {
              'name': 'Tsumige-v1.0.0-windows-x64.zip',
              'browser_download_url': 'https://example.com/good.zip',
              'size': 10,
              'digest': validDigest,
            },
          ],
        },
        currentVersion: '0.9.9',
        isWindows: true,
        isLinux64: false,
      );
      expect(info!.asset?.downloadUrl, 'https://example.com/good.zip');
    });

    test('returns null when remote is equal or older', () {
      expect(
        parseLatestRelease(
          {'tag_name': 'v0.1.1', 'assets': const []},
          currentVersion: '0.1.1',
        ),
        isNull,
      );
      expect(
        parseLatestRelease(
          {'tag_name': 'v0.1.0', 'assets': const []},
          currentVersion: '0.1.1',
        ),
        isNull,
      );
    });
  });

  group('AppUpdateDownloadTask & pending cache', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('tsumige_update_dl_');
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('downloads, verifies sha256, writes sidecar and prunes stale cache', () async {
      final payload = Uint8List.fromList(utf8.encode('hello-tsumige-update'));
      final digest = _sha256Digest(payload);
      final client = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        );
      });
      final task = AppUpdateDownloadTask(client: client);
      var lastReceived = 0;
      final file = await task.download(
        url: Uri.parse('https://example.com/update.bin'),
        version: '0.2.0',
        expectedSize: payload.length,
        expectedDigest: digest,
        dir: temp,
        onProgress: (r, t) => lastReceived = r,
      );
      expect(lastReceived, payload.length);
      expect(file.readAsBytesSync(), payload);

      final asset = AppUpdateAsset(
        downloadUrl: 'https://example.com/update.bin',
        size: payload.length,
        digest: digest,
      );
      final reused = await verifiedPendingUpdate(
        version: '0.2.0',
        asset: asset,
        dir: temp,
      );
      expect(reused?.path, file.path);

      await pruneStaleAppUpdate('0.2.0', dir: temp);
      expect(temp.existsSync(), isFalse);
    });

    test('rejects http URLs and digest mismatches', () async {
      final task = AppUpdateDownloadTask(
        client: MockClient.streaming(
          (_, _) async => http.StreamedResponse(Stream.value([1, 2, 3]), 200),
        ),
      );
      await expectLater(
        task.download(
          url: Uri.parse('http://example.com/update.bin'),
          version: '0.2.0',
          expectedSize: 3,
          expectedDigest: _sha256Digest([1, 2, 3]),
          dir: temp,
          onProgress: (_, _) {},
        ),
        throwsStateError,
      );

      final badDigestTask = AppUpdateDownloadTask(
        client: MockClient.streaming(
          (_, _) async => http.StreamedResponse(Stream.value([1, 2, 3]), 200),
        ),
      );
      await expectLater(
        badDigestTask.download(
          url: Uri.parse('https://example.com/update.bin'),
          version: '0.2.0',
          expectedSize: 3,
          expectedDigest: _sha256Digest([9, 9, 9]),
          dir: temp,
          onProgress: (_, _) {},
        ),
        throwsStateError,
      );
    });
  });

  group('Windows staging & Linux AppImage swap', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('tsumige_update_stage_');
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('stageWindowsUpdate extracts valid zip and writes manifest', () async {
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('tsumige.exe', utf8.encode('EXE')))
        ..addFile(ArchiveFile.bytes('data/app.txt', utf8.encode('DATA')));
      final zipBytes = ZipEncoder().encode(archive);
      final zipFile = File(p.join(temp.path, 'update.zip'))
        ..writeAsBytesSync(zipBytes);
      final installDir = Directory(p.join(temp.path, 'install'))..createSync();

      final staged = await stageWindowsUpdate(
        zipFile,
        installDir,
        _sha256Digest(zipBytes),
      );
      expect(staged, isNotNull);
      final manifest = File(p.join(staged!.path, 'manifest.txt'));
      expect(manifest.existsSync(), isTrue);
      final text = manifest.readAsStringSync();
      expect(text, contains('tsumige.exe'));
      expect(text, contains(r'data\app.txt'));
      expect(text, contains('end 2'));
    });

    test('stageWindowsUpdate rejects zip-slip entries', () async {
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('../escape.exe', utf8.encode('BAD')));
      final zipBytes = ZipEncoder().encode(archive);
      final zipFile = File(p.join(temp.path, 'bad.zip'))
        ..writeAsBytesSync(zipBytes);
      final installDir = Directory(p.join(temp.path, 'install'))..createSync();

      final staged = await stageWindowsUpdate(
        zipFile,
        installDir,
        _sha256Digest(zipBytes),
      );
      expect(staged, isNull);
    });

    test('installLinuxAppImageUpdate verifies ELF header and replaces atomically', () async {
      final elfBytes = Uint8List.fromList([0x7F, 0x45, 0x4C, 0x46, 1, 2, 3, 4]);
      final downloaded = File(p.join(temp.path, 'new.AppImage'))
        ..writeAsBytesSync(elfBytes);
      final target = File(p.join(temp.path, 'Tsumige.AppImage'))
        ..writeAsBytesSync([0x7F, 0x45, 0x4C, 0x46, 0]);

      final ok = await installLinuxAppImageUpdate(
        downloaded,
        target,
        _sha256Digest(elfBytes),
      );
      expect(ok, isTrue);
      expect(target.readAsBytesSync(), elfBytes);

      final notElf = File(p.join(temp.path, 'not-elf.AppImage'))
        ..writeAsBytesSync(utf8.encode('plain text'));
      final bad = await installLinuxAppImageUpdate(
        notElf,
        target,
        _sha256Digest(utf8.encode('plain text')),
      );
      expect(bad, isFalse);
    });

    test('linuxAppImageFile returns null inside Flatpak and relaunch env strips APPDIR', () async {
      expect(
        await linuxAppImageFile(
          environment: {
            'FLATPAK_ID': 'app.tsumige.Tsumige',
            'APPIMAGE': '/tmp/foo.AppImage',
            'APPDIR': '/tmp/mount',
          },
        ),
        isNull,
      );
      final cleaned = linuxAppImageRelaunchEnvironment({
        'APPIMAGE': '/opt/Tsumige.AppImage',
        'APPDIR': '/tmp/.mount_Tsumi',
        'LD_LIBRARY_PATH': '/tmp/.mount_Tsumi/usr/lib:/usr/local/lib',
        'PATH': '/tmp/.mount_Tsumi/usr/bin:/usr/bin',
        'HOME': '/home/user',
      });
      expect(cleaned.containsKey('APPIMAGE'), isFalse);
      expect(cleaned.containsKey('APPDIR'), isFalse);
      expect(cleaned['LD_LIBRARY_PATH'], '/usr/local/lib');
      expect(cleaned['PATH'], '/usr/bin');
      expect(cleaned['HOME'], '/home/user');
    });
  });

  group('AboutSection update UI', () {
    testWidgets('toggle persists preference and Check for updates opens dialog',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final update = AppUpdateInfo(
        version: Version(0, 9, 0),
        releaseUrl: 'https://github.com/aaronbamblett/tsumige/releases/tag/v0.9.0',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appUpdateCheckerProvider.overrideWithValue(() async => update),
            inAppSelfUpdateProvider.overrideWith((ref) async => false),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: AboutSection())),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Check for updates on launch'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AboutSection)),
      );
      expect(container.read(checkForUpdatesOnLaunchProvider), isFalse);

      await tester.tap(find.text('Check for updates'));
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.text('Tsumige v0.9.0 is available.'), findsOneWidget);
    });
  });

  group('AppUpdateDialog self-update guard during play', () {
    late Directory temp;
    late File pendingFile;
    late AppUpdateInfo update;
    final windowCalls = <String>[];

    setUp(() {
      temp = Directory.systemTemp.createTempSync('tsumige_update_dialog_');
      final bytes = Uint8List.fromList([0x7F, 0x45, 0x4C, 0x46, 1, 2, 3]);
      pendingFile = File(p.join(temp.path, 'update.AppImage'))
        ..writeAsBytesSync(bytes);
      update = AppUpdateInfo(
        version: Version(0, 9, 0),
        asset: AppUpdateAsset(
          downloadUrl: 'https://example.com/Tsumige-v0.9.0-x86_64.AppImage',
          size: bytes.length,
          digest: _sha256Digest(bytes),
        ),
      );
      windowCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async {
          windowCalls.add(call.method);
          return true;
        },
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        null,
      );
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    Future<ProviderContainer> pumpUpdateDialog(
      WidgetTester tester, {
      Future<File?> Function()? appImageTarget,
      Future<bool> Function(File, File, String)? appImageReplacer,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inAppSelfUpdateProvider.overrideWith((ref) async => true),
            pendingAppUpdateFinderProvider.overrideWithValue(
              ({required version, required asset}) async => pendingFile,
            ),
            if (appImageTarget != null)
              appImageTargetForUpdateProvider.overrideWithValue(appImageTarget),
            if (appImageReplacer != null)
              appImageReplacerForUpdateProvider.overrideWithValue(
                  appImageReplacer),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      showAppUpdateDialog(context: context, update: update),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(
        tester.element(find.text('Update available')),
      );
    }

    testWidgets('blocks install with message while a game is running',
        (tester) async {
      final container = await pumpUpdateDialog(tester);
      container
          .read(runningGamesProvider.notifier)
          .setPhase('g1', LaunchPhase.running);
      await tester.pump();

      expect(
        find.text('Close the running game before updating.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Install and restart'));
      await tester.pump();

      expect(find.text('Install and restart'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(windowCalls, isEmpty);
      expect(pendingFile.existsSync(), isTrue);

      container.read(runningGamesProvider.notifier).remove('g1');
      await tester.pump();
      expect(
        find.text('Close the running game before updating.'),
        findsNothing,
      );
    });

    testWidgets('re-checks before replacing the AppImage', (tester) async {
      late ProviderContainer container;
      final replacerCalls = <String>[];
      await pumpUpdateDialog(
        tester,
        appImageTarget: () async {
          container.read(pendingPlayCountProvider.notifier).setCount(1);
          return File(p.join(temp.path, 'Tsumige.AppImage'));
        },
        appImageReplacer: (downloaded, target, digest) async {
          replacerCalls.add(target.path);
          return true;
        },
      );
      container = ProviderScope.containerOf(
        tester.element(find.text('Update available')),
      );
      await tester.tap(find.text('Install and restart'));
      await tester.pump();
      await tester.pump();

      expect(replacerCalls, isEmpty);
      expect(
        find.text('Close the running game before updating.'),
        findsOneWidget,
      );
      expect(find.text('Install and restart'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(windowCalls, isEmpty);
      expect(pendingFile.existsSync(), isTrue);
    });

    testWidgets('re-checks before relaunching after the replace',
        (tester) async {
      late ProviderContainer container;
      await pumpUpdateDialog(
        tester,
        appImageTarget: () async => File(p.join(temp.path, 'Tsumige.AppImage')),
        appImageReplacer: (downloaded, target, digest) async {
          container
              .read(runningGamesProvider.notifier)
              .setPhase('g1', LaunchPhase.running);
          return true;
        },
      );
      container = ProviderScope.containerOf(
        tester.element(find.text('Update available')),
      );
      await tester.tap(find.text('Install and restart'));
      await tester.pump();
      await tester.pump();

      expect(
        find.text('Close the running game before updating.'),
        findsOneWidget,
      );
      expect(find.text('Install and restart'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(windowCalls, isEmpty);
    });

    testWidgets('blocks install with message while a --play request is pending',
        (tester) async {
      final container = await pumpUpdateDialog(tester);
      container.read(pendingPlayCountProvider.notifier).setCount(1);
      await tester.pump();

      expect(
        find.text('Close the running game before updating.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Install and restart'));
      await tester.pump();

      expect(find.text('Install and restart'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(windowCalls, isEmpty);
      expect(pendingFile.existsSync(), isTrue);

      container.read(pendingPlayCountProvider.notifier).setCount(0);
      await tester.pump();
      expect(
        find.text('Close the running game before updating.'),
        findsNothing,
      );
    });
  });
}
