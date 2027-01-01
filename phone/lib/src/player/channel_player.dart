// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../link/link_cache.dart';
import '../link/link_models.dart';
import '../link/link_providers.dart';
import '../link/link_service.dart';
import '../phone_theme.dart';
import 'player.dart';

const _fontRegular = 'packages/tsumige_shared/fonts/Inter-Regular.ttf';
const _fontSemibold = 'packages/tsumige_shared/fonts/Inter-SemiBold.ttf';

Map<String, int> playerColors(ColorScheme scheme) => {
  'surface': scheme.surfaceContainer.toARGB32(),
  'text': scheme.onSurface.toARGB32(),
  'mutedText': scheme.onSurfaceVariant.toARGB32(),
  'accent': scheme.primary.toARGB32(),
  'accentBright': brandBrightAccent(scheme).toARGB32(),
  'danger': scheme.error.toARGB32(),
  'onDanger': phoneOnDanger.toARGB32(),
  'border': scheme.outlineVariant.toARGB32(),
};

ColorScheme _defaultScheme() => phoneTheme().colorScheme;

class ChannelPlayer implements PlayerClient {
  ChannelPlayer({
    required this.channel,
    required this.service,
    required this.playController,
    this.onNotPaired,
    this.scheme,
    this.launchInterval = const Duration(milliseconds: 500),
    this.launchTimeout = const Duration(seconds: 90),
    Future<void> Function(Duration)? delay,
    DateTime Function()? clock,
  }) : _delay = delay ?? Future.delayed,
       _clock = clock ?? DateTime.now;

  final MethodChannel channel;
  final LinkService service;
  final PlayController playController;
  final Future<void> Function()? onNotPaired;

  final ColorScheme? scheme;
  final Duration launchInterval;
  final Duration launchTimeout;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _clock;
  String? _currentGameId;
  bool _sawRunning = false;
  int _launchCheck = 0;

  void bind() {
    channel.setMethodCallHandler(_onCall);
  }

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method == 'quit') {
      final gameId = _currentGameId;
      if (gameId == null) return false;
      try {
        await playController.quit(gameId);
        return true;
      } catch (_) {
        return false;
      }
    }
    if (call.method == 'connected') {
      _watchLaunch();
      return null;
    }
    return null;
  }

  void _watchLaunch() {
    if (_currentGameId == null) return;
    final check = ++_launchCheck;
    unawaited(_pollReady(check));
  }

  Future<void> _pollReady(int check) async {
    bool live() => check == _launchCheck && _currentGameId != null;
    final start = _clock();
    if (await _settled()) {
      await _sendReady(check);
      return;
    }
    while (true) {
      final left = launchTimeout - _clock().difference(start);
      if (left <= Duration.zero) {
        await _sendReady(check);
        return;
      }
      await _delay(left < launchInterval ? left : launchInterval);
      if (!live()) return;
      if (await _settled()) {
        await _sendReady(check);
        return;
      }
    }
  }

  Future<bool> _settled() async {
    try {
      final running = await playController.status();
      if (running == null) return _sawRunning;
      _sawRunning = true;
      return running.ready;
    } catch (_) {
      return false;
    }
  }

  Future<void> _sendReady(int check) async {
    if (check != _launchCheck || _currentGameId == null) return;
    try {
      await channel.invokeMethod<void>('ready');
    } catch (_) {}
  }

  Future<String?> _artPath(LinkGame game, bool background) async {
    final version = background ? game.background : game.cover;
    if (version == null) return null;
    final kind = background ? ArtKind.background : ArtKind.cover512;
    try {
      final file = await service
          .artFile(game.id, kind, version)
          .timeout(const Duration(seconds: 2));
      if (file == null) return null;
      return await file.exists() ? file.path : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PlayResult> play(LinkGame game) async {
    final scheme = this.scheme ?? _defaultScheme();
    final coverFuture = _artPath(game, false);
    final backgroundFuture = _artPath(game, true);
    final results = await Future.wait([coverFuture, backgroundFuture]);
    final pc = service.store.loadSync();
    if (pc == null) {
      return const PlayResult(PlayEnd.failed, 'Not paired');
    }
    if (_currentGameId == null) {
      _currentGameId = game.id;
      _sawRunning = false;
    }
    try {
      final args = <String, dynamic>{
        'address': pc.address,
        'httpPort': pc.streamHttpPort,
        'httpsPort': pc.streamHttpsPort,
        'serverCertificate': pc.certificateDer,
        'app': pc.streamApp,
        'gameId': game.id,
        'pcName': pc.pcName,
        'title': game.title,
        'fontAsset': const {'regular': _fontRegular, 'semibold': _fontSemibold},
        'colors': playerColors(scheme),
      };
      if (results[0] != null && File(results[0]!).existsSync()) {
        args['coverPath'] = results[0];
      }
      if (results[1] != null && File(results[1]!).existsSync()) {
        args['backgroundPath'] = results[1];
      }
      final result = await channel.invokeMethod<Map>('play', args);
      final endText = result?['end'] as String?;
      final message = result?['message'] as String?;
      final code = (result?['code'] as num?)?.toInt();
      final end = switch (endText) {
        'left' => PlayEnd.left,
        'quit' => PlayEnd.quit,
        'ended' => PlayEnd.ended,
        'away' => PlayEnd.away,
        _ => PlayEnd.failed,
      };
      if (code == 401) {
        try {
          await onNotPaired?.call();
        } catch (_) {}
      }
      return PlayResult(end, message);
    } on PlatformException catch (error) {
      return PlayResult(PlayEnd.failed, error.message ?? error.code);
    } catch (error) {
      return PlayResult(PlayEnd.failed, '$error');
    } finally {
      if (_currentGameId == game.id) {
        _currentGameId = null;
        _launchCheck++;
      }
    }
  }
}
