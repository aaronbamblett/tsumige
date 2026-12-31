// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/phone_host.dart';
import 'package:tsumige/src/core/phone_link.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/remote_play/remote_play_controller.dart';
import 'package:tsumige/src/features/remote_play/remote_play_library.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

class _FakeHost implements RemotePlayHost {
  _FakeHost(this.events);

  final List<String> events;
  bool supported = true;
  bool installed = true;
  bool running = false;
  String? address = '192.168.1.20';
  Completer<void>? gateInstall;
  bool cancelInstallCalled = false;
  Object? failInstall;
  Object? failStart;
  int installCalls = 0;
  int startCalls = 0;
  Duration? lastReadyTimeout;
  String? lastScript;
  List<PhoneDevice> devices = [];
  bool hangStopSoon = false;

  @override
  bool get isSupported => supported;

  @override
  bool get isInstalled => installed;

  @override
  Future<void> install({void Function(int, int)? onProgress}) async {
    installCalls++;
    onProgress?.call(24, 48);
    final gate = gateInstall;
    if (gate != null) await gate.future;
    if (cancelInstallCalled) {
      throw const PhoneHostException('Sunshine install was cancelled.');
    }
    final failure = failInstall;
    if (failure != null) throw failure;
    installed = true;
  }

  @override
  void cancelInstall() {
    cancelInstallCalled = true;
  }

  @override
  Future<void> start(
    String screenScript, {
    Duration readyTimeout = PhoneHost.defaultReadyTimeout,
  }) async {
    events.add('host-start');
    startCalls++;
    lastScript = screenScript;
    lastReadyTimeout = readyTimeout;
    final failure = failStart;
    if (failure != null) throw failure;
    running = true;
  }

  @override
  Future<void> stop() async {
    events.add('host-stop');
    running = false;
  }

  @override
  Future<void> stopSoon() async {
    events.add('host-stop-soon');
    if (hangStopSoon) await Completer<void>().future;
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
}

class _FakeLink implements RemotePlayLink {
  _FakeLink(this.events);

  final List<String> events;
  bool running = false;
  String? boundAddress;
  Object? failStart;

  final _paired = StreamController<PhoneDevice>.broadcast();

  @override
  bool get isRunning => running;

  @override
  Future<void> start(String address) async {
    events.add('link-start');
    final failure = failStart;
    if (failure != null) throw failure;
    running = true;
    boundAddress = address;
  }

  @override
  Future<void> stop() async {
    events.add('link-stop');
    running = false;
  }

  @override
  Stream<PhoneDevice> get paired => _paired.stream;

  @override
  PairingCode newPairingCode() => throw UnimplementedError();

  @override
  void cancelPairingCode() {}

  @override
  Future<void> removePhone(String id) async {
    events.add('link-unpair:$id');
  }

  void dispose() {
    _paired.close();
  }
}

Future<ProviderContainer> _container({
  required _FakeHost host,
  required _FakeLink link,
  Map<String, Object>? prefs,
  String? phoneGameId,
}) async {
  SharedPreferences.setMockInitialValues(prefs ?? {});
  final shared = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(shared),
      remotePlayHostProvider.overrideWithValue(host),
      remotePlayLinkProvider.overrideWithValue(link),
      phoneScriptLoaderProvider.overrideWithValue(() async => '#!/bin/sh'),
      remotePlayPhoneGameIdProvider.overrideWithValue(phoneGameId),
    ],
  );
  addTearDown(() {
    link.dispose();
    container.dispose();
  });
  return container;
}

RemotePlayController _controller(ProviderContainer container) =>
    container.read(remotePlayControllerProvider.notifier);

void main() {
  test('switch on downloads, starts Sunshine, then the link', () async {
    final events = <String>[];
    final host = _FakeHost(events)..installed = false;
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    host.gateInstall = Completer<void>();
    final enabling = controller.enable();
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.downloading,
    );
    expect(
      container.read(remotePlayControllerProvider).progress,
      closeTo(0.5, 0.001),
    );
    host.gateInstall!.complete();
    await enabling;

    final state = container.read(remotePlayControllerProvider);
    expect(state.phase, RemotePlayPhase.on);
    expect(state.offline, isFalse);
    expect(host.installCalls, 1);
    expect(host.startCalls, 1);
    expect(host.lastScript, '#!/bin/sh');
    expect(link.boundAddress, '192.168.1.20');
    expect(container.read(remotePlayEnabledProvider), isTrue);
    expect(container.read(remotePlayEverStartedProvider), isTrue);
  });

  test('switch on skips the download when Sunshine is installed', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);

    await _controller(container).enable();

    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.on,
    );
    expect(host.installCalls, 0);
    expect(host.startCalls, 1);
    expect(link.boundAddress, '192.168.1.20');
  });

  test('first start waits two minutes, later starts do not', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    expect(host.lastReadyTimeout, const Duration(minutes: 2));
    await controller.disable();
    await controller.enable();
    expect(host.lastReadyTimeout, PhoneHost.defaultReadyTimeout);
  });

  test('switch off stops the link before Sunshine', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    events.clear();
    await controller.disable();

    expect(events, ['link-stop', 'host-stop']);
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.off,
    );
    expect(container.read(remotePlayEnabledProvider), isFalse);
  });

  test('cancel during the download leaves the switch off', () async {
    final events = <String>[];
    final host = _FakeHost(events)..installed = false;
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    host.gateInstall = Completer<void>();
    final enabling = controller.enable();
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.downloading,
    );
    await controller.cancelDownload();
    host.gateInstall!.complete();
    await enabling;

    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.off,
    );
    expect(host.startCalls, 0);
    expect(container.read(remotePlayEnabledProvider), isFalse);
  });

  test('failure shows the engine message and retry starts again', () async {
    final events = <String>[];
    final host = _FakeHost(events)
      ..failStart = const PhoneHostException('Could not start Sunshine.');
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    var state = container.read(remotePlayControllerProvider);
    expect(state.phase, RemotePlayPhase.failed);
    expect(state.message, 'Could not start Sunshine.');

    host.failStart = null;
    await controller.retry();
    state = container.read(remotePlayControllerProvider);
    expect(state.phase, RemotePlayPhase.on);
    expect(state.message, isNull);
  });

  test('a leftover Sunshine from a crash is stopped first', () async {
    final events = <String>[];
    final host = _FakeHost(events)..running = true;
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);

    await _controller(container).enable();

    expect(events, containsAllInOrder(['host-stop', 'host-start']));
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.on,
    );
  });

  test('address change restarts both on the new address', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    expect(link.boundAddress, '192.168.1.20');
    host.address = '192.168.1.31';
    await controller.recheckAddress();

    expect(link.boundAddress, '192.168.1.31');
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.on,
    );
  });

  test('no restart while a phone game is playing', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(
      host: host,
      link: link,
      phoneGameId: 'g1',
    );
    final controller = _controller(container);

    await controller.enable();
    final starts = host.startCalls;
    host.address = '192.168.1.99';
    await controller.recheckAddress();

    expect(host.startCalls, starts);
    expect(link.boundAddress, '192.168.1.20');
  });

  test('no network stays on and says so', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    host.address = null;
    await controller.recheckAddress();

    final state = container.read(remotePlayControllerProvider);
    expect(state.phase, RemotePlayPhase.on);
    expect(state.offline, isTrue);
    expect(state.message, isNotNull);
    expect(link.isRunning, isTrue);
  });

  test('quit stops the link and hands the stop to systemd', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    events.clear();
    final stopwatch = Stopwatch()..start();
    await controller.shutdown();
    stopwatch.stop();

    expect(events, containsAllInOrder(['link-stop', 'host-stop-soon']));
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('shutdown does not wait for systemd', () async {
    final events = <String>[];
    final host = _FakeHost(events)..hangStopSoon = true;
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    await controller.shutdown();
  });

  test('app start does nothing when the feature was never on', () async {
    final events = <String>[];
    final host = _FakeHost(events)..installed = false;
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);

    await _controller(container).startup();

    expect(host.installCalls, 0);
    expect(host.startCalls, 0);
    expect(link.boundAddress, isNull);
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.off,
    );
  });

  test('app start resumes when the switch was left on', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(
      host: host,
      link: link,
      prefs: {'remotePlay.enabled': true},
    );

    await _controller(container).startup();

    expect(host.startCalls, 1);
    expect(link.boundAddress, '192.168.1.20');
    expect(
      container.read(remotePlayControllerProvider).phase,
      RemotePlayPhase.on,
    );
  });

  test('a paired phone refreshes the list', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);

    await _controller(container).enable();
    expect(
      container.read(remotePlayControllerProvider).phones,
      isEmpty,
    );
    host.devices = [const PhoneDevice(id: 'p1', name: 'Pixel')];
    link._paired.add(const PhoneDevice(id: 'p1', name: 'Pixel'));
    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(remotePlayControllerProvider).phones.map((d) => d.id),
      ['p1'],
    );
  });
}
