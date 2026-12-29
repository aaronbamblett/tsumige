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
    required this._onShowWindow,
    this._channel = appInstanceChannel,
    this.onPendingChanged,
  })  : assert(onPlay != null || onPlayWithLog != null),
        _onPlay = onPlay,
        _onPlayWithLog = onPlayWithLog;

  final PlayGameHandler? _onPlay;
  final PlayGameWithLogHandler? _onPlayWithLog;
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
      if (_onPlayWithLog != null) {
        return await _onPlayWithLog(gameId, log);
      }
      return await _onPlay!(gameId);
    } catch (_) {
      return 1;
    } finally {
      _pendingPlayCount--;
      onPendingChanged?.call(_pendingPlayCount);
    }
  }
}
