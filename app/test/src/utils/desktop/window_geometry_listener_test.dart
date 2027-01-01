// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/utils/desktop/window_geometry.dart';
import 'package:tsumige/src/utils/desktop/window_geometry_listener.dart';
import 'package:tsumige/src/utils/desktop/window_geometry_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('window_manager');
  final calls = <String>[];
  var throwOnIsMaximized = false;
  var minimized = false;
  var fullScreen = false;
  var visible = true;

  setUp(() {
    calls.clear();
    throwOnIsMaximized = false;
    minimized = false;
    fullScreen = false;
    visible = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'isMinimized':
              return minimized;
            case 'isFullScreen':
              return fullScreen;
            case 'isVisible':
              return visible;
            case 'hide':
              visible = false;
              return true;
            case 'isMaximized':
              if (throwOnIsMaximized) {
                throw PlatformException(code: 'unavailable');
              }
              return false;
            case 'getBounds':
              return <String, double>{
                'x': 0.0,
                'y': 0.0,
                'width': 800.0,
                'height': 600.0,
              };
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<WindowGeometryListener> newListener() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    return WindowGeometryListener(prefs);
  }

  test('close saves geometry before destroying', () async {
    final listener = await newListener();

    await listener.onWindowClose();

    expect(
      calls,
      ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'destroy'],
    );
    final prefs = await SharedPreferences.getInstance();
    final geometry = loadWindowGeometry(prefs);
    expect(geometry.size, const Size(800, 600));
    expect(geometry.maximized, isFalse);
  });

  test(
    'close with a debounced save pending saves once, then destroys',
    () async {
      final listener = await newListener();
      listener.onWindowResize();

      await listener.onWindowClose();

      expect(
        calls,
        ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'destroy'],
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(
        calls,
        ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'destroy'],
      );
    },
  );

  test('close destroys even when the save throws', () async {
    throwOnIsMaximized = true;
    final listener = await newListener();

    await listener.onWindowClose();

    expect(calls, ['isMinimized', 'isFullScreen', 'isMaximized', 'destroy']);
  });

  test('two close events destroy exactly once', () async {
    final listener = await newListener();

    await listener.onWindowClose();
    await listener.onWindowClose();

    expect(
      calls,
      ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'destroy'],
    );
  });

  test('minimized and fullscreen states do not overwrite saved bounds', () async {
    final listener = await newListener();
    final prefs = await SharedPreferences.getInstance();
    await saveWindowGeometry(
      prefs,
      const WindowGeometry(size: Size(1200, 900), maximized: true),
    );
    minimized = true;
    await listener.onWindowClose();
    expect(loadWindowGeometry(prefs).size, const Size(1200, 900));
    expect(loadWindowGeometry(prefs).maximized, isTrue);

    final listener2 = WindowGeometryListener(prefs);
    minimized = false;
    fullScreen = true;
    await listener2.onWindowClose();
    expect(loadWindowGeometry(prefs).size, const Size(1200, 900));
    expect(loadWindowGeometry(prefs).maximized, isTrue);
  });

  test('close hides instead of destroying when a play is pending', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var pending = true;
    final listener = WindowGeometryListener(
      prefs,
      shouldHideOnClose: () => pending,
    );

    await listener.onWindowClose();

    expect(
      calls,
      ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'hide'],
    );
    expect(loadWindowGeometry(prefs).size, const Size(800, 600));

    pending = false;
    visible = true;
    calls.clear();
    await listener.onWindowClose();

    expect(
      calls,
      ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'destroy'],
    );
  });

  test('close quits when no play is pending', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final listener = WindowGeometryListener(
      prefs,
      shouldHideOnClose: () => false,
    );

    await listener.onWindowClose();

    expect(
      calls,
      ['isMinimized', 'isFullScreen', 'isMaximized', 'getBounds', 'destroy'],
    );
  });

  test('new play arriving during isVisible after hide prevents destroy',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var pending = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'isMinimized':
              return false;
            case 'isFullScreen':
              return false;
            case 'isMaximized':
              return false;
            case 'getBounds':
              return <String, double>{
                'x': 0.0,
                'y': 0.0,
                'width': 800.0,
                'height': 600.0,
              };
            case 'hide':
              // First play ends during hide; second arrives while awaiting visibility.
              pending = false;
              visible = false;
              return true;
            case 'isVisible':
              pending = true;
              return visible;
            default:
              return null;
          }
        });

    final listener = WindowGeometryListener(
      prefs,
      shouldHideOnClose: () => pending,
    );

    await listener.onWindowClose();

    expect(
      calls,
      [
        'isMinimized',
        'isFullScreen',
        'isMaximized',
        'getBounds',
        'hide',
        'isVisible',
      ],
    );
    expect(calls, isNot(contains('destroy')));
  });

  test('close runs onHide before hiding', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final listener = WindowGeometryListener(
      prefs,
      shouldHideOnClose: () => true,
      onHide: () async => calls.add('onHide'),
    );

    await listener.onWindowClose();

    expect(calls, [
      'isMinimized',
      'isFullScreen',
      'isMaximized',
      'getBounds',
      'onHide',
      'hide',
    ]);
  });

  test('a play that ends while the window hides still runs the quit hook',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    visible = false;
    final answers = [true, false, false];
    final listener = WindowGeometryListener(
      prefs,
      shouldHideOnClose: () => answers.removeAt(0),
      onAppQuit: () async => calls.add('quit'),
    );

    await listener.onWindowClose();

    expect(calls.sublist(calls.length - 2), ['quit', 'destroy']);
  });
}
