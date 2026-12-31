// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Shot capture for /var/tmp/tsumige-work/phone-ui/; run with TSUMIGE_SHOTS=1.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tsumige_phone/src/link/link_error.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/link/paired_pc.dart';
import 'package:tsumige_phone/src/setup/scan_permission.dart';
import 'package:tsumige_phone/src/setup/scan_screen.dart';
import 'package:tsumige_phone/src/setup/settings_screen.dart';
import 'package:tsumige_phone/src/setup/setup_routes.dart';

import 'test_app.dart';

bool get _shotsEnabled => Platform.environment['TSUMIGE_SHOTS'] == '1';

const _builtDir = '/var/tmp/tsumige-work/phone-ui/built';

Future<void> _capture(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary =
        find.byKey(const ValueKey('shot')).evaluate().single.renderObject
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(_builtDir);
    await dir.create(recursive: true);
    await File('${dir.path}/$name.png').writeAsBytes(
      bytes!.buffer.asUint8List(),
    );
  });
}

Future<void> _pumpShot(
  WidgetTester tester, {
  required List<Override> overrides,
  required String initialLocation,
}) async {
  tester.view.physicalSize = const Size(824, 1830);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(const SizedBox());
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage(
        'assets/icon/tsumige_mark.png',
        package: 'tsumige_shared',
      ),
      tester.element(find.byType(SizedBox)),
    );
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: testApp(
        overrides: overrides,
        initialLocation: initialLocation,
      ),
    ),
  );
}

List<Override> _unpaired(FakePairing pairing) => [
  pairedPcProvider.overrideWith(() => pairing),
  libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
];

Future<bool> _shotGranted() async => true;

Future<bool> _shotDenied() async => false;

Future<void> _shotNoop() async {}

Future<PackageInfo> _testPackageInfo() async => PackageInfo(
  appName: 'Tsumige',
  packageName: 'app.tsumige.phone',
  version: '0.1.0',
  buildNumber: '1',
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final manifest = await rootBundle.loadStructuredData<List<dynamic>>(
      'FontManifest.json',
      (json) async => jsonDecode(json) as List<dynamic>,
    );
    for (final entry in manifest) {
      final family = entry as Map<String, dynamic>;
      final loader = FontLoader(family['family'] as String);
      for (final font in family['fonts'] as List<dynamic>) {
        loader.addFont(rootBundle.load((font as Map)['asset'] as String));
      }
      await loader.load();
    }
  });

  testWidgets(
    'setup',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      await _pumpShot(
        tester,
        overrides: _unpaired(FakePairing()),
        initialLocation: SetupPaths.setup,
      );
      expect(find.text('Scan QR code'), findsOneWidget);
      await _capture(tester, 'setup');
    },
  );

  testWidgets(
    'setup-not-paired',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      final pairing = FakePairing(initial: testPairedPc());
      await _pumpShot(
        tester,
        overrides: [
          pairedPcProvider.overrideWith(() => pairing),
          libraryProvider.overrideWith(
            () => FakeLibrary(const LibraryState(notPaired: true)),
          ),
        ],
        initialLocation: SetupPaths.setup,
      );
      expect(
        find.text('This phone is no longer paired with your computer.'),
        findsOneWidget,
      );
      await _capture(tester, 'setup-not-paired');
    },
  );

  testWidgets(
    'scan',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      await _pumpShot(
        tester,
        overrides: [
          ..._unpaired(FakePairing()),
          scanCameraPermissionProvider.overrideWithValue(
            const ScanCameraPermission(
              requestCamera: _shotGranted,
              cameraStatus: _shotGranted,
              openSettings: _shotNoop,
            ),
          ),
          scanQrViewBuilderProvider.overrideWithValue(
            fakeQrView(
              scanText: testQrText(),
              color: const Color(0xFFD6D2EA),
            ),
          ),
        ],
        initialLocation: SetupPaths.scan,
      );
      await tester.pumpAndSettle();
      expect(find.text('Scan the QR code'), findsOneWidget);
      await _capture(tester, 'scan');
    },
  );

  testWidgets(
    'scan-no-camera',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      await _pumpShot(
        tester,
        overrides: [
          ..._unpaired(FakePairing()),
          scanCameraPermissionProvider.overrideWithValue(
            const ScanCameraPermission(
              requestCamera: _shotDenied,
              cameraStatus: _shotDenied,
              openSettings: _shotNoop,
            ),
          ),
          scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
        ],
        initialLocation: SetupPaths.scan,
      );
      await tester.pump();
      expect(find.textContaining('camera is needed'), findsOneWidget);
      await _capture(tester, 'scan-no-camera');
    },
  );

  testWidgets(
    'code',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      final pairing = FakePairing();
      pairing.pairBehavior = () async => testPairedPc();
      await _pumpShot(
        tester,
        overrides: _unpaired(pairing),
        initialLocation: SetupPaths.code,
      );
      await tester.enterText(find.byType(TextField), 'k7qx3mpd');
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'K7QX 3MPD',
      );
      await _capture(tester, 'code');
    },
  );

  testWidgets(
    'connecting',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      final pairing = FakePairing();
      pairing.pairBehavior = () => Completer<PairedPc>().future;
      await _pumpShot(
        tester,
        overrides: _unpaired(pairing),
        initialLocation: SetupPaths.code,
      );
      await tester.enterText(find.byType(TextField), 'K7QX 3MPD');
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Connecting to your PC…'), findsOneWidget);
      await tester.runAsync(() async {
        final boundary =
            find.byKey(const ValueKey('shot')).evaluate().single.renderObject
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory(_builtDir);
        await dir.create(recursive: true);
        await File('${dir.path}/connecting.png').writeAsBytes(
          bytes!.buffer.asUint8List(),
        );
      });
    },
  );

  testWidgets(
    'code-expired',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      final pairing = FakePairing();
      pairing.pairBehavior = () async => throw const LinkCodeExpired();
      await _pumpShot(
        tester,
        overrides: _unpaired(pairing),
        initialLocation: SetupPaths.code,
      );
      await tester.enterText(find.byType(TextField), 'K7QX 3MPD');
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('That code has expired.'), findsOneWidget);
      await _capture(tester, 'code-expired');
    },
  );

  testWidgets(
    'settings',
    tags: const ['shots'],
    skip: !_shotsEnabled,
    (tester) async {
      final pairing = FakePairing(initial: testPairedPc(pcName: 'My PC'));
      await _pumpShot(
        tester,
        overrides: [
          pairedPcProvider.overrideWith(() => pairing),
          libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
          settingsPackageInfoProvider.overrideWithValue(_testPackageInfo),
        ],
        initialLocation: SetupPaths.settings,
      );
      expect(find.text('My PC'), findsOneWidget);
      await _capture(tester, 'settings');
    },
  );
}
