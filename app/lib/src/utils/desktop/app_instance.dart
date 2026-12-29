// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/services.dart';

typedef PlayGameHandler = Future<int> Function(String gameId);
typedef ShowWindowHandler = Future<void> Function();

const MethodChannel appInstanceChannel = MethodChannel('tsumige/app_instance');

class AppInstance {
  AppInstance({
    required this._onPlay,
    required this._onShowWindow,
    this._channel = appInstanceChannel,
  });

  final PlayGameHandler _onPlay;
  final ShowWindowHandler _onShowWindow;
  final MethodChannel _channel;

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

    _pendingPlayCount++;
    try {
      return await _onPlay(gameId);
    } catch (_) {
      return 1;
    } finally {
      _pendingPlayCount--;
    }
  }
}
