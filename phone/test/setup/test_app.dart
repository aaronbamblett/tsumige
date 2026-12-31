// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_phone/src/link/link_error.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/link/paired_pc.dart';
import 'package:tsumige_phone/src/setup/scan_screen.dart';
import 'package:tsumige_phone/src/setup/setup_routes.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

/// QR text in our own format, pointing at a private address.
String testQrText({String address = '192.168.1.2'}) {
  String hash(int seed) => base64Url
      .encode(List.generate(32, (i) => (seed + i) % 256))
      .replaceAll('=', '');
  return 'tsumige://pair?v=1&a=$address&p=48170&c=${hash(1)}&t=${hash(9)}';
}

/// Camera picture with no camera: answers permission, replays one scan on tap.
///
/// The screen drives [camera] the same way for the real view and this
/// stand-in, so [onPause] and [onResume] prove what the real screen does.
/// [resumeGate] holds the resume call open; [throwOnResume] fails it.
QrViewBuilder fakeQrView({
  bool granted = true,
  String? scanText,
  Color color = const Color(0xFF000000),
  VoidCallback? onInit,
  VoidCallback? onPause,
  VoidCallback? onResume,
  Completer<void>? resumeGate,
  bool throwOnResume = false,
}) => (onScan, onPermission, [camera]) => _FakeQrView(
  onScan: onScan,
  onPermission: onPermission,
  camera: camera,
  granted: granted,
  scanText: scanText,
  color: color,
  onInit: onInit,
  onPause: onPause,
  onResume: onResume,
  resumeGate: resumeGate,
  throwOnResume: throwOnResume,
);

class _FakeQrView extends StatefulWidget {
  const _FakeQrView({
    required this.onScan,
    required this.onPermission,
    required this.camera,
    required this.granted,
    required this.scanText,
    required this.color,
    required this.onInit,
    required this.onPause,
    required this.onResume,
    required this.resumeGate,
    required this.throwOnResume,
  });

  final ValueChanged<String> onScan;
  final ValueChanged<bool> onPermission;
  final ScanCamera? camera;
  final bool granted;
  final String? scanText;
  final Color color;
  final VoidCallback? onInit;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final Completer<void>? resumeGate;
  final bool throwOnResume;

  @override
  State<_FakeQrView> createState() => _FakeQrViewState();
}

class _FakeQrViewState extends State<_FakeQrView> {
  @override
  void initState() {
    super.initState();
    widget.onInit?.call();
    widget.camera?.pauseView = () async {
      widget.onPause?.call();
    };
    widget.camera?.resumeView = () async {
      widget.onResume?.call();
      final gate = widget.resumeGate;
      if (gate != null) {
        await gate.future;
      }
      if (widget.throwOnResume) {
        throw StateError('fake resume failed');
      }
    };
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.onPermission(widget.granted),
    );
  }

  @override
  void dispose() {
    widget.camera?.pauseView = null;
    widget.camera?.resumeView = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scanText = widget.scanText;
    return Container(
      color: widget.color,
      alignment: Alignment.center,
      child: scanText == null
          ? const SizedBox.expand()
          : GestureDetector(
              key: const ValueKey('fake-qr-tap'),
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onScan(scanText),
              child: const SizedBox.expand(),
            ),
    );
  }
}

PairedPc testPairedPc({String pcName = 'My PC'}) => PairedPc(
  phoneId: 'phone-id',
  secret: 'secret',
  certificateDer: Uint8List.fromList(List.generate(32, (i) => i)),
  address: '192.168.1.2',
  port: 48170,
  pcName: pcName,
  streamHttpPort: 8080,
  streamHttpsPort: 8443,
  streamApp: 'Desktop',
);

LinkEnvironment testEnvironment() => LinkEnvironment(
  filesDir: Directory.systemTemp.createTempSync('setup-test-files'),
  cacheDir: Directory.systemTemp.createTempSync('setup-test-cache'),
  deviceName: 'Test Phone',
  certificatePem: 'test-certificate',
  discover: () async => <String>[],
);

class FakePairing extends PairedPcNotifier {
  FakePairing({PairedPc? initial}) : _current = initial;

  PairedPc? _current;
  Future<PairedPc> Function()? pairBehavior;
  int pairCalls = 0;
  int forgetCalls = 0;

  @override
  PairedPc? build() => _current;

  @override
  Future<void> pairWithText(
    String text,
    String name,
    String certificatePem,
  ) => _pair();

  @override
  Future<void> pairWithCode(
    String code,
    String name,
    String certificatePem,
  ) => _pair();

  Future<void> _pair() async {
    pairCalls++;
    final behavior = pairBehavior;
    if (behavior == null) {
      throw const LinkFailed();
    }
    _current = await behavior();
    state = _current;
  }

  @override
  Future<void> forget() async {
    forgetCalls++;
    _current = null;
    state = null;
  }
}

class FakeLibrary extends LibraryNotifier {
  FakeLibrary(this.fixed);

  final LibraryState fixed;

  void update(LibraryState value) {
    state = value;
  }

  @override
  LibraryState build() => fixed;
}

ThemeData testTheme() => buildAppTheme(
  theme: kDefaultAppTheme,
  brightness: Brightness.dark,
  customSeed: const Color(0xFF7C7BFF),
);

/// Setup routes plus a stub library at `/`, redirecting without navigation.
Widget testApp({
  required List<Override> overrides,
  String initialLocation = SetupPaths.setup,
}) => _TestApp(overrides: overrides, initialLocation: initialLocation);

class _TestApp extends StatefulWidget {
  const _TestApp({required this.overrides, required this.initialLocation});

  final List<Override> overrides;
  final String initialLocation;

  @override
  State<_TestApp> createState() => _TestAppState();
}

class _TestAppState extends State<_TestApp> {
  late final ProviderContainer _container = ProviderContainer(
    overrides: [
      linkEnvironmentProvider.overrideWithValue(testEnvironment()),
      ...widget.overrides,
    ],
  );
  late final SetupRefreshListenable _refresh = SetupRefreshListenable(
    _container,
  );
  late final GoRouter _router = GoRouter(
    initialLocation: widget.initialLocation,
    redirect: setupRedirect,
    refreshListenable: _refresh,
    routes: [
      ...setupRoutes(),
      GoRoute(
        path: '/',
        builder: (context, state) => const Scaffold(
          body: Center(child: Text('Library')),
        ),
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    _refresh.dispose();
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UncontrolledProviderScope(
      container: _container,
      child: MaterialApp.router(
        theme: testTheme(),
        debugShowCheckedModeBanner: false,
        routerConfig: _router,
      ),
    );
  }
}
