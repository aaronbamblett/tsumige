// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/launch/game_runner.dart';
import 'window_geometry.dart';
import 'window_geometry_store.dart';

/// Saves window size/maximized state to prefs when the user changes it.
/// Debounced because `onWindowResize` fires continuously on Linux (there is no
/// end-of-resize `onWindowResized` there).
class WindowGeometryListener with WindowListener {
  WindowGeometryListener(
    this._prefs, {
    this.shouldHideOnClose,
    this.onAppQuit,
    this.onHide,
  });
  final SharedPreferences _prefs;
  final bool Function()? shouldHideOnClose;
  final Future<void> Function()? onAppQuit;
  final Future<void> Function()? onHide;
  Timer? _debounce;
  bool _persisting = false;
  Future<void>? _inFlight;
  bool _closing = false;

  void _scheduleSave() {
    if (_closing) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _persist);
  }

  Future<void> _persist() {
    // Serialize: interleaved isMaximized/getSize reads corrupt the saved bounds.
    if (_persisting) {
      _scheduleSave();
      return _inFlight ?? Future.value();
    }
    _persisting = true;
    _inFlight = _persistNow().whenComplete(() => _persisting = false);
    return _inFlight!;
  }

  Future<void> _persistNow() async {
    if (await windowManager.isMinimized() ||
        await windowManager.isFullScreen()) {
      return;
    }
    final maximized = await windowManager.isMaximized();
    if (shouldPersistSize(isMaximized: maximized)) {
      final size = await windowManager.getSize();
      await saveWindowGeometry(
        _prefs,
        WindowGeometry(size: size, maximized: false),
      );
    } else {
      // Keep the last saved size; only flip the maximized flag.
      final existing = loadWindowGeometry(_prefs);
      await saveWindowGeometry(
        _prefs,
        WindowGeometry(size: existing.size, maximized: true),
      );
    }
  }

  @override
  void onWindowResize() => _scheduleSave();
  @override
  void onWindowResized() => _scheduleSave(); // macOS/Windows end-of-resize
  @override
  void onWindowMaximize() => _scheduleSave();
  @override
  void onWindowUnmaximize() => _scheduleSave();
  @override
  void onWindowEvent(String eventName) {
    if (eventName == 'show') _closing = false;
  }

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    _closing = true;
    _debounce?.cancel();
    try {
      await Future.wait([
        _flush(),
        flushActiveRunningMarkers(),
      ]).timeout(const Duration(seconds: 2));
    } catch (_) {
      // Best-effort save; shutdown proceeds regardless.
    }
    if (shouldHideOnClose?.call() ?? false) {
      var destroyed = false;
      try {
        await onHide?.call();
        await windowManager.hide();
        if (!(shouldHideOnClose?.call() ?? false)) {
          final visible = await windowManager.isVisible();
          if (!visible && !(shouldHideOnClose?.call() ?? false)) {
            destroyed = true;
            await _quit();
          }
        }
      } finally {
        if (!destroyed) _closing = false;
      }
      return;
    }
    await _quit();
  }

  Future<void> _quit() async {
    try {
      await onAppQuit?.call();
    } catch (_) {}
    await windowManager.destroy();
  }

  Future<void> _flush() async {
    final running = _inFlight;
    if (running != null) {
      try {
        await running;
      } catch (_) {
        // Fall through to the final save below.
      }
    }
    await _persistNow();
  }
}

void attachWindowGeometryListener(
  SharedPreferences prefs, {
  bool Function()? shouldHideOnClose,
  Future<void> Function()? onAppQuit,
  Future<void> Function()? onHide,
}) {
  windowManager.addListener(
    WindowGeometryListener(
      prefs,
      shouldHideOnClose: shouldHideOnClose,
      onAppQuit: onAppQuit,
      onHide: onHide,
    ),
  );
}
