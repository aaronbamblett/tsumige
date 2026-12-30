// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

typedef PlayGameHandler = Future<int> Function(String gameId);
typedef PlayGameWithLogHandler = Future<int> Function(
  String gameId,
  void Function(String message) log,
);
typedef PhonePlayHandler = Future<int> Function(
  int width,
  int height,
  void Function(String message) log,
);
typedef ShowWindowHandler = Future<void> Function();

const MethodChannel appInstanceChannel = MethodChannel('tsumige/app_instance');

class PendingPlayCountNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setCount(int count) {
    state = count < 0 ? 0 : count;
  }
}

final pendingPlayCountProvider =
    NotifierProvider<PendingPlayCountNotifier, int>(
  PendingPlayCountNotifier.new,
);

class AppInstance {
  AppInstance({
    PlayGameHandler? onPlay,
    PlayGameWithLogHandler? onPlayWithLog,
    this._onPhonePlay,
    required this._onShowWindow,
    this._channel = appInstanceChannel,
    this.onPendingChanged,
  })  : assert(onPlay != null || onPlayWithLog != null),
        _onPlay = onPlay,
        _onPlayWithLog = onPlayWithLog;

  final PlayGameHandler? _onPlay;
  final PlayGameWithLogHandler? _onPlayWithLog;
  final PhonePlayHandler? _onPhonePlay;
  final ShowWindowHandler _onShowWindow;
  final MethodChannel _channel;
  final void Function(int count)? onPendingChanged;

  int _pendingPlayCount = 0;

  bool get hasPendingPlay => _pendingPlayCount > 0;
  int get pendingPlayCount => _pendingPlayCount;

  Future<bool> init() async {
    _channel.setMethodCallHandler(_handleMethodCall);
    try {
      final result = await _channel.invokeMapMethod<Object?, Object?>('ready');
      return result?['showWindow'] != false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
  }

  Future<Object?> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'play':
        return _handlePlay(call.arguments);
      case 'phonePlay':
        return _handlePhonePlay(call.arguments);
      case 'showWindow':
        await _onShowWindow();
        return true;
      default:
        throw MissingPluginException('Unknown method ${call.method}');
    }
  }

  Future<int> _handlePlay(Object? arguments) async {
    final map = arguments is Map ? arguments : null;
    final rawId = map?['gameId'];
    final gameId = rawId is String ? rawId : '';
    if (gameId.isEmpty) return 1;

    return _runPending(map, (log) {
      if (_onPlayWithLog != null) {
        return _onPlayWithLog(gameId, log);
      }
      return _onPlay!(gameId);
    });
  }

  Future<int> _handlePhonePlay(Object? arguments) async {
    final handler = _onPhonePlay;
    final map = arguments is Map ? arguments : null;
    final width = map?['width'];
    final height = map?['height'];
    if (handler == null || width is! int || height is! int) return 1;

    return _runPending(map, (log) => handler(width, height, log));
  }

  Future<int> _runPending(
    Map<Object?, Object?>? map,
    Future<int> Function(void Function(String message) log) run,
  ) async {
    final rawRequestId = map?['requestId'];
    final requestId = rawRequestId is int ? rawRequestId : null;
    void log(String message) {
      if (requestId == null) {
        stderr.writeln(message);
        return;
      }
      unawaited(
        _channel
            .invokeMethod<void>('printError', {
              'requestId': requestId,
              'message': message,
            })
            .catchError((_) {}),
      );
    }

    _pendingPlayCount++;
    onPendingChanged?.call(_pendingPlayCount);
    try {
      return await run(log);
    } catch (_) {
      return 1;
    } finally {
      _pendingPlayCount--;
      onPendingChanged?.call(_pendingPlayCount);
    }
  }
}
