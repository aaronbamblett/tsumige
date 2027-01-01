// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/pref_keys.dart';
import '../../core/atomic_write.dart';
import '../../core/host_platform.dart';

class LinuxAutostart {
  LinuxAutostart({
    required this.platform,
    Map<String, String>? environment,
    String? resolvedExecutable,
    DBusClient Function()? connect,
  })  : _environment = environment ?? Platform.environment,
        _resolvedExecutable =
            resolvedExecutable ?? Platform.resolvedExecutable,
        _connect = connect ?? DBusClient.session;

  final HostPlatform platform;
  final Map<String, String> _environment;
  final String _resolvedExecutable;
  final DBusClient Function() _connect;

  /// Adds or removes the auto start entry. False if the desktop refused or it failed. Never throws.
  Future<bool> set(bool enabled) async {
    if (platform.inFlatpak) {
      return _setPortal(enabled);
    }
    return _setFile(enabled);
  }

  Future<bool> _setFile(bool enabled) async {
    try {
      final file = _entryFile();
      if (!enabled) {
        try {
          await file.delete();
        } on FileSystemException {
          return !(await file.exists());
        }
        return true;
      }
      final raw = _rawExecutable();
      if (raw == null) {
        return false;
      }
      await Directory(file.parent.path).create(recursive: true);
      await writeFileAtomically(file, _entryContent(raw));
      return true;
    } catch (_) {
      return false;
    }
  }

  File _entryFile() {
    final xdg = _environment['XDG_CONFIG_HOME'];
    final configHome = (xdg != null && xdg.isNotEmpty)
        ? xdg
        : "${_environment['HOME'] ?? ''}/.config";
    return File('$configHome/autostart/app.tsumige.Tsumige.desktop');
  }

  String? _rawExecutable() {
    final raw = (platform.inAppImage ? _environment['APPIMAGE'] : null) ??
        _resolvedExecutable;
    return raw.isEmpty ? null : raw;
  }

  Future<void> rewriteIfStale() async {
    if (platform.inFlatpak) {
      return;
    }
    try {
      final file = _entryFile();
      if (!await file.exists()) {
        return;
      }
      final raw = _rawExecutable();
      if (raw == null) {
        return;
      }
      final expected = _entryContent(raw);
      final current = await file.readAsString();
      if (current == expected) {
        return;
      }
      if (current.contains('Hidden=true') ||
          current.contains('X-GNOME-Autostart-enabled=false')) {
        return;
      }
      await writeFileAtomically(file, expected);
    } catch (_) {}
  }

  Future<bool> _setPortal(bool enabled) async {
    DBusClient? client;
    StreamSubscription<DBusSignal>? first;
    StreamSubscription<DBusSignal>? second;
    try {
      client = _connect();
      // Ensure the client is connected and uniqueName is known before building the request path.
      await client.getNameOwner('org.freedesktop.portal.Desktop');
      final token = 'tsumige${DateTime.now().microsecondsSinceEpoch}'
          '${Random().nextInt(1 << 32)}';
      var sender = client.uniqueName;
      if (sender.startsWith(':')) {
        sender = sender.substring(1);
      }
      sender = sender.replaceAll('.', '_');
      final predicted = DBusObjectPath(
        '/org/freedesktop/portal/desktop/request/$sender/$token',
      );
      final found = Completer<DBusSignal>();
      void onSignal(DBusSignal signal) {
        if (!found.isCompleted) {
          found.complete(signal);
        }
      }

      first = DBusSignalStream(
        client,
        sender: 'org.freedesktop.portal.Desktop',
        interface: 'org.freedesktop.portal.Request',
        name: 'Response',
        path: predicted,
      ).listen(onSignal);
      final result = await client.callMethod(
        destination: 'org.freedesktop.portal.Desktop',
        path: DBusObjectPath('/org/freedesktop/portal/desktop'),
        interface: 'org.freedesktop.portal.Background',
        name: 'RequestBackground',
        values: [
          DBusString(''),
          DBusDict.stringVariant({
            'handle_token': DBusString(token),
            'reason': DBusString(
              'Tsumige starts with your computer so your phone can connect.',
            ),
            'autostart': DBusBoolean(enabled),
            'commandline': DBusArray(DBusSignature('s'), [
              DBusString('tsumige'),
              DBusString('--background'),
            ]),
            'dbus-activatable': DBusBoolean(false),
          }),
        ],
        replySignature: DBusSignature('o'),
      );
      final handle = result.returnValues[0].asObjectPath();
      if (handle.value != predicted.value) {
        second = DBusSignalStream(
          client,
          sender: 'org.freedesktop.portal.Desktop',
          interface: 'org.freedesktop.portal.Request',
          name: 'Response',
          path: handle,
        ).listen(onSignal);
      }
      final signal =
          await found.future.timeout(const Duration(minutes: 2));
      if (signal.values.length != 2 || signal.values[0].asUint32() != 0) {
        return false;
      }
      final results = signal.values[1].asStringVariantDict();
      return results['autostart']?.asBoolean() == enabled;
    } catch (_) {
      return false;
    } finally {
      try {
        await first?.cancel();
      } catch (_) {}
      try {
        await second?.cancel();
      } catch (_) {}
      try {
        await client?.close();
      } catch (_) {}
    }
  }
}

String _entryContent(String raw) =>
    '[Desktop Entry]\n'
    'Type=Application\n'
    'Name=Tsumige\n'
    'Exec=${_quoteExec(raw)} --background\n'
    'Icon=app.tsumige.Tsumige\n'
    'Terminal=false\n';

class StartupEntry {
  StartupEntry({
    required this.prefs,
    required this.autostart,
    required this.wanted,
    required this.onRefused,
  });

  final SharedPreferences prefs;
  final LinuxAutostart autostart;
  final bool Function() wanted;
  final void Function() onRefused;
  bool _busy = false;

  Future<void> sync() async {
    if (_busy) {
      return;
    }
    _busy = true;
    try {
      if (prefs.getBool(PrefKey.startupEntryApplied.key) ?? false) {
        await autostart.rewriteIfStale();
      }
      while (wanted() !=
          (prefs.getBool(PrefKey.startupEntryApplied.key) ?? false)) {
        final want = wanted();
        if (!await autostart.set(want)) {
          if (want) {
            onRefused();
          }
          return;
        }
        await prefs.setBool(PrefKey.startupEntryApplied.key, want);
      }
    } finally {
      _busy = false;
    }
  }
}

String _quoteExec(String value) {
  final escaped = value.replaceAll('%', '%%');
  if (!RegExp(r'''[ \t\n"'\\><~|&;$*?#()`]''').hasMatch(escaped)) {
    return escaped;
  }
  final quoted =
      escaped.replaceAllMapped(RegExp(r'[\\"$\`]'), (m) => '\\${m[0]}');
  return '"${quoted.replaceAll('\\', '\\\\')}"';
}
