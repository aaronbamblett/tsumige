// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../constants/pref_keys.dart' as keys;
import '../../core/phone_host.dart';
import '../../core/phone_link.dart';
import '../../utils/prefs/prefs_mixin.dart';
import '../library/data/library_repository.dart';
import '../library/domain/launch_actions.dart';
import 'remote_play_library.dart';

final remotePlayEnabledProvider =
    NotifierProvider<RemotePlayEnabledNotifier, bool>(
      RemotePlayEnabledNotifier.new,
    );

class RemotePlayEnabledNotifier extends Notifier<bool> {
  @override
  bool build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    listenSelf((_, next) {
      unawaited(
        prefs.setBool(keys.PrefKey.remotePlayEnabled.key, next),
      );
    });
    return prefs.getBool(keys.PrefKey.remotePlayEnabled.key) ??
        keys.PrefKey.remotePlayEnabled.defaultValue as bool;
  }

  void set(bool value) {
    if (state != value) state = value;
  }
}

final remotePlayEverStartedProvider =
    NotifierProvider<RemotePlayEverStartedNotifier, bool>(
      RemotePlayEverStartedNotifier.new,
    );

class RemotePlayEverStartedNotifier extends Notifier<bool> {
  @override
  bool build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    listenSelf((_, next) {
      unawaited(
        prefs.setBool(keys.PrefKey.remotePlayEverStarted.key, next),
      );
    });
    return prefs.getBool(keys.PrefKey.remotePlayEverStarted.key) ??
        keys.PrefKey.remotePlayEverStarted.defaultValue as bool;
  }

  void set(bool value) {
    if (state != value) state = value;
  }
}

abstract class RemotePlayHost {
  bool get isSupported;

  bool get isInstalled;

  Future<void> install({void Function(int received, int total)? onProgress});

  void cancelInstall();

  Future<void> start(
    String screenScript, {
    Duration readyTimeout = PhoneHost.defaultReadyTimeout,
  });

  Future<void> stop();

  Future<void> stopSoon();

  Future<bool> get isRunning;

  Future<String?> lookupAddress();

  Future<List<PhoneDevice>> phones();

  Future<void> removePhone(String id);
}

abstract class RemotePlayLink {
  bool get isRunning;

  Future<void> start(String address);

  Future<void> stop();

  Stream<PhoneDevice> get paired;

  PairingCode newPairingCode();

  void cancelPairingCode();

  Future<void> removePhone(String id);
}

class PhoneHostAdapter implements RemotePlayHost {
  PhoneHostAdapter(this._host);

  final PhoneHost _host;

  @override
  bool get isSupported => _host.isSupported;

  @override
  bool get isInstalled => _host.isInstalled;

  @override
  Future<void> install({
    void Function(int received, int total)? onProgress,
  }) => _host.install(onProgress: onProgress);

  @override
  void cancelInstall() => _host.cancelInstall();

  @override
  Future<void> start(
    String screenScript, {
    Duration readyTimeout = PhoneHost.defaultReadyTimeout,
  }) => _host.start(screenScript, readyTimeout: readyTimeout);

  @override
  Future<void> stop() => _host.stop();

  @override
  Future<void> stopSoon() => _host.stopSoon();

  @override
  Future<bool> get isRunning => _host.isRunning;

  @override
  Future<String?> lookupAddress() => _host.lookupAddress();

  @override
  Future<List<PhoneDevice>> phones() => _host.phones();

  @override
  Future<void> removePhone(String id) => _host.removePhone(id);
}

class PhoneLinkAdapter implements RemotePlayLink {
  PhoneLinkAdapter(this._link);

  final PhoneLink _link;

  @override
  bool get isRunning => _link.isRunning;

  @override
  Future<void> start(String address) => _link.start(address);

  @override
  Future<void> stop() => _link.stop();

  @override
  Stream<PhoneDevice> get paired => _link.paired;

  @override
  PairingCode newPairingCode() => _link.newPairingCode();

  @override
  void cancelPairingCode() => _link.cancelPairingCode();

  @override
  Future<void> removePhone(String id) => _link.removePhone(id);
}

final remotePlayHostProvider = Provider<RemotePlayHost>(
  (ref) => PhoneHostAdapter(ref.watch(phoneHostRawProvider)),
);

final remotePlayLinkProvider = Provider<RemotePlayLink>((ref) {
  ref.keepAlive();
  return PhoneLinkAdapter(
    PhoneLink(
      dir: ref.watch(dataDirProvider),
      library: ref.watch(appPhoneLibraryProvider),
      phones: ref.watch(appPhonePhonesProvider),
      pcName: () => Platform.localHostname,
    ),
  );
});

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
  Timer? _addressTimer;
  StreamSubscription<PhoneDevice>? _pairedSub;
  bool _startedByUs = false;
  bool _busy = false;
  String? _address;
  int _generation = 0;

  RemotePlayHost get _host => ref.read(remotePlayHostProvider);

  RemotePlayLink get _link => ref.read(remotePlayLinkProvider);

  @override
  RemotePlayState build() {
    ref.keepAlive();
    ref.onDispose(() {
      _addressTimer?.cancel();
      _pairedSub?.cancel();
    });
    return const RemotePlayState(phase: RemotePlayPhase.off);
  }

  Future<void> startup() async {
    if (!ref.read(remotePlayEnabledProvider)) return;
    await _ensureStarted();
  }

  Future<void> enable() async {
    if (_busy) return;
    _busy = true;
    try {
      ref.read(remotePlayEnabledProvider.notifier).set(true);
      await _ensureStarted();
    } finally {
      _busy = false;
    }
  }

  Future<void> retry() => enable();

  Future<void> disable() async {
    _generation++;
    _addressTimer?.cancel();
    _addressTimer = null;
    final paired = _pairedSub;
    _pairedSub = null;
    if (paired != null) unawaited(paired.cancel());
    ref.read(remotePlayEnabledProvider.notifier).set(false);
    try {
      if (_link.isRunning) await _link.stop();
    } catch (_) {}
    try {
      await _host.stop();
    } catch (_) {}
    _startedByUs = false;
    _address = null;
    state = const RemotePlayState(phase: RemotePlayPhase.off);
  }

  Future<void> cancelDownload() async {
    _host.cancelInstall();
    await disable();
  }

  Future<void> shutdown() async {
    _generation++;
    _addressTimer?.cancel();
    _addressTimer = null;
    final paired = _pairedSub;
    _pairedSub = null;
    if (paired != null) unawaited(paired.cancel());
    try {
      await Future.wait<void>([
        _link.stop(),
        _host.stopSoon(),
      ]).timeout(const Duration(seconds: 1));
    } catch (_) {}
    _startedByUs = false;
    _address = null;
  }

  Future<void> unpair(String id) async {
    try {
      await _link.removePhone(id);
    } on PhoneHostException catch (error) {
      state = state.copyWith(message: () => error.message);
      return;
    }
    await refreshPhones();
  }

  Future<void> refreshPhones() async {
    try {
      state = state.copyWith(phones: await _host.phones());
    } catch (_) {}
  }

  Future<void> recheckAddress() async {
    if (state.phase != RemotePlayPhase.on) return;
    if (ref.read(remotePlayPhoneGameIdProvider) != null) return;
    String? fresh;
    try {
      fresh = await _host.lookupAddress();
    } catch (_) {
      return;
    }
    if (fresh == null || fresh.isEmpty) {
      state = state.copyWith(
        offline: true,
        message: () => 'This PC is not connected to a network.',
      );
      return;
    }
    if (fresh == _address && _link.isRunning) {
      if (state.offline || state.message != null) {
        state = state.copyWith(offline: false, message: () => null);
      }
      return;
    }
    try {
      await _link.stop();
      await _host.stop();
      final script = await ref.read(phoneScriptLoaderProvider)();
      await _host.start(script);
      await _link.start(fresh);
      _address = fresh;
      _startedByUs = true;
      state = state.copyWith(offline: false, message: () => null);
      unawaited(refreshPhones());
    } on PhoneHostException catch (error) {
      state = state.copyWith(
        phase: RemotePlayPhase.failed,
        message: () => error.message,
        offline: false,
      );
    }
  }

  Future<void> _ensureStarted() async {
    final generation = ++_generation;
    bool alive() => generation == _generation;
    final host = _host;
    final link = _link;
    try {
      if (!host.isInstalled) {
        state = RemotePlayState(
          phase: RemotePlayPhase.downloading,
          progress: 0,
          phones: state.phones,
        );
        await host.install(
          onProgress: (received, total) {
            if (!alive()) return;
            state = RemotePlayState(
              phase: RemotePlayPhase.downloading,
              progress: total > 0 ? received / total : null,
              phones: state.phones,
            );
          },
        );
        if (!alive()) return;
      }
      if (await host.isRunning && !_startedByUs) {
        await host.stop();
        if (!alive()) return;
      }
      final everStarted = ref.read(remotePlayEverStartedProvider);
      state = RemotePlayState(
        phase: RemotePlayPhase.starting,
        phones: state.phones,
      );
      final script = await ref.read(phoneScriptLoaderProvider)();
      if (!alive()) return;
      await host.start(
        script,
        readyTimeout: everStarted
            ? PhoneHost.defaultReadyTimeout
            : const Duration(minutes: 2),
      );
      if (!alive()) return;
      _startedByUs = true;
      final address = await host.lookupAddress();
      if (!alive()) return;
      if (address == null || address.isEmpty) {
        _address = null;
        state = RemotePlayState(
          phase: RemotePlayPhase.on,
          offline: true,
          message: 'This PC is not connected to a network.',
          phones: state.phones,
        );
      } else {
        await link.start(address);
        if (!alive()) return;
        _address = address;
        state = RemotePlayState(
          phase: RemotePlayPhase.on,
          phones: state.phones,
        );
      }
      ref.read(remotePlayEverStartedProvider.notifier).set(true);
      unawaited(refreshPhones());
      _watchPaired();
      _startAddressTimer();
    } on PhoneHostException catch (error) {
      if (!alive()) return;
      _startedByUs = false;
      state = RemotePlayState(
        phase: RemotePlayPhase.failed,
        message: error.message,
        phones: state.phones,
      );
    }
  }

  void _watchPaired() {
    _pairedSub ??= _link.paired.listen((_) {
      unawaited(refreshPhones());
    });
  }

  void _startAddressTimer() {
    _addressTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(recheckAddress());
    });
  }
}
