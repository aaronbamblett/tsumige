// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/constants/app_theme.dart';
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/core/phone_host.dart';
import 'package:tsumige/src/core/phone_link.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/remote_play/presentation/remote_play_section.dart';
import 'package:tsumige/src/features/remote_play/remote_play_controller.dart';
import 'package:tsumige/src/features/remote_play/remote_play_qr.dart';
import 'package:tsumige/src/features/settings/presentation/settings_dialog.dart';
import 'package:tsumige/src/l10n/generated/app_localizations.dart';
import 'package:tsumige/src/utils/platform/platform_runtime.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';
import 'package:tsumige/src/utils/theme/app_theme_builder.dart';

final String _pairText =
    'tsumige://pair?v=1&a=192.168.1.20&p=48170&c=${'H' * 43}&t=${'T' * 43}';

class _FakeHost implements PhoneHost {
  bool installed = true;
  bool running = false;
  String? address = '192.168.1.20';
  Completer<void>? gateInstall;
  Completer<void>? gateStart;
  Object? failStart;
  void Function(int received, int total)? progress;

  @override
  bool get isSupported => true;

  @override
  bool get isInstalled => installed;

  @override
  Future<void> install({void Function(int, int)? onProgress}) async {
    final report = progress ?? onProgress;
    report?.call(64, 100);
    final gate = gateInstall;
    if (gate != null) await gate.future;
    installed = true;
  }

  @override
  void cancelInstall() {}

  @override
  Future<void> start(
    String screenScript, {
    Duration readyTimeout = PhoneHost.defaultReadyTimeout,
  }) async {
    final gate = gateStart;
    if (gate != null) await gate.future;
    final failure = failStart;
    if (failure != null) throw failure;
    running = true;
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  @override
  Future<void> stopSoon() async {
    running = false;
  }

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<String?> lookupAddress() async => address;

  @override
  Future<List<PhoneDevice>> phones() async => const [
    PhoneDevice(id: 'p1', name: 'Pixel 9 Pro'),
  ];

  @override
  Future<void> removePhone(String id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLink implements PhoneLink {
  bool running = false;
  PairingCode? Function()? makeCode;

  final _paired = StreamController<PhoneDevice>.broadcast();

  @override
  bool get isRunning => running;

  @override
  Future<void> start(String address, {int port = PhoneLink.port}) async {
    running = true;
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  @override
  Stream<PhoneDevice> get paired => _paired.stream;

  @override
  PairingCode newPairingCode() {
    final make = makeCode;
    if (make != null) {
      final code = make();
      if (code != null) return code;
    }
    throw const PhoneHostException('The phone link is not running.');
  }

  @override
  void cancelPairingCode() {}

  @override
  Future<void> removePhone(String id) async {}

  void dispose() {
    _paired.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _loadFont(String family, List<String> candidates) async {
  for (final path in candidates) {
    try {
      final file = File(path);
      if (!file.existsSync()) continue;
      final bytes = await file.readAsBytes();
      final loader = FontLoader(family);
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      return;
    } catch (_) {}
  }
}

String? _materialFont() {
  final candidates = <String>[];
  try {
    var dir = Directory(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 5; i++) {
      dir = dir.parent;
    }
    candidates.add(
      '${dir.path}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
  } catch (_) {}
  final home = Platform.environment['HOME'];
  if (home != null) {
    candidates.add(
      '$home/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    try {
      final versions = Directory('$home/fvm/versions');
      if (versions.existsSync()) {
        for (final entry in versions.listSync()) {
          if (entry is Directory) {
            candidates.add(
              '${entry.path}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            );
          }
        }
      }
    } catch (_) {}
  }
  candidates.add(
    '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  for (final candidate in candidates) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

String? _fluentFont() {
  final home = Platform.environment['HOME'];
  if (home == null) return null;
  final hosted = Directory('$home/.pub-cache/hosted/pub.dev');
  if (!hosted.existsSync()) return null;
  for (final entry in hosted.listSync()) {
    if (entry is Directory &&
        entry.path.contains('fluentui_system_icons-')) {
      final candidate =
          '${entry.path}/lib/fonts/FluentSystemIcons-Regular.ttf';
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return null;
}

Future<void> _loadRealFonts() async {
  final material = _materialFont();
  await _loadFont('MaterialIcons', [?material]);
  final fluent = _fluentFont();
  await _loadFont('FluentSystemIcons-Regular', [?fluent]);
  await _loadFont('packages/fluentui_system_icons/FluentSystemIcons-Regular', [
    ?fluent,
  ]);
  for (final name in [
    'Inter-Regular.ttf',
    'Inter-Medium.ttf',
    'Inter-SemiBold.ttf',
    'Inter-Bold.ttf',
  ]) {
    await _loadFont('Inter', ['assets/fonts/$name']);
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int rounds = 60,
}) async {
  for (var i = 0; i < rounds && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsWidgets);
}

Future<void> _shot(
  WidgetTester tester,
  GlobalKey key,
  String dir,
  String name,
) async {
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ImageByteFormat.png);
    return data!.buffer.asUint8List();
  });
  File('$dir/$name').writeAsBytesSync(bytes!, flush: true);
}

void main() {
  setUpAll(_loadRealFonts);

  testWidgets(
    'remote play settings shots',
    tags: ['remote-play-shot'],
    skip: Platform.environment['TSUMIGE_SHOTS'] == null,
    (tester) async {
    tester.view.physicalSize = const Size(2560, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final shotDir = '${Platform.environment['TSUMIGE_SHOTS']!}/built';
    Directory(shotDir).createSync(recursive: true);
    SettingsDialog.lastSection = SettingsSection.remotePlay;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final host = _FakeHost()..installed = false;
    final link = _FakeLink();
    addTearDown(link.dispose);
    link.makeCode = () => PairingCode(
      text: _pairText,
      manual: 'K7QX 3MPD',
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 4, seconds: 52)),
    );
    final shotKey = GlobalKey();
    final theme = buildAppTheme(
      theme: kDefaultAppTheme,
      brightness: Brightness.dark,
      customSeed: const Color(0xFF7C7BFF),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          remotePlayHostProvider.overrideWithValue(host),
          remotePlayLinkProvider.overrideWithValue(link),
          phoneScriptLoaderProvider.overrideWithValue(() async => '#!/bin/sh'),
          hostPlatformProvider.overrideWithValue(
            const HostPlatform(HostOs.linux),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: theme,
          home: RepaintBoundary(
            key: shotKey,
            child: const Scaffold(
              body: Center(
                child: SizedBox(
                  width: 960,
                  height: 720,
                  child: SettingsDialog(size: Size(960, 720)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, shotKey, shotDir, 'pc-off.png');

    host.gateInstall = Completer<void>();
    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-progress')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, shotKey, shotDir, 'pc-downloading.png');

    host.gateInstall!.complete();
    host.gateStart = Completer<void>();
    await _pumpUntil(tester, find.byKey(const Key('remote-play-starting')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, shotKey, shotDir, 'pc-starting.png');

    host.gateStart!.complete();
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, shotKey, shotDir, 'pc-on.png');

    final paint =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byKey(const Key('remote-play-qr')),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter as RemotePlayQrPainter;
    final rebuilt = remotePlayQrImage(_pairText);
    expect(paint.image.moduleCount, rebuilt.moduleCount);
    for (final spot in [
      (0, 0),
      (0, 6),
      (6, 0),
    ]) {
      expect(paint.image.isDark(spot.$1, spot.$2), isTrue);
      expect(rebuilt.isDark(spot.$1, spot.$2), isTrue);
    }
    debugPrint('QR text: $_pairText');

    final container = ProviderScope.containerOf(
      tester.element(find.byType(RemotePlaySection)),
    );
    await container.read(remotePlayControllerProvider.notifier).disable();
    host.failStart = const PhoneHostException('Could not start Sunshine.');
    host.gateStart = null;
    await tester.pump();
    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-retry')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, shotKey, shotDir, 'pc-failed.png');

    await container.read(remotePlayControllerProvider.notifier).disable();
    host.failStart = null;
    host.address = null;
    await tester.pump();
    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-offline')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, shotKey, shotDir, 'pc-offline.png');

    final bytes = <String, List<int>>{};
    for (final name in [
      'pc-off.png',
      'pc-downloading.png',
      'pc-starting.png',
      'pc-on.png',
      'pc-failed.png',
      'pc-offline.png',
    ]) {
      final file = File('$shotDir/$name');
      expect(file.existsSync(), isTrue, reason: name);
      bytes[name] = file.readAsBytesSync();
      expect(bytes[name], isNotEmpty, reason: name);
    }
    final seen = <String>{};
    for (final entry in bytes.entries) {
      final digest = entry.value.join(',');
      expect(seen, isNot(contains(digest)), reason: entry.key);
      seen.add(digest);
    }
    }
  );
}
