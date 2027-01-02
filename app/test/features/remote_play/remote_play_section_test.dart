// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/phone_host.dart';
import 'package:tsumige/src/core/phone_link.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/remote_play/presentation/remote_play_section.dart';
import 'package:tsumige/src/features/remote_play/remote_play_controller.dart';
import 'package:tsumige/src/features/remote_play/remote_play_qr.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

class _FakeHost implements PhoneHost {
  bool supported = true;
  bool installed = true;
  bool running = false;
  String? address = '192.168.1.20';
  Completer<void>? gateInstall;
  Completer<void>? gateStart;
  Object? failStart;
  int installCalls = 0;
  int startCalls = 0;
  List<PhoneDevice> devices = [];

  @override
  bool get isSupported => supported;

  @override
  bool get isInstalled => installed;

  @override
  Future<void> install({void Function(int, int)? onProgress}) async {
    installCalls++;
    onProgress?.call(1, 2);
    final gate = gateInstall;
    if (gate != null) await gate.future;
    installed = true;
  }

  @override
  void cancelInstall() {}

  @override
  Future<void> checkScreen(String screenScript) async {}

  @override
  Future<void> start(String screenScript) async {
    startCalls++;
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
  Future<List<PhoneDevice>> phones() async => List.of(devices);

  @override
  Future<void> removePhone(String id) async {
    devices.removeWhere((device) => device.id == id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLink implements PhoneLink {
  bool running = false;
  String? boundAddress;
  int newCodeCalls = 0;
  int cancelCalls = 0;
  final List<String> unpairs = [];
  Object? failRemove;
  PairingCode? Function(int call)? makeCode;

  final _paired = StreamController<PhoneDevice>.broadcast();

  @override
  bool get isRunning => running;

  @override
  Future<void> start(String address, {int port = PhoneLink.port}) async {
    running = true;
    boundAddress = address;
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  @override
  Stream<PhoneDevice> get paired => _paired.stream;

  @override
  PairingCode newPairingCode() {
    newCodeCalls++;
    final make = makeCode;
    if (make != null) {
      final code = make(newCodeCalls);
      if (code != null) return code;
    }
    throw const PhoneHostException('The phone link is not running.');
  }

  @override
  void cancelPairingCode() {
    cancelCalls++;
  }

  @override
  Future<void> removePhone(String id) async {
    final failure = failRemove;
    if (failure != null) throw failure;
    unpairs.add(id);
  }

  void dispose() {
    _paired.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PairingCode _code(String manual, {Duration lifetime = const Duration(minutes: 5)}) =>
    PairingCode(
      text: 'tsumige://pair?v=1&a=192.168.1.20&p=28070&c=hash&t=token',
      manual: manual,
      expiresAt: DateTime.now().toUtc().add(lifetime),
    );

Future<ProviderContainer> _pumpSection(
  WidgetTester tester, {
  required _FakeHost host,
  required _FakeLink link,
  Map<String, Object>? prefs,
}) async {
  SharedPreferences.setMockInitialValues(prefs ?? {});
  final shared = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(shared),
        remotePlayHostProvider.overrideWithValue(host),
        remotePlayLinkProvider.overrideWithValue(link),
        phoneScriptLoaderProvider.overrideWithValue(() async => '#!/bin/sh'),
      ],
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: SingleChildScrollView(child: RemotePlaySection())),
      ),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byType(RemotePlaySection)));
}

Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('off shows the note and the switch stays off', (tester) async {
    final host = _FakeHost();
    final link = _FakeLink();
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    expect(find.byKey(const Key('remote-play-note')), findsOneWidget);
    expect(find.byKey(const Key('remote-play-qr')), findsNothing);
    final switched = tester.widget<Switch>(find.byKey(const Key('remote-play-switch')));
    expect(switched.value, isFalse);
  });

  testWidgets('switch on shows downloading, cancel turns it back off', (
    tester,
  ) async {
    final host = _FakeHost()..installed = false;
    final link = _FakeLink();
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    host.gateInstall = Completer<void>();
    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-progress')));

    expect(find.textContaining('Downloading 50%'), findsOneWidget);
    await tester.tap(find.byKey(const Key('remote-play-cancel')));
    host.gateInstall!.complete();
    await _settle(tester);

    expect(find.byKey(const Key('remote-play-note')), findsOneWidget);
    final switched = tester.widget<Switch>(find.byKey(const Key('remote-play-switch')));
    expect(switched.value, isFalse);
  });

  testWidgets('on shows the code, expiry and QR', (tester) async {
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (_) => _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));

    expect(find.byKey(const Key('remote-play-code')), findsOneWidget);
    expect(find.text('K7QX 3MPD'), findsOneWidget);
    expect(find.byKey(const Key('remote-play-expiry')), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'Expires in \d:\d\d')),
      findsOneWidget,
    );
    expect(link.newCodeCalls, 1);
  });

  testWidgets('the code is renewed when it expires', (tester) async {
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (call) => call == 1
        ? _code('AAAA 1111', lifetime: const Duration(seconds: -1))
        : _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.text('AAAA 1111'));
    await tester.pump(const Duration(seconds: 2));
    await _pumpUntil(tester, find.text('K7QX 3MPD'));

    expect(link.newCodeCalls, greaterThanOrEqualTo(2));
  });

  testWidgets('a renewed code repaints the QR', (tester) async {
    final firstText =
        'tsumige://pair?v=1&a=192.168.1.20&p=28070&c=${'A' * 43}&t=${'B' * 43}';
    final secondText =
        'tsumige://pair?v=1&a=192.168.1.20&p=28070&c=${'C' * 43}&t=${'D' * 43}';
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (call) => call == 1
        ? PairingCode(
            text: firstText,
            manual: 'AAAA 1111',
            expiresAt: DateTime.now()
                .toUtc()
                .subtract(const Duration(seconds: 1)),
          )
        : PairingCode(
            text: secondText,
            manual: 'BBBB 2222',
            expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
          );
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));
    RemotePlayQrPainter currentQr() => tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byKey(const Key('remote-play-qr')),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter as RemotePlayQrPainter;
    final before = currentQr();
    await tester.pump(const Duration(seconds: 2));
    await _pumpUntil(tester, find.text('BBBB 2222'));

    final after = currentQr();
    expect(after.image.moduleCount, before.image.moduleCount);
    expect(after.shouldRepaint(before), isTrue);
  });

  testWidgets('the code is cancelled when the page closes', (tester) async {
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (_) => _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(link.cancelCalls, 1);
  });

  testWidgets('hidden cancels the code and resumed requests a new one', (
    tester,
  ) async {
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (_) => _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));
    final codes = link.newCodeCalls;
    expect(codes, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();

    expect(link.cancelCalls, 1);
    expect(link.newCodeCalls, codes);
    expect(find.byKey(const Key('remote-play-qr')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(link.newCodeCalls, codes);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));

    expect(link.newCodeCalls, greaterThan(codes));
  });

  testWidgets('a paired phone appears and unpair asks first', (tester) async {
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (_) => _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));
    expect(find.byKey(const Key('remote-play-devices')), findsNothing);

    host.devices = [const PhoneDevice(id: 'p1', name: 'Pixel 9 Pro')];
    link._paired.add(const PhoneDevice(id: 'p1', name: 'Pixel 9 Pro'));
    await _pumpUntil(tester, find.text('Pixel 9 Pro'));

    await tester.tap(find.byKey(const Key('remote-play-unpair-p1')));
    await _settle(tester);
    expect(find.text('Unpair Pixel 9 Pro?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(link.unpairs, isEmpty);

    await tester.tap(find.byKey(const Key('remote-play-unpair-p1')));
    await _settle(tester);
    await tester.tap(find.text('Unpair').last);
    await tester.pump();
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));

    expect(link.unpairs, ['p1']);
  });

  testWidgets('failed shows the message with retry', (tester) async {
    final host = _FakeHost()
      ..failStart = const PhoneHostException('Could not start Sunshine.');
    final link = _FakeLink();
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-retry')));

    expect(find.text('Could not start Sunshine.'), findsOneWidget);
    host.failStart = null;
    link.makeCode = (_) => _code('K7QX 3MPD');
    await tester.tap(find.byKey(const Key('remote-play-retry')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));

    expect(find.byKey(const Key('remote-play-message')), findsNothing);
  });

  testWidgets('offline shows neither code', (tester) async {
    final host = _FakeHost()..address = null;
    final link = _FakeLink();
    link.makeCode = (_) => _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-offline')));

    expect(find.byKey(const Key('remote-play-qr')), findsNothing);
    expect(find.byKey(const Key('remote-play-code')), findsNothing);
  });

  testWidgets('a failed unpair shows the message', (tester) async {
    final host = _FakeHost();
    final link = _FakeLink();
    link.makeCode = (_) => _code('K7QX 3MPD');
    addTearDown(link.dispose);
    await _pumpSection(tester, host: host, link: link);

    await tester.tap(find.byKey(const Key('remote-play-switch')));
    await _pumpUntil(tester, find.byKey(const Key('remote-play-qr')));
    host.devices = [const PhoneDevice(id: 'p1', name: 'Pixel 9 Pro')];
    link._paired.add(const PhoneDevice(id: 'p1', name: 'Pixel 9 Pro'));
    await _pumpUntil(tester, find.text('Pixel 9 Pro'));

    link.failRemove = const PhoneHostException('Could not unpair.');
    await tester.tap(find.byKey(const Key('remote-play-unpair-p1')));
    await _settle(tester);
    await tester.tap(find.text('Unpair').last);
    await _pumpUntil(tester, find.text('Could not unpair.'));

    expect(find.byKey(const Key('remote-play-unpair-message')), findsOneWidget);
    expect(find.text('Pixel 9 Pro'), findsOneWidget);
  });
}
