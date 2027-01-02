// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/core/phone_host.dart';
import 'package:tsumige/src/core/phone_link.dart';
import 'package:tsumige/src/features/library/domain/launch_actions.dart';
import 'package:tsumige/src/features/remote_play/remote_play_controller.dart';
import 'package:tsumige/src/utils/prefs/app_prefs.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

class _FakeHost implements PhoneHost {
  _FakeHost(this.events);

  final List<String> events;
  bool supported = true;
  bool installed = true;
  bool running = false;
  String? address = '192.168.1.20';
  bool oldAddressExists = true;
  Completer<void>? gateInstall;
  bool cancelInstallCalled = false;
  Object? failInstall;
  Object? failStart;
  Object? failCheck;
  int checkCalls = 0;
  void Function()? onStart;
  Completer<void>? gateStart;
  Completer<void>? _waitingStart;
  int installCalls = 0;
  int startCalls = 0;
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
  Future<void> checkScreen(String screenScript) async {
    checkCalls++;
    final failure = failCheck;
    if (failure != null) throw failure;
  }

  @override
  Future<void> start(String screenScript) async {
    events.add('host-start');
    startCalls++;
    lastScript = screenScript;
    onStart?.call();
    if (address == null) {
      throw const PhoneHostException('This PC is not connected to a network.');
    }
    final gate = _waitingStart = gateStart;
    gateStart = null;
    if (gate != null) await gate.future;
    _waitingStart = null;
    final failure = failStart;
    if (failure != null) throw failure;
    running = true;
  }

  @override
  Future<void> stop() async {
    events.add('host-stop');
    _abortStart();
  }

  void _abortStart() {
    _waitingStart?.completeError(
      const PhoneHostException('Sunshine was stopped.'),
    );
    _waitingStart = null;
    running = false;
  }

  @override
  Future<void> stopSoon() async {
    events.add('host-stop-soon');
    _abortStart();
    if (hangStopSoon) await Completer<void>().future;
  }

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<String?> lookupAddress() async => address;

  @override
  Future<bool> hasAddress(String address) async =>
      address == this.address || oldAddressExists;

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
  _FakeLink(this.events);

  final List<String> events;
  bool running = false;
  String? boundAddress;
  Object? failUnpair;

  final _paired = StreamController<PhoneDevice>.broadcast();

  @override
  bool get isRunning => running;

  @override
  Future<void> start(String address, {int port = PhoneLink.port}) async {
    events.add('link-start');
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
    final failure = failUnpair;
    if (failure != null) throw failure;
  }

  void dispose() {
    _paired.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLaunchActions implements LaunchActions {
  @override
  String? phoneGameId;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<ProviderContainer> _container({
  required _FakeHost host,
  required _FakeLink link,
  Map<String, Object>? prefs,
  _FakeLaunchActions? actions,
}) async {
  SharedPreferences.setMockInitialValues(prefs ?? {});
  final shared = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(shared),
      remotePlayHostProvider.overrideWithValue(host),
      remotePlayLinkProvider.overrideWithValue(link),
      phoneScriptLoaderProvider.overrideWithValue(() async => '#!/bin/sh'),
      launchActionsProvider.overrideWithValue(actions ?? _FakeLaunchActions()),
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

  test('a failed screen check shows its message and downloads nothing',
      () async {
    final events = <String>[];
    final host = _FakeHost(events)
      ..installed = false
      ..failCheck = const PhoneHostException(
        "Remote Play needs pactl, which isn't installed.",
      );
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);

    await _controller(container).enable();

    final state = container.read(remotePlayControllerProvider);
    expect(state.phase, RemotePlayPhase.failed);
    expect(state.message, "Remote Play needs pactl, which isn't installed.");
    expect(host.checkCalls, 1);
    expect(host.installCalls, 0);
    expect(host.startCalls, 0);
    expect(link.isRunning, isFalse);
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
    final actions = _FakeLaunchActions();
    final container = await _container(
      host: host,
      link: link,
      actions: actions,
    );
    final controller = _controller(container);

    await controller.enable();
    await controller.recheckAddress();
    actions.phoneGameId = 'g1';
    host.address = '192.168.1.99';
    await controller.recheckAddress();

    expect(host.startCalls, 1);
    expect(link.boundAddress, '192.168.1.20');

    actions.phoneGameId = null;
    await controller.recheckAddress();

    expect(host.startCalls, 2);
    expect(link.boundAddress, '192.168.1.99');
  });

  test('a phone game whose address is gone reconnects on the new one', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final actions = _FakeLaunchActions();
    final container = await _container(
      host: host,
      link: link,
      actions: actions,
    );
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    actions.phoneGameId = 'g1';
    host
      ..address = null
      ..oldAddressExists = false;
    await controller.recheckAddress();
    expect(state().offline, isTrue);
    expect(host.startCalls, 1);

    host.address = '192.168.1.99';
    await controller.recheckAddress();
    expect(state().offline, isFalse);
    expect(host.startCalls, 2);
    expect(link.boundAddress, '192.168.1.99');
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

  test('off while it is starting is off at once and stays off', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    host.gateStart = Completer<void>();
    final enabling = controller.enable();
    await pumpEventQueue();
    expect(state().phase, RemotePlayPhase.starting);
    expect(host.startCalls, 1);

    final disabling = controller.disable();
    expect(state().phase, RemotePlayPhase.off);
    await disabling;
    await enabling;

    expect(state().phase, RemotePlayPhase.off);
    expect(host.running, isFalse);
    expect(link.running, isFalse);
  });

  test('on, off, on in quick succession ends on', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    host.gateStart = Completer<void>();
    final first = controller.enable();
    await pumpEventQueue();
    final off = controller.disable();
    final second = controller.enable();
    await Future.wait([first, off, second]);

    expect(state().phase, RemotePlayPhase.on);
    expect(container.read(remotePlayEnabledProvider), isTrue);
    expect(host.running, isTrue);
    expect(link.running, isTrue);
  });

  test('off during an address change stays off', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    host.address = '192.168.1.31';
    host.gateStart = Completer<void>();
    final checking = controller.recheckAddress();
    await pumpEventQueue();
    expect(host.startCalls, 2);
    await controller.disable();
    await checking;

    expect(state().phase, RemotePlayPhase.off);
    expect(host.running, isFalse);
    expect(link.running, isFalse);
  });

  test('two checks at the same moment restart once', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.enable();
    host.address = '192.168.1.31';
    await Future.wait([
      controller.recheckAddress(),
      controller.recheckAddress(),
    ]);

    expect(host.startCalls, 2);
    expect(link.boundAddress, '192.168.1.31');
  });

  test('no network at app start comes up at the next check', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(
      host: host,
      link: link,
      prefs: {'remotePlay.enabled': true},
    );
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    host.address = null;
    await controller.startup();
    expect(state().phase, RemotePlayPhase.on);
    expect(state().offline, isTrue);

    host.address = '192.168.1.20';
    await controller.recheckAddress();
    expect(state().phase, RemotePlayPhase.on);
    expect(state().offline, isFalse);
    expect(link.boundAddress, '192.168.1.20');
  });

  test('no network at switch on comes up within seconds', () async {
    final events = <String>[];
    final host = _FakeHost(events)..address = null;
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    expect(state().offline, isTrue);

    host.address = '192.168.1.20';
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (state().offline && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(state().offline, isFalse);
    expect(state().phase, RemotePlayPhase.on);
    expect(link.boundAddress, '192.168.1.20');
  });

  test('address gone during a restart is offline, then comes up', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    host.address = '192.168.1.31';
    host.onStart = () => host.address = null;
    await controller.recheckAddress();
    expect(state().phase, RemotePlayPhase.on);
    expect(state().offline, isTrue);

    host
      ..address = '192.168.1.31'
      ..onStart = null;
    await controller.recheckAddress();
    expect(state().offline, isFalse);
    expect(link.boundAddress, '192.168.1.31');
  });

  test('a failed restart shows the message and is tried again', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    host.address = '192.168.1.31';
    host.failStart = const PhoneHostException('Could not start Sunshine.');
    await pumpEventQueue();
    final seen = <RemotePlayPhase>[];
    container.listen(
      remotePlayControllerProvider,
      (_, next) => seen.add(next.phase),
    );
    await controller.recheckAddress();
    expect(seen, [RemotePlayPhase.starting, RemotePlayPhase.failed]);
    expect(state().message, 'Could not start Sunshine.');

    host.failStart = null;
    await controller.recheckAddress();
    expect(state().phase, RemotePlayPhase.on);
    expect(state().message, isNull);
  });

  test('three failed checks in a row wait for Retry or a new address', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    Future<int> attempts() async {
      final before = host.startCalls;
      for (var i = 0; i < 5; i++) {
        await controller.recheckAddress();
      }
      return host.startCalls - before;
    }

    await controller.enable();
    host.failStart = const PhoneHostException('Could not start Sunshine.');
    host.address = '192.168.1.31';
    expect(await attempts(), 3);
    expect(
      container.read(remotePlayControllerProvider).message,
      'Could not start Sunshine.',
    );
    expect(await attempts(), 0);
    final beforeTenth = host.startCalls;
    await controller.recheckAddress();
    expect(host.startCalls - beforeTenth, 1);

    host.address = '192.168.1.32';
    expect(await attempts(), 3);

    await controller.retry();
    expect(await attempts(), 3);

    host.failStart = null;
    await controller.retry();
    host.running = false;
    host.failStart = const PhoneHostException('Could not start Sunshine.');
    expect(await attempts(), 3);
  });

  test('Sunshine that died is started again, also during a phone game', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final actions = _FakeLaunchActions();
    final container = await _container(
      host: host,
      link: link,
      actions: actions,
    );
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    actions.phoneGameId = 'g1';
    host.running = false;
    await controller.recheckAddress();

    expect(host.startCalls, 2);
    expect(state().phase, RemotePlayPhase.on);
  });

  test('any other exception ends as failed with a message', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    host.failStart = const FileSystemException('No space left on device');
    await controller.enable();

    expect(state().phase, RemotePlayPhase.failed);
    expect(state().message, 'Remote Play could not be started.');
  });

  test('a failed unpair shows the message', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.enable();
    link.failUnpair = const PhoneHostException(
      'The phone link could not save a phone.',
    );
    await controller.unpair('p1');

    expect(state().message, 'The phone link could not save a phone.');
  });

  test('quitting during a start stops Sunshine and starts nothing', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    host.gateStart = Completer<void>();
    final enabling = controller.enable();
    await pumpEventQueue();
    events.clear();
    await controller.shutdown();
    await enabling;

    expect(events, ['link-stop', 'host-stop-soon']);
    expect(host.running, isFalse);
  });

  test('quitting runs nothing when Remote Play never ran', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(host: host, link: link);
    final controller = _controller(container);

    await controller.startup();
    await controller.shutdown();

    expect(events, isEmpty);
  });

  test('Remote Play comes back when the window is opened before the quit', () async {
    final events = <String>[];
    final host = _FakeHost(events);
    final link = _FakeLink(events);
    final container = await _container(
      host: host,
      link: link,
      prefs: {'remotePlay.enabled': true},
    );
    final controller = _controller(container);
    RemotePlayState state() => container.read(remotePlayControllerProvider);

    await controller.startup();
    final quitting = controller.shutdown();
    await controller.startup();
    await quitting;

    expect(state().phase, RemotePlayPhase.on);
    expect(host.running, isTrue);
    expect(link.running, isTrue);
  });
}
