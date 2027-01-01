// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsumige/src/utils/desktop/app_instance.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = appInstanceChannel;
  const codec = StandardMethodCodec();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<Object?> invokeFromNative(String method, [Object? arguments]) async {
    final encoded = codec.encodeMethodCall(MethodCall(method, arguments));
    final completer = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      channel.name,
      encoded,
      completer.complete,
    );
    final response = await completer.future;
    if (response == null) return null;
    return codec.decodeEnvelope(response);
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('ready handshake returns showWindow flag from native', () async {
    final readyCalls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      readyCalls.add(call.method);
      return <String, Object?>{'showWindow': false};
    });

    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);

    final showWindow = await instance.init();

    expect(readyCalls, ['ready']);
    expect(showWindow, isFalse);
  });

  test('ready handshake defaults to showing window when native omits or fails',
      () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    final instance1 = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance1.dispose);
    expect(await instance1.init(), isTrue);

    messenger.setMockMethodCallHandler(channel, null);
    final instance2 = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance2.dispose);
    expect(await instance2.init(), isTrue);
  });

  test('play maps exit codes and tracks concurrent pending plays', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String, Object?>{'showWindow': false},
    );
    final completers = <String, Completer<int>>{
      'game-a': Completer<int>(),
      'game-b': Completer<int>(),
    };
    final instance = AppInstance(
      onPlayWithLog: (gameId, _) => completers[gameId]!.future,
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);
    await instance.init();

    expect(instance.hasPendingPlay, isFalse);

    final futureA = invokeFromNative('play', {'gameId': 'game-a'});
    final futureB = invokeFromNative('play', {'gameId': 'game-b'});
    await Future<void>.delayed(Duration.zero);

    expect(instance.hasPendingPlay, isTrue);
    expect(instance.pendingPlayCount, 2);

    completers['game-a']!.complete(3);
    expect(await futureA, 3);
    expect(instance.hasPendingPlay, isTrue);
    expect(instance.pendingPlayCount, 1);

    completers['game-b']!.complete(0);
    expect(await futureB, 0);
    expect(instance.hasPendingPlay, isFalse);
    expect(instance.pendingPlayCount, 0);
  });

  test('play error becomes exit code 1 and clears pending state', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String, Object?>{'showWindow': false},
    );
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => throw StateError('boom'),
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);
    await instance.init();

    final result = await invokeFromNative('play', {'gameId': 'bad'});

    expect(result, 1);
    expect(instance.hasPendingPlay, isFalse);
    expect(instance.pendingPlayCount, 0);
  });

  test('play with missing or empty gameId returns 1 without calling handler',
      () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String, Object?>{'showWindow': false},
    );
    var called = false;
    final instance = AppInstance(
      onPlayWithLog: (_, _) async {
        called = true;
        return 0;
      },
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);
    await instance.init();

    expect(await invokeFromNative('play', {'gameId': ''}), 1);
    expect(await invokeFromNative('play', null), 1);
    expect(called, isFalse);
  });

  test('showWindow invokes callback', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String, Object?>{'showWindow': false},
    );
    var shown = 0;
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {
        shown++;
      },
    );
    addTearDown(instance.dispose);
    await instance.init();

    await invokeFromNative('showWindow');
    expect(shown, 1);
  });

  test('onPendingChanged reports count transitions and printError forwards log',
      () async {
    final printed = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return <String, Object?>{'showWindow': false};
      }
      if (call.method == 'printError') {
        printed.add(Map<Object?, Object?>.from(call.arguments as Map));
        return null;
      }
      return null;
    });

    final counts = <int>[];
    final instance = AppInstance(
      onPlayWithLog: (gameId, log) async {
        log('tsumige: no game with id $gameId');
        return 3;
      },
      onShowWindow: () async {},
      onPendingChanged: counts.add,
    );
    addTearDown(instance.dispose);
    await instance.init();

    final rc = await invokeFromNative('play', {
      'gameId': 'missing-id',
      'requestId': 42,
    });

    expect(rc, 3);
    expect(counts, [1, 0]);
    expect(printed, [
      {'requestId': 42, 'message': 'tsumige: no game with id missing-id'},
    ]);
  });

  test('phonePlay passes size, routes log and tracks pending state', () async {
    final printed = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return <String, Object?>{'showWindow': false};
      }
      if (call.method == 'printError') {
        printed.add(Map<Object?, Object?>.from(call.arguments as Map));
      }
      return null;
    });

    final completer = Completer<int>();
    final sizes = <(int, int)>[];
    final counts = <int>[];
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onPhonePlay: (width, height, log) {
        sizes.add((width, height));
        log('tsumige: launching at ${width}x$height');
        return completer.future;
      },
      onShowWindow: () async {},
      onPendingChanged: counts.add,
    );
    addTearDown(instance.dispose);
    await instance.init();

    final future = invokeFromNative('phonePlay', {
      'width': 2856,
      'height': 1280,
      'requestId': 7,
    });
    await Future<void>.delayed(Duration.zero);

    expect(instance.hasPendingPlay, isTrue);
    expect(instance.pendingPlayCount, 1);
    expect(sizes, [(2856, 1280)]);

    completer.complete(4);
    expect(await future, 4);
    expect(counts, [1, 0]);
    expect(instance.hasPendingPlay, isFalse);
    expect(printed, [
      {'requestId': 7, 'message': 'tsumige: launching at 2856x1280'},
    ]);
  });

  test(
    'phonePlay with bad arguments or no handler returns 1 without pending',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => <String, Object?>{'showWindow': false},
      );
      var called = false;
      final counts = <int>[];
      final withHandler = AppInstance(
        onPlayWithLog: (_, _) async => 0,
        onPhonePlay: (_, _, _) async {
          called = true;
          return 0;
        },
        onShowWindow: () async {},
        onPendingChanged: counts.add,
      );
      addTearDown(withHandler.dispose);
      await withHandler.init();

      expect(await invokeFromNative('phonePlay', {'width': 2856}), 1);
      expect(
        await invokeFromNative('phonePlay', {'width': '2856', 'height': 1280}),
        1,
      );
      expect(await invokeFromNative('phonePlay', null), 1);
      expect(called, isFalse);
      expect(counts, isEmpty);

      final withoutHandler = AppInstance(
        onPlayWithLog: (_, _) async => 0,
        onShowWindow: () async {},
      );
      addTearDown(withoutHandler.dispose);
      await withoutHandler.init();

      expect(
        await invokeFromNative('phonePlay', {'width': 2856, 'height': 1280}),
        1,
      );
      expect(withoutHandler.hasPendingPlay, isFalse);
    },
  );

  test(
    'phonePlay handler error becomes exit code 1 and clears pending state',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => <String, Object?>{'showWindow': false},
      );
      final instance = AppInstance(
        onPlayWithLog: (_, _) async => 0,
        onPhonePlay: (_, _, _) async => throw StateError('boom'),
        onShowWindow: () async {},
      );
      addTearDown(instance.dispose);
      await instance.init();

      final result = await invokeFromNative('phonePlay', {
        'width': 1920,
        'height': 1080,
      });

      expect(result, 1);
      expect(instance.hasPendingPlay, isFalse);
    },
  );

  test('ready handshake reports a background start', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String, Object?>{'showWindow': false, 'background': true},
    );
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);

    expect(await instance.init(), isFalse);
    expect(instance.startedInBackground, isTrue);
  });

  test('startedInBackground is false unless native reports it', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String, Object?>{'showWindow': true},
    );
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);

    await instance.init();

    expect(instance.startedInBackground, isFalse);
  });

  test('setResident forwards a plain bool argument', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'ready') {
        return <String, Object?>{'showWindow': true};
      }
      return null;
    });
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);
    await instance.init();
    calls.clear();

    await instance.setResident(true);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'setResident');
    expect(calls.single.arguments, isTrue);
  });

  test('setResident ignores missing plugin and platform errors', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return <String, Object?>{'showWindow': true};
      }
      throw PlatformException(code: 'unavailable');
    });
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(instance.dispose);
    await instance.init();

    await instance.setResident(true);

    messenger.setMockMethodCallHandler(channel, null);
    final withoutNative = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async {},
    );
    addTearDown(withoutNative.dispose);
    await withoutNative.init();

    await withoutNative.setResident(false);
  });

  test('flushMarkers quits before a showWindow right behind it', () async {
    final calls = <String>[];
    final instance = AppInstance(
      onPlayWithLog: (_, _) async => 0,
      onShowWindow: () async => calls.add('show'),
      onAppQuit: () async => calls.add('quit'),
    );
    addTearDown(instance.dispose);
    await instance.init();

    final flushed = invokeFromNative('flushMarkers');
    final shown = invokeFromNative('showWindow');

    expect(await flushed, isTrue);
    expect(await shown, isTrue);
    expect(calls, ['quit', 'show']);
  });
}
