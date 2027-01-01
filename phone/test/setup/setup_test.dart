// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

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

List<Override> _unpaired(FakePairing pairing) => [
  _scanGranted(),
  pairedPcProvider.overrideWith(() => pairing),
  libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
];

/// Unpaired without the granted camera: for tests that answer permission.
List<Override> _unpairedNoCamera(FakePairing pairing) => [
  pairedPcProvider.overrideWith(() => pairing),
  libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
];

Future<void> _pump(
  WidgetTester tester, {
  required List<Override> overrides,
  String initialLocation = SetupPaths.setup,
}) async {
  await tester.pumpWidget(
    testApp(overrides: overrides, initialLocation: initialLocation),
  );
  await tester.pumpAndSettle();
}

Future<bool> _grantedCamera() async => true;

Future<void> _noopSettings() async {}

/// Camera already granted, so the scanner builds without asking.
Override _scanGranted() => scanCameraPermissionProvider.overrideWithValue(
  const ScanCameraPermission(
    requestCamera: _grantedCamera,
    cameraStatus: _grantedCamera,
    openSettings: _noopSettings,
  ),
);

void main() {
  testWidgets('setup shows the steps and opens the scanner', (tester) async {
    final pairing = FakePairing();
    await _pump(tester, overrides: _unpaired(pairing));

    expect(find.text('Tsumige'), findsOneWidget);
    expect(
      find.text('Stream games from your computer with Tsumige.'),
      findsOneWidget,
    );
    expect(find.text('Open Tsumige on your computer'), findsOneWidget);
    expect(find.text('Scan the QR code'), findsWidgets);
    expect(
      find.text('This phone is no longer paired with your computer.'),
      findsNothing,
    );

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);
    expect(find.text('Enter code manually'), findsOneWidget);
  });

  testWidgets('setup explains when the PC no longer knows this phone', (
    tester,
  ) async {
    final pairing = FakePairing(initial: testPairedPc());
    await _pump(
      tester,
      overrides: [
        pairedPcProvider.overrideWith(() => pairing),
        libraryProvider.overrideWith(
          () => FakeLibrary(const LibraryState(notPaired: true)),
        ),
        scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
      ],
    );

    expect(
      find.text('This phone is no longer paired with your computer.'),
      findsOneWidget,
    );
  });

  testWidgets('redirect sends unpaired phones and the unknown to setup', (
    tester,
  ) async {
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: _unpaired(pairing),
      initialLocation: '/',
    );
    expect(find.text('Scan QR code'), findsOneWidget);
  });

  testWidgets('redirect sends paired phones home', (tester) async {
    final pairing = FakePairing(initial: testPairedPc());
    await _pump(
      tester,
      overrides: [
        pairedPcProvider.overrideWith(() => pairing),
        libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
      ],
      initialLocation: SetupPaths.setup,
    );
    expect(find.text('Library'), findsOneWidget);
  });

  testWidgets('a foreign code is ignored, ours moves to connecting', (
    tester,
  ) async {
    final pairing = FakePairing();
    pairing.pairBehavior = () async => testPairedPc();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(scanText: testQrText()),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(pairing.pairCalls, 1);
  });

  testWidgets("codes that aren't ours are ignored without a message", (
    tester,
  ) async {
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(scanText: 'https://example.com/not-ours'),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pump();
    expect(find.text('Scan the QR code'), findsOneWidget);
    expect(find.byKey(const ValueKey('fake-qr-tap')), findsOneWidget);
    expect(pairing.pairCalls, 0);
  });

  testWidgets('refused camera explains, opens settings, offers the code', (
    tester,
  ) async {
    var settingsOpened = 0;
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: [
        ..._unpairedNoCamera(pairing),
        scanCameraPermissionProvider.overrideWithValue(
          ScanCameraPermission(
            requestCamera: () async => false,
            cameraStatus: () async => false,
            openSettings: () async {
              settingsOpened++;
            },
          ),
        ),
        scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
      ],
      initialLocation: SetupPaths.scan,
    );

    expect(find.textContaining('camera is needed'), findsOneWidget);
    await tester.tap(find.text('Open settings'));
    await tester.pump();
    expect(settingsOpened, 1);

    await tester.tap(find.text('Enter code manually'));
    await tester.pumpAndSettle();
    expect(find.text('Enter code manually', skipOffstage: false), findsWidgets);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('system back leaves the scanner', (tester) async {
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
      ],
    );

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);
  });

  testWidgets('the code field adds capitals and the space while typing', (
    tester,
  ) async {
    final pairing = FakePairing();
    final gate = Completer<PairedPc>();
    pairing.pairBehavior = () => gate.future;
    await _pump(
      tester,
      overrides: _unpaired(pairing),
      initialLocation: SetupPaths.code,
    );

    final connect = find.text('Connect');
    await tester.tap(connect, warnIfMissed: false);
    await tester.pump();
    expect(find.text('Connect'), findsOneWidget);
    expect(pairing.pairCalls, 0);

    await tester.enterText(find.byType(TextField), 'k7qx3mpd');
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'K7QX 3MPD',
    );

    await tester.tap(connect);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Connecting to your PC…'), findsOneWidget);
    expect(pairing.pairCalls, 1);

    gate.complete(testPairedPc());
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
  });

  final errorCases = <Object, String>{
    const LinkOffline(): "Your PC can't be reached.",
    const LinkFailed(): 'Pairing failed.',
  };
  for (final entry in errorCases.entries) {
    testWidgets('pairing error shows one line with Try again: ${entry.value}', (
      tester,
    ) async {
      final pairing = FakePairing();
      pairing.pairBehavior = () async => throw entry.key;
      await _pump(
        tester,
        overrides: _unpaired(pairing),
        initialLocation: SetupPaths.code,
      );

      await tester.enterText(find.byType(TextField), 'K7QX 3MPD');
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();

      expect(find.text(entry.value), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);

      pairing.pairBehavior = () async => testPairedPc();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsOneWidget);
      expect(pairing.pairCalls, 2);
    });
  }

  testWidgets('coming back to the scanner restarts the camera', (tester) async {
    var inits = 0;
    final pairing = FakePairing();
    pairing.pairBehavior = () async => throw const LinkFailed();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(scanText: testQrText(), onInit: () => inits++),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );
    expect(inits, 1);

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Pairing failed.'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(inits, 1);
    expect(find.text('Scan the QR code'), findsOneWidget);

    pairing.pairBehavior = () async => testPairedPc();
    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(pairing.pairCalls, 2);
  });

  testWidgets('accepting a scan pauses the camera, return resumes it', (
    tester,
  ) async {
    var pauses = 0;
    var resumes = 0;
    final pairing = FakePairing();
    pairing.pairBehavior = () async => throw const LinkFailed();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(
            scanText: testQrText(),
            onPause: () => pauses++,
            onResume: () => resumes++,
          ),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Pairing failed.'), findsOneWidget);
    expect(pauses, 1);
    expect(resumes, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);
    expect(resumes, 1);

    pairing.pairBehavior = () async => testPairedPc();
    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(pauses, 2);
    expect(pairing.pairCalls, 2);
  });

  testWidgets('the code page pauses the camera until back', (tester) async {
    var pauses = 0;
    var resumes = 0;
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(
            onPause: () => pauses++,
            onResume: () => resumes++,
          ),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );

    await tester.tap(find.text('Enter code manually'));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
    expect(pauses, 1);
    expect(resumes, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);
    expect(resumes, 1);
  });

  testWidgets('a resume failure still lets the next scan through', (
    tester,
  ) async {
    final pairing = FakePairing();
    pairing.pairBehavior = () async => throw const LinkFailed();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(scanText: testQrText(), throwOnResume: true),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Pairing failed.'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);

    pairing.pairBehavior = () async => testPairedPc();
    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(pairing.pairCalls, 2);
  });

  testWidgets('leaving mid-resume does not touch a dead screen', (
    tester,
  ) async {
    final resumeGate = Completer<void>();
    final pairing = FakePairing();
    pairing.pairBehavior = () async => throw const LinkFailed();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(scanText: testQrText(), resumeGate: resumeGate),
        ),
      ],
    );

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('Pairing failed.'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);

    resumeGate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);
  });

  testWidgets('the scanner waits for the permission answer', (tester) async {
    final requestGate = Completer<bool>();
    var requests = 0;
    final pairing = FakePairing();
    var built = 0;
    await tester.pumpWidget(
      testApp(
        overrides: [
          ..._unpairedNoCamera(pairing),
          scanCameraPermissionProvider.overrideWithValue(
            ScanCameraPermission(
              requestCamera: () async {
                requests++;
                return requestGate.future;
              },
              cameraStatus: () async => false,
              openSettings: () async {},
            ),
          ),
          scanQrViewBuilderProvider.overrideWithValue(
            fakeQrView(onInit: () => built++),
          ),
        ],
        initialLocation: SetupPaths.scan,
      ),
    );
    await tester.pump();

    expect(find.text('Enter code manually'), findsOneWidget);
    expect(find.textContaining('camera is needed'), findsNothing);
    expect(built, 0);

    requestGate.complete(false);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(built, 0);
    expect(find.textContaining('camera is needed'), findsOneWidget);
  });

  testWidgets('returning from settings rechecks without asking again', (
    tester,
  ) async {
    var requests = 0;
    var opens = 0;
    var grantedNow = false;
    final pairing = FakePairing();
    var built = 0;
    await _pump(
      tester,
      overrides: [
        ..._unpairedNoCamera(pairing),
        scanCameraPermissionProvider.overrideWithValue(
          ScanCameraPermission(
            requestCamera: () async {
              requests++;
              return grantedNow;
            },
            cameraStatus: () async => grantedNow,
            openSettings: () async {
              opens++;
            },
          ),
        ),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(onInit: () => built++),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );
    expect(requests, 1);
    expect(built, 0);
    expect(find.textContaining('camera is needed'), findsOneWidget);

    await tester.tap(find.text('Open settings'));
    await tester.pump();
    expect(opens, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(built, 0);
    expect(find.textContaining('camera is needed'), findsOneWidget);

    grantedNow = true;
    await tester.tap(find.text('Open settings'));
    await tester.pump();
    expect(opens, 2);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(built, 1);
    expect(find.text('Scan the QR code'), findsOneWidget);
  });

  testWidgets('the permission question waits for the settings visit', (
    tester,
  ) async {
    var requests = 0;
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: [
        ..._unpairedNoCamera(pairing),
        scanCameraPermissionProvider.overrideWithValue(
          ScanCameraPermission(
            requestCamera: () async {
              requests++;
              return false;
            },
            cameraStatus: () async => false,
            openSettings: () async {},
          ),
        ),
        scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
      ],
      initialLocation: SetupPaths.scan,
    );
    expect(find.textContaining('camera is needed'), findsOneWidget);
    expect(requests, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.textContaining('camera is needed'), findsOneWidget);
  });

  testWidgets('an expired code goes back for a new one', (tester) async {
    final pairing = FakePairing();
    pairing.pairBehavior = () async => throw const LinkCodeExpired();
    await _pump(
      tester,
      overrides: _unpaired(pairing),
      initialLocation: SetupPaths.code,
    );

    await tester.enterText(find.byType(TextField), 'K7QX 3MPD');
    await tester.pump();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('That code has expired.'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
    expect(pairing.pairCalls, 1);

    pairing.pairBehavior = () async => testPairedPc();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(pairing.pairCalls, 2);
  });

  testWidgets('an expired scan goes back to the scanner', (tester) async {
    final pairing = FakePairing();
    pairing.pairBehavior = () async => throw const LinkCodeExpired();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(
          fakeQrView(scanText: testQrText()),
        ),
      ],
      initialLocation: SetupPaths.scan,
    );

    await tester.tap(find.byKey(const ValueKey('fake-qr-tap')));
    await tester.pumpAndSettle();
    expect(find.text('That code has expired.'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);
    expect(pairing.pairCalls, 1);
  });

  testWidgets('unpairing opens setup by itself; pairing again leaves', (
    tester,
  ) async {
    final pairing = FakePairing(initial: testPairedPc());
    final library = FakeLibrary(const LibraryState());
    await _pump(
      tester,
      overrides: [
        pairedPcProvider.overrideWith(() => pairing),
        libraryProvider.overrideWith(() => library),
      ],
      initialLocation: '/',
    );
    expect(find.text('Library'), findsOneWidget);

    library.update(const LibraryState(notPaired: true));
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);

    pairing.pairBehavior = () async => testPairedPc();
    await pairing.pairWithText(testQrText(), 'Test Phone', 'test-certificate');
    library.update(const LibraryState());
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(
      find.text('This phone is no longer paired with your computer.'),
      findsNothing,
    );
  });

  testWidgets('system back leaves the code screen', (tester) async {
    final pairing = FakePairing();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
      ],
    );

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter code manually'));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);
  });

  testWidgets('settings show the PC, unpair asks first', (tester) async {
    final pairing = FakePairing(initial: testPairedPc(pcName: 'My PC'));
    Uri? opened;
    await _pump(
      tester,
      overrides: [
        pairedPcProvider.overrideWith(() => pairing),
        libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
        settingsPackageInfoProvider.overrideWithValue(
          () async => PackageInfo(
            appName: 'Tsumige',
            packageName: 'app.tsumige.phone',
            version: '0.1.0',
            buildNumber: '1',
          ),
        ),
        settingsLinkOpenerProvider.overrideWithValue((url) async {
          opened = url;
          return true;
        }),
      ],
      initialLocation: SetupPaths.settings,
    );

    expect(find.text('My PC'), findsOneWidget);
    expect(find.text('0.1.0'), findsOneWidget);

    await tester.tap(find.text('Source code'));
    await tester.pump();
    expect(opened.toString(), 'https://github.com/aaronbamblett/tsumige');

    await tester.tap(find.text('Unpair'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unpair from My PC?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(pairing.forgetCalls, 0);
    expect(find.text('My PC'), findsOneWidget);

    await tester.tap(find.text('Unpair'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unpair', skipOffstage: false).last);
    await tester.pumpAndSettle();
    expect(pairing.forgetCalls, 1);
    expect(find.text('Scan QR code'), findsOneWidget);
  });

  testWidgets('settings open the licences page', (tester) async {
    final pairing = FakePairing(initial: testPairedPc());
    await _pump(
      tester,
      overrides: [
        pairedPcProvider.overrideWith(() => pairing),
        libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
      ],
      initialLocation: SetupPaths.settings,
    );

    await tester.tap(find.text('Licences'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('states hold at a small size with large text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final pairing = FakePairing();
    pairing.pairBehavior = () async => testPairedPc();
    await _pump(
      tester,
      overrides: [
        ..._unpaired(pairing),
        scanQrViewBuilderProvider.overrideWithValue(fakeQrView()),
      ],
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    expect(find.text('Scan the QR code'), findsOneWidget);

    await tester.tap(find.text('Enter code manually'));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);
  });

  testWidgets('settings hold at a small size with large text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final pairing = FakePairing(initial: testPairedPc(pcName: 'My PC'));
    await _pump(
      tester,
      overrides: [
        pairedPcProvider.overrideWith(() => pairing),
        libraryProvider.overrideWith(() => FakeLibrary(const LibraryState())),
        settingsPackageInfoProvider.overrideWithValue(
          () async => PackageInfo(
            appName: 'Tsumige',
            packageName: 'app.tsumige.phone',
            version: '0.1.0',
            buildNumber: '1',
          ),
        ),
      ],
      initialLocation: SetupPaths.settings,
    );
    await tester.pumpAndSettle();

    expect(find.text('My PC'), findsOneWidget);
    expect(find.text('Source code'), findsOneWidget);
    expect(find.text('Licences'), findsOneWidget);
  });
}
