// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../core/phone_host.dart';
import '../../core/phone_link.dart';
import '../../utils/platform/platform_runtime.dart';
import '../../utils/prefs/app_prefs.dart';
import '../library/data/library_repository.dart';
import '../library/domain/launch_actions.dart';
import 'remote_play_library.dart';

final remotePlayHostProvider = Provider<PhoneHost>(
  (ref) => PhoneHost(
    dir: ref.watch(dataDirProvider),
    platform: ref.watch(hostPlatformProvider),
  ),
);

final remotePlayLinkProvider = Provider<PhoneLink>(
  (ref) => PhoneLink(
    dir: ref.watch(dataDirProvider),
    library: ref.watch(appPhoneLibraryProvider),
    phones: AppPhonePhones(ref.watch(remotePlayHostProvider)),
    pcName: () => Platform.localHostname,
  ),
);

enum RemotePlayPhase { off, downloading, starting, on, failed }

class RemotePlayState {
  const RemotePlayState({
    required this.phase,
    this.progress,
    this.message,
    this.offline = false,
    this.phones = const [],
  });

  final RemotePlayPhase phase;
  final double? progress;
  final String? message;
  final bool offline;
  final List<PhoneDevice> phones;

  RemotePlayState copyWith({
    RemotePlayPhase? phase,
    double? Function()? progress,
    String? Function()? message,
    bool? offline,
    List<PhoneDevice>? phones,
  }) => RemotePlayState(
    phase: phase ?? this.phase,
    progress: progress == null ? this.progress : progress(),
    message: message == null ? this.message : message(),
    offline: offline ?? this.offline,
    phones: phones ?? this.phones,
  );
}

final remotePlayControllerProvider =
    NotifierProvider<RemotePlayController, RemotePlayState>(
      RemotePlayController.new,
    );

class RemotePlayController extends Notifier<RemotePlayState> {
  /// New at each switch-on, null while off. Work of an older session ends.
  Object? _session;

  /// The one connect or check in progress.
  Future<void>? _work;

  Timer? _checkTimer;
  StreamSubscription<PhoneDevice>? _pairedSub;
  bool _everRan = false;
  String? _address;
  String? _checkedAddress;
  int _failedChecks = 0;

  static const _initialFailedChecks = 3;

  PhoneHost get _host => ref.read(remotePlayHostProvider);

  PhoneLink get _link => ref.read(remotePlayLinkProvider);

  @override
  RemotePlayState build() {
    ref.onDispose(() {
      _session = null;
      _checkTimer?.cancel();
      _pairedSub?.cancel();
    });
    return const RemotePlayState(phase: RemotePlayPhase.off);
  }

  Future<void> startup() async {
    if (ref.read(remotePlayEnabledProvider)) await _begin();
  }

  Future<void> enable() async {
    ref.read(remotePlayEnabledProvider.notifier).set(true);
    await _begin();
  }

  Future<void> retry() => enable();

  Future<void> disable() async {
    ref.read(remotePlayEnabledProvider.notifier).set(false);
    state = const RemotePlayState(phase: RemotePlayPhase.off);
    _end();
    await _stopBoth();
  }

  Future<void> cancelDownload() => disable();

  Future<void> shutdown() async {
    if (!_everRan) return;
    _end();
    try {
      await Future.wait<void>([_link.stop(), _host.stopSoon()])
          .timeout(const Duration(seconds: 1));
    } catch (_) {}
  }

  Future<void> pokeAfterPhonePlay() async {
    try {
      await _host.pokeAfterPhonePlay();
    } catch (_) {}
  }

  Future<void> unpair(String id) async {
    try {
      await _link.removePhone(id);
      if (!state.offline) state = state.copyWith(message: () => null);
    } catch (error) {
      state = state.copyWith(
        message: () => error is PhoneHostException
            ? error.message
            : 'The phone could not be unpaired.',
      );
    }
    await refreshPhones();
  }

  Future<void> refreshPhones() async {
    try {
      final phones = await _host.phones();
      state = state.copyWith(phones: phones);
    } catch (_) {}
  }

  /// Runs every minute and when the window gets the focus.
  Future<void> recheckAddress() async {
    if (_session == null || _work != null) return;
    final wasOffline = state.offline;
    await _run(_check);
    if (_session == null) return;
    if (state.offline) {
      if (!wasOffline) _restartTimer();
      return;
    }
    _failedChecks = state.phase == RemotePlayPhase.failed
        ? _failedChecks + 1
        : 0;
    if (wasOffline) _restartTimer();
  }

  Future<void> _begin() async {
    if (_session != null && state.phase != RemotePlayPhase.failed) {
      return _work;
    }
    _session = Object();
    _everRan = true;
    _failedChecks = 0;
    state = _starting;
    _pairedSub ??= _link.paired.listen((_) => refreshPhones());
    _checkTimer ??= Timer.periodic(
      const Duration(minutes: 1),
      (_) => recheckAddress(),
    );
    await _run(_connect);
    if (_session != null && state.offline) _restartTimer();
  }

  void _restartTimer() {
    _checkTimer?.cancel();
    _checkTimer = _session == null
        ? null
        : Timer.periodic(
            state.offline
                ? const Duration(seconds: 5)
                : const Duration(minutes: 1),
            (_) => recheckAddress(),
          );
  }

  void _end() {
    _session = null;
    _checkTimer?.cancel();
    _checkTimer = null;
    _host.cancelInstall();
  }

  Future<void> _stopBoth() async {
    try {
      await Future.wait<void>([_link.stop(), _host.stop()]);
    } catch (_) {}
  }

  Future<void> _run(Future<void> Function(bool Function() current) work) {
    final session = _session;
    final previous = _work;
    bool current() => identical(session, _session);
    Future<void> run() async {
      await previous;
      if (!current()) return;
      try {
        await work(current);
      } catch (error) {
        if (current()) await _fail(error, current);
      }
    }

    final running = run();
    _work = running;
    return running.whenComplete(() {
      if (identical(_work, running)) _work = null;
    });
  }

  Future<void> _check(bool Function() current) async {
    final address = await _host.lookupAddress();
    final sunshineRuns = await _host.isRunning;
    if (!current()) return;
    if (address != _checkedAddress) _failedChecks = 0;
    _checkedAddress = address;
    final inUse = _address;
    final playing =
        sunshineRuns && ref.read(launchActionsProvider).phoneGameId != null;
    final keep = playing && inUse != null
        ? await _host.hasAddress(inUse)
        : sunshineRuns && _link.isRunning && address == inUse;
    if (!current()) return;
    if (keep) {
      if (state.offline) {
        state = RemotePlayState(
          phase: RemotePlayPhase.on,
          phones: state.phones,
        );
      }
    } else if (address == null) {
      state = _offline;
    } else if (_failedChecks < _initialFailedChecks ||
        _failedChecks % 10 == 0) {
      await _connect(current);
    }
  }

  Future<void> _connect(bool Function() current) async {
    state = _starting;
    await _link.stop();
    await _host.stop();
    final address = await _host.lookupAddress();
    if (!current()) return;
    if (address == null) {
      state = _offline;
      return;
    }
    final script = await ref.read(phoneScriptLoaderProvider)();
    if (!current()) return;
    await _host.checkScreen(script);
    if (!current()) return;
    if (!_host.isInstalled) {
      void show(double? progress) => state = RemotePlayState(
        phase: RemotePlayPhase.downloading,
        progress: progress,
        phones: state.phones,
      );
      show(0);
      await _host.install(
        onProgress: (received, total) {
          if (current()) show(total > 0 ? received / total : null);
        },
      );
      if (!current()) return;
      state = _starting;
    }
    await _host.start(script);
    if (!current()) return;
    await _link.start(address);
    if (!current()) return _link.stop();
    _address = address;
    state = RemotePlayState(phase: RemotePlayPhase.on, phones: state.phones);
    unawaited(refreshPhones());
  }

  Future<void> _fail(Object error, bool Function() current) async {
    await _stopBoth();
    final address = await _host.lookupAddress();
    if (!current()) return;
    state = address == null
        ? _offline
        : RemotePlayState(
            phase: RemotePlayPhase.failed,
            message: error is PhoneHostException
                ? error.message
                : 'Remote Play could not be started.',
            phones: state.phones,
          );
  }

  RemotePlayState get _starting =>
      RemotePlayState(phase: RemotePlayPhase.starting, phones: state.phones);

  RemotePlayState get _offline => RemotePlayState(
    phase: RemotePlayPhase.on,
    offline: true,
    message: 'This PC is not connected to a network.',
    phones: state.phones,
  );
}
