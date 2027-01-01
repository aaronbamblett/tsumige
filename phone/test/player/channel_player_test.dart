// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_phone/src/link/link_cache.dart';
import 'package:tsumige_phone/src/link/link_models.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/link/link_service.dart';
import 'package:tsumige_phone/src/link/paired_pc.dart';
import 'package:tsumige_phone/src/phone_theme.dart';
import 'package:tsumige_phone/src/player/channel_player.dart';
import 'package:tsumige_phone/src/player/player.dart';

LinkGame _game() => LinkGame(
  id: 'g1',
  title: 'Game One',
  originalTitle: null,
  cover: 'art-v1',
  coverAlignment: null,
  background: 'art-v1',
  backgroundAlignment: null,
  rating: null,
  votes: null,
  released: null,
  lengthMinutes: null,
  developers: const [],
  language: null,
  description: null,
  tags: const [],
  status: null,
  favourite: false,
  adult: false,
  playtimeSeconds: 0,
  lastPlayedAt: null,
  addedAt: null,
  installed: true,
  refusal: null,
);

PairedPc _pc() => PairedPc(
  phoneId: 'p1',
  secret: 's',
  certificateDer: Uint8List.fromList(List.generate(32, (i) => i)),
  address: '127.0.0.1',
  port: 48170,
  pcName: 'Desk',
  streamHttpPort: 47989,
  streamHttpsPort: 47984,
  streamApp: 'Tsumige',
);

class _FakePlay extends PlayController {
  _FakePlay()
    : super(
        LinkService(
          store: PairedPcStore(Directory.systemTemp),
          cache: LinkCache(Directory.systemTemp),
          discover: () async => const [],
        ),
      );

  final quitCalls = <String>[];
  Object? quitError;

  @override
  Future<void> quit(String gameId) async {
    quitCalls.add(gameId);
    if (quitError != null) throw quitError!;
  }
}

class _ScriptPlay extends _FakePlay {
  Future<LinkRunning?> Function()? onStatus;
  int statusCalls = 0;

  @override
  Future<LinkRunning?> status() {
    statusCalls++;
    final behavior = onStatus;
    if (behavior != null) return behavior();
    return Future.value();
  }
}

Future<void> _sendPlatform(String method) async {
  const codec = StandardMethodCodec();
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'tsumige/player',
        codec.encodeMethodCall(MethodCall(method)),
        (_) {},
      );
}

Future<LinkService> _service() async {
  final root = await Directory.systemTemp.createTemp('channel-player-test');
  final service = LinkService(
    store: PairedPcStore(Directory('${root.path}/files')),
    cache: LinkCache(Directory('${root.path}/cache')),
    discover: () async => const [],
    allowLoopback: true,
  );
  await service.store.save(_pc());
  return service;
}

ColorScheme _scheme() => phoneTheme().colorScheme;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('play sends stored pc, title, art, fonts and colors', () async {
    final service = await _service();
    await service.cache.saveArt(
      'g1',
      ArtKind.cover512,
      'art-v1',
      Uint8List.fromList([1, 2, 3]),
    );
    await service.cache.saveArt(
      'g1',
      ArtKind.background,
      'art-v1',
      Uint8List.fromList([4, 5, 6]),
    );
    final play = _FakePlay();
    Map<String, dynamic>? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            seen = Map<String, dynamic>.from(call.arguments as Map);
            return {'end': 'ended', 'message': null, 'code': null};
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
      );
      final result = await player.play(_game());
      expect(result.end, PlayEnd.ended);
      expect(seen, isNotNull);
      expect(seen!['address'], '127.0.0.1');
      expect(seen!['httpPort'], 47989);
      expect(seen!['httpsPort'], 47984);
      expect(seen!['serverCertificate'], _pc().certificateDer);
      expect(seen!['app'], 'Tsumige');
      expect(seen!['gameId'], 'g1');
      expect(seen!['pcName'], 'Desk');
      expect(seen!['title'], 'Game One');
      expect(seen!['coverPath'], endsWith('cover-512'));
      expect(seen!['backgroundPath'], endsWith('background'));
      expect(seen!['fontAsset'], {
        'regular': 'packages/tsumige_shared/fonts/Inter-Regular.ttf',
        'semibold': 'packages/tsumige_shared/fonts/Inter-SemiBold.ttf',
      });
      expect(seen!['colors'], playerColors(_scheme()));
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
    }
  });

  test('missing art is left out without holding up play', () async {
    final service = await _service();
    final play = _FakePlay();
    Map<String, dynamic>? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            seen = Map<String, dynamic>.from(call.arguments as Map);
            return {'end': 'left', 'message': null, 'code': null};
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
      );
      final result = await player.play(_game());
      expect(result.end, PlayEnd.left);
      expect(seen, isNotNull);
      expect(seen!.containsKey('coverPath'), isFalse);
      expect(seen!.containsKey('backgroundPath'), isFalse);
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
    }
  });

  test('answers map to PlayResult and channel errors fail', () async {
    final service = await _service();
    final play = _FakePlay();
    var mode = 'quit';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (mode == 'busy') {
            throw PlatformException(code: 'BUSY', message: 'In use');
          }
          return {'end': mode, 'message': 'm', 'code': null};
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
      );
      for (final end in ['left', 'quit', 'ended', 'failed']) {
        mode = end;
        final result = await player.play(_game());
        expect(result.end.name, end);
      }
      mode = 'busy';
      final failed = await player.play(_game());
      expect(failed.end, PlayEnd.failed);
      expect(failed.message, 'In use');
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
    }
  });

  test('code 401 refreshes the library', () async {
    final service = await _service();
    final play = _FakePlay();
    var refreshed = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async => {'end': 'failed', 'message': 'Gone', 'code': 401});
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
        onNotPaired: () async {
          refreshed++;
        },
      );
      final result = await player.play(_game());
      expect(result.end, PlayEnd.failed);
      expect(refreshed, 1);
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
    }
  });

  test('quit answers with PlayController.quit and never throws', () async {
    final service = await _service();
    final play = _FakePlay();
    var gate = Completer<Map<String, Object?>>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async => gate.future);
    final player = ChannelPlayer(
      channel: const MethodChannel('tsumige/player'),
      service: service,
      playController: play,
    );
    player.bind();
    const codec = StandardMethodCodec();
    Future<dynamic> sendQuit() async {
      ByteData? reply;
      await TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            'tsumige/player',
            codec.encodeMethodCall(const MethodCall('quit')),
            (data) {
              reply = data;
            },
          );
      return codec.decodeEnvelope(reply!);
    }

    try {
      expect(await sendQuit(), isFalse);
      expect(play.quitCalls, isEmpty);
      final playing = player.play(_game());
      await Future.delayed(const Duration(milliseconds: 100));
      expect(await sendQuit(), isTrue);
      expect(play.quitCalls, ['g1']);
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      await playing;
      gate = Completer<Map<String, Object?>>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
            call,
          ) async => gate.future);
      play.quitError = StateError('nope');
      final playingAgain = player.play(_game());
      await Future.delayed(const Duration(milliseconds: 100));
      expect(await sendQuit(), isFalse);
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      await playingAgain;
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
      const MethodChannel('tsumige/player').setMethodCallHandler(null);
    }
  });

  test('connected with a ready game hides the screen without waiting', () async {
    final service = await _service();
    var now = DateTime(2026, 1, 1);
    final waits = <Duration>[];
    final play = _ScriptPlay()
      ..onStatus = () async =>
          const LinkRunning(gameId: 'g1', onPhone: true, ready: true);
    final playSeen = Completer<void>();
    final gate = Completer<Map<String, Object?>>();
    final readySeen = Completer<void>();
    var readyCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            playSeen.complete();
            return gate.future;
          }
          if (call.method == 'ready') {
            readyCount++;
            if (!readySeen.isCompleted) readySeen.complete();
            return null;
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
        delay: (wait) async {
          waits.add(wait);
          now = now.add(wait);
        },
        clock: () => now,
      );
      player.bind();
      final playing = player.play(_game());
      await playSeen.future.timeout(const Duration(seconds: 5));
      await _sendPlatform('connected');
      await readySeen.future.timeout(const Duration(seconds: 5));
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      final result = await playing.timeout(const Duration(seconds: 5));
      expect(result.end, PlayEnd.ended);
      expect(readyCount, 1);
      expect(waits, isEmpty);
      expect(play.statusCalls, 1);
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
      const MethodChannel('tsumige/player').setMethodCallHandler(null);
    }
  });

  test('connected keeps asking until the game is ready', () async {
    final service = await _service();
    var now = DateTime(2026, 1, 1);
    final waits = <Duration>[];
    var calls = 0;
    final play = _ScriptPlay()
      ..onStatus = () async {
        calls++;
        if (calls <= 2) {
          return const LinkRunning(gameId: 'g1', onPhone: true, ready: false);
        }
        return null;
      };
    final playSeen = Completer<void>();
    final gate = Completer<Map<String, Object?>>();
    final readySeen = Completer<void>();
    var readyCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            playSeen.complete();
            return gate.future;
          }
          if (call.method == 'ready') {
            readyCount++;
            if (!readySeen.isCompleted) readySeen.complete();
            return null;
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
        delay: (wait) async {
          waits.add(wait);
          now = now.add(wait);
        },
        clock: () => now,
      );
      player.bind();
      final playing = player.play(_game());
      await playSeen.future.timeout(const Duration(seconds: 5));
      await _sendPlatform('connected');
      await readySeen.future.timeout(const Duration(seconds: 5));
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      final result = await playing.timeout(const Duration(seconds: 5));
      expect(result.end, PlayEnd.ended);
      expect(readyCount, 1);
      expect(waits, [
        const Duration(milliseconds: 500),
        const Duration(milliseconds: 500),
      ]);
      expect(play.statusCalls, 3);
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
      const MethodChannel('tsumige/player').setMethodCallHandler(null);
    }
  });

  test('connected keeps asking past a failing request', () async {
    final service = await _service();
    var now = DateTime(2026, 1, 1);
    final waits = <Duration>[];
    var calls = 0;
    final play = _ScriptPlay()
      ..onStatus = () async {
        calls++;
        if (calls == 1) throw StateError('offline');
        if (calls == 2) {
          return const LinkRunning(gameId: 'g1', onPhone: true, ready: false);
        }
        return const LinkRunning(gameId: 'g1', onPhone: true, ready: true);
      };
    final playSeen = Completer<void>();
    final gate = Completer<Map<String, Object?>>();
    final readySeen = Completer<void>();
    var readyCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            playSeen.complete();
            return gate.future;
          }
          if (call.method == 'ready') {
            readyCount++;
            if (!readySeen.isCompleted) readySeen.complete();
            return null;
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
        delay: (wait) async {
          waits.add(wait);
          now = now.add(wait);
        },
        clock: () => now,
      );
      player.bind();
      final playing = player.play(_game());
      await playSeen.future.timeout(const Duration(seconds: 5));
      await _sendPlatform('connected');
      await readySeen.future.timeout(const Duration(seconds: 5));
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      final result = await playing.timeout(const Duration(seconds: 5));
      expect(result.end, PlayEnd.ended);
      expect(readyCount, 1);
      expect(waits, [
        const Duration(milliseconds: 500),
        const Duration(milliseconds: 500),
      ]);
      expect(play.statusCalls, 3);
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
      const MethodChannel('tsumige/player').setMethodCallHandler(null);
    }
  });

  test('connected hides the screen after 90 seconds without ready', () async {
    final service = await _service();
    final start = DateTime(2026, 1, 1);
    var now = start;
    final waits = <Duration>[];
    final play = _ScriptPlay()
      ..onStatus = () async =>
          const LinkRunning(gameId: 'g1', onPhone: true, ready: false);
    final playSeen = Completer<void>();
    final gate = Completer<Map<String, Object?>>();
    final readySeen = Completer<void>();
    var readyCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            playSeen.complete();
            return gate.future;
          }
          if (call.method == 'ready') {
            readyCount++;
            if (!readySeen.isCompleted) readySeen.complete();
            return null;
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
        delay: (wait) async {
          waits.add(wait);
          now = now.add(wait);
        },
        clock: () => now,
      );
      player.bind();
      final playing = player.play(_game());
      await playSeen.future.timeout(const Duration(seconds: 5));
      await _sendPlatform('connected');
      await readySeen.future.timeout(const Duration(seconds: 30));
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      final result = await playing.timeout(const Duration(seconds: 5));
      expect(result.end, PlayEnd.ended);
      expect(readyCount, 1);
      final waited = waits.fold(
        Duration.zero,
        (total, wait) => total + wait,
      );
      expect(waited, const Duration(seconds: 90));
      expect(now.difference(start), const Duration(seconds: 90));
      expect(play.statusCalls, greaterThan(100));
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
      const MethodChannel('tsumige/player').setMethodCallHandler(null);
    }
  });

  test('a stream end during Launching sends no ready', () async {
    final service = await _service();
    var now = DateTime(2026, 1, 1);
    final statusGate = Completer<LinkRunning?>();
    final play = _ScriptPlay()..onStatus = () => statusGate.future;
    final playSeen = Completer<void>();
    final gate = Completer<Map<String, Object?>>();
    var readyCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tsumige/player'), (
          call,
        ) async {
          if (call.method == 'play') {
            playSeen.complete();
            return gate.future;
          }
          if (call.method == 'ready') {
            readyCount++;
            return null;
          }
          return null;
        });
    try {
      final player = ChannelPlayer(
        channel: const MethodChannel('tsumige/player'),
        service: service,
        playController: play,
        delay: (wait) async {
          now = now.add(wait);
        },
        clock: () => now,
      );
      player.bind();
      final playing = player.play(_game());
      await playSeen.future.timeout(const Duration(seconds: 5));
      await _sendPlatform('connected');
      await Future.delayed(const Duration(milliseconds: 50));
      expect(play.statusCalls, 1);
      gate.complete({'end': 'ended', 'message': null, 'code': null});
      final result = await playing.timeout(const Duration(seconds: 5));
      expect(result.end, PlayEnd.ended);
      statusGate.complete(
        const LinkRunning(gameId: 'g1', onPhone: true, ready: false),
      );
      await Future.delayed(const Duration(milliseconds: 100));
      expect(readyCount, 0);
    } finally {
      TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('tsumige/player'),
            null,
          );
      const MethodChannel('tsumige/player').setMethodCallHandler(null);
    }
  });
}
