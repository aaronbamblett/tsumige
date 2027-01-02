// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../platform/platform_runtime.dart';
import 'desktop_fullscreen.dart';
import 'linux_button_layout.dart';
import 'window_geometry.dart';
import 'window_geometry_listener.dart';
import 'window_geometry_store.dart';

// Narrower than this and the toolbar's controls run into each other.
// Kept in sync with the GtkWindow geometry hint in my_application.cc,
// which is what enforces it on Linux.
const kMinWindowSize = Size(1000, 640);
const kDefaultWindowSize = Size(1280, 900);

typedef MinimumSizeSetter = Future<void> Function(Size size);

/// Applies [kMinWindowSize] through [setter], which defaults to window_manager.
Future<void> setMinimumWindowSize({MinimumSizeSetter? setter}) =>
    (setter ?? windowManager.setMinimumSize)(kMinWindowSize);

/// Initialise the desktop window: hide the OS title bar, restore the
/// saved size/maximized state, and show only once Flutter is ready (no white
/// flash). Position is never saved or restored. No-op on web/mobile.
Future<void> initDesktopWindow(
  SharedPreferences prefs, {
  bool showOnStartup = true,
  bool Function()? shouldHideOnClose,
  Future<void> Function()? onAppQuit,
  Future<void> Function()? onHide,
}) async {
  if (!isDesktopPlatform) return;

  await windowManager.ensureInitialized();

  final saved = loadWindowGeometry(prefs);
  final restoreSize = resolveRestoreSize(
    saved,
    fallback: kDefaultWindowSize,
    min: kMinWindowSize,
  );

  var composited = false;
  if (Platform.isLinux) {
    try {
      final state = await const MethodChannel('tsumige/linux_window_frame')
          .invokeMapMethod<Object?, Object?>('getState');
      composited = state?['composited'] == true;
      linuxButtonLayoutNotifier.value =
          parseLinuxButtonLayout(state?['decorationLayout']);
    } on PlatformException {
      // Keep the plain window if the native frame state is unavailable.
    } on MissingPluginException {
      // Keep the plain window if the native frame channel is unavailable.
    }
  }

  final options = WindowOptions(
    size: restoreSize,
    minimumSize: kMinWindowSize,
    center: saved.size == null,
    // Linux's empty GTK titlebar keeps CSD enabled without a native title strip.
    titleBarStyle: composited ? TitleBarStyle.normal : TitleBarStyle.hidden,
    // macOS: keep the native traffic lights floating over our surface.
    windowButtonVisibility: Platform.isMacOS,
  );

  await windowManager.waitUntilReadyToShow(options, () async {
    await setMinimumWindowSize();
    if (saved.maximized) {
      await windowManager.maximize();
    } else {
      await windowManager.setSize(restoreSize);
    }
    await windowManager.setPreventClose(true);
    await initDesktopFullscreen();
    attachWindowGeometryListener(
      prefs,
      shouldHideOnClose: shouldHideOnClose,
      onAppQuit: onAppQuit,
      onHide: onHide,
    );
    if (showOnStartup) {
      // Show after Flutter's first frame, not here — the rest of startup still
      // runs before runApp, and showing early flashes a blank window.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await windowManager.show();
        await windowManager.focus();
      });
    }
  });
}

bool _desktopQuitRequested = false;

bool get desktopQuitRequested => _desktopQuitRequested;

Future<void> quitDesktopApp() async {
  _desktopQuitRequested = true;
  await windowManager.close();
}

Future<void> showDesktopWindow() async {
  if (!isDesktopPlatform) return;
  _desktopQuitRequested = false;
  await windowManager.setPreventClose(true);
  await windowManager.show();
  await windowManager.focus();
}

Future<void> ensureDesktopWindowVisible() async {
  if (!isDesktopPlatform) return;
  if (!(await windowManager.isVisible())) {
    await showDesktopWindow();
  }
}
