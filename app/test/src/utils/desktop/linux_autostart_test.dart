// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/constants/pref_keys.dart';
import 'package:tsumige/src/core/host_platform.dart';
import 'package:tsumige/src/utils/desktop/linux_autostart.dart';

enum _PortalMode { granted, refused, otherHandle }

class _GatedAutostart extends LinuxAutostart {
  _GatedAutostart()
      : super(
          platform: const HostPlatform(HostOs.linux),
          environment: const {},
          resolvedExecutable: '/usr/bin/tsumige',
        );

  final calls = <bool>[];
  Completer<void>? gate;

  @override
  Future<bool> set(bool enabled) async {
    calls.add(enabled);
    final held = gate;
    if (held != null) {
      gate = null;
      await held.future;
    }
    return true;
  }

}

class _DeniedAutostart extends LinuxAutostart {
  _DeniedAutostart()
      : super(
          platform: const HostPlatform(HostOs.linux),
          environment: const {},
          resolvedExecutable: '/usr/bin/tsumige',
        );

  var calls = 0;

  @override
  Future<bool> set(bool enabled) async {
    calls++;
    return false;
  }
}

class _FakePortal extends DBusObject {
  _FakePortal(this.mode)
      : super(DBusObjectPath('/org/freedesktop/portal/desktop'));

  final _PortalMode mode;
  final calls = <DBusMethodCall>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(
    DBusMethodCall methodCall,
  ) async {
    if (methodCall.name != 'RequestBackground') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    calls.add(methodCall);
    final options = methodCall.values[1].asStringVariantDict();
    final token = options['handle_token']!.asString();
    final sender = (methodCall.sender ?? '')
        .replaceFirst(RegExp('^:'), '')
        .replaceAll('.', '_');
    final predicted = DBusObjectPath(
      '/org/freedesktop/portal/desktop/request/$sender/$token',
    );
    final handle = mode == _PortalMode.otherHandle
        ? DBusObjectPath('${predicted.value}_other')
        : predicted;
    final enabled = options['autostart']!.asBoolean();
    final code = mode == _PortalMode.refused ? 1 : 0;
    final autostart = mode == _PortalMode.refused ? !enabled : enabled;
    unawaited(Future.delayed(const Duration(milliseconds: 50), () async {
      await client?.emitSignal(
        path: handle,
        interface: 'org.freedesktop.portal.Request',
        name: 'Response',
        values: [
          DBusUint32(code),
          DBusDict.stringVariant({'autostart': DBusBoolean(autostart)}),
        ],
      );
    }));
    return DBusMethodSuccessResponse([handle]);
  }
}

void main() {
  test('writes quoted entry for path with space, dollar and percent',
      () async {
    final home =
        Directory.systemTemp.createTempSync('tsumige_autostart_test_');
    addTearDown(() => home.deleteSync(recursive: true));
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux),
      environment: {'HOME': home.path},
      resolvedExecutable: '/tmp/a b\$c%d/tsumige',
    );

    expect(await autostart.set(true), isTrue);

    final file =
        File('${home.path}/.config/autostart/app.tsumige.Tsumige.desktop');
    expect(
      file.readAsStringSync(),
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Tsumige\n'
      'Exec="/tmp/a b\\\\\$c%%d/tsumige" --background\n'
      'Icon=app.tsumige.Tsumige\n'
      'Terminal=false\n',
    );
  });

  test('uses AppImage path when in AppImage', () async {
    final home =
        Directory.systemTemp.createTempSync('tsumige_autostart_test_');
    addTearDown(() => home.deleteSync(recursive: true));
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux, inAppImage: true),
      environment: {
        'HOME': home.path,
        'APPIMAGE': '/opt/Tsumige.AppImage',
      },
      resolvedExecutable: '/ignored/tsumige',
    );

    expect(await autostart.set(true), isTrue);

    final file =
        File('${home.path}/.config/autostart/app.tsumige.Tsumige.desktop');
    expect(
      file.readAsStringSync(),
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Tsumige\n'
      'Exec=/opt/Tsumige.AppImage --background\n'
      'Icon=app.tsumige.Tsumige\n'
      'Terminal=false\n',
    );
  });

  test('removal deletes only the entry and missing file succeeds', () async {
    final home =
        Directory.systemTemp.createTempSync('tsumige_autostart_test_');
    addTearDown(() => home.deleteSync(recursive: true));
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux),
      environment: {'HOME': home.path},
      resolvedExecutable: '/usr/bin/tsumige',
    );
    expect(await autostart.set(true), isTrue);
    final folder = Directory('${home.path}/.config/autostart');
    final other = File('${folder.path}/other.desktop');
    other.writeAsStringSync('[Desktop Entry]\n');

    expect(await autostart.set(false), isTrue);

    expect(
      File('${folder.path}/app.tsumige.Tsumige.desktop').existsSync(),
      isFalse,
    );
    expect(other.readAsStringSync(), '[Desktop Entry]\n');
    expect(await autostart.set(false), isTrue);
  });

  test('portal grants autostart', () async {
    final server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.unix(dir: Directory.systemTemp),
    );
    final portalClient = DBusClient(address);
    final portal = _FakePortal(_PortalMode.granted);
    await portalClient.requestName('org.freedesktop.portal.Desktop');
    await portalClient.registerObject(portal);
    addTearDown(() async {
      await portalClient.close();
      await server.close();
    });
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux, inFlatpak: true),
      connect: () => DBusClient(address),
    );

    expect(await autostart.set(true), isTrue);

    expect(portal.calls, hasLength(1));
    final call = portal.calls.single;
    expect(call.values[0].asString(), '');
    final options = call.values[1].asStringVariantDict();
    expect(options['handle_token']!.asString(), matches(r'^tsumige\d+$'));
    expect(
      options['reason']!.asString(),
      'Tsumige starts with your computer so your phone can connect.',
    );
    expect(options['autostart']!.asBoolean(), isTrue);
    expect(
      options['commandline']!.asStringArray(),
      ['tsumige', '--background'],
    );
    expect(options['dbus-activatable']!.asBoolean(), isFalse);
  });

  test('portal refusal returns false', () async {
    final server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.unix(dir: Directory.systemTemp),
    );
    final portalClient = DBusClient(address);
    final portal = _FakePortal(_PortalMode.refused);
    await portalClient.requestName('org.freedesktop.portal.Desktop');
    await portalClient.registerObject(portal);
    addTearDown(() async {
      await portalClient.close();
      await server.close();
    });
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux, inFlatpak: true),
      connect: () => DBusClient(address),
    );

    expect(await autostart.set(true), isFalse);
  });

  test('portal accepts a handle that differs from the predicted one',
      () async {
    final server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.unix(dir: Directory.systemTemp),
    );
    final portalClient = DBusClient(address);
    final portal = _FakePortal(_PortalMode.otherHandle);
    await portalClient.requestName('org.freedesktop.portal.Desktop');
    await portalClient.registerObject(portal);
    addTearDown(() async {
      await portalClient.close();
      await server.close();
    });
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux, inFlatpak: true),
      connect: () => DBusClient(address),
    );

    expect(await autostart.set(true), isTrue);
    expect(portal.calls, hasLength(1));
  });

  test('applies the latest wish when it changes during a run', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final autostart = _GatedAutostart()..gate = Completer<void>();
    final held = autostart.gate!;
    var want = true;
    var refused = 0;
    final entry = StartupEntry(
      prefs: prefs,
      autostart: autostart,
      wanted: () => want,
      onRefused: () => refused++,
    );
    final first = entry.sync();
    while (autostart.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    want = false;
    await entry.sync();
    held.complete();
    await first;
    expect(autostart.calls, [true, false]);
    expect(prefs.getBool(PrefKey.startupEntryApplied.key), isFalse);
    expect(refused, 0);
  });

  test('refusal keeps the stored value and notifies', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final autostart = _DeniedAutostart();
    var refused = 0;
    final entry = StartupEntry(
      prefs: prefs,
      autostart: autostart,
      wanted: () => true,
      onRefused: () => refused++,
    );
    await entry.sync();
    expect(autostart.calls, 1);
    expect(refused, 1);
    expect(prefs.getBool(PrefKey.startupEntryApplied.key), isNot(isTrue));
  });

  test('rewrites a moved AppImage entry but keeps a removed one', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final home =
        Directory.systemTemp.createTempSync('tsumige_autostart_test_');
    addTearDown(() => home.deleteSync(recursive: true));
    final env = {
      'HOME': home.path,
      'APPIMAGE': '/old/Tsumige.AppImage',
    };
    final autostart = LinuxAutostart(
      platform: const HostPlatform(HostOs.linux, inAppImage: true),
      environment: env,
      resolvedExecutable: '/ignored/tsumige',
    );
    final entry = StartupEntry(
      prefs: prefs,
      autostart: autostart,
      wanted: () => true,
      onRefused: () {},
    );
    await entry.sync();
    final file =
        File('${home.path}/.config/autostart/app.tsumige.Tsumige.desktop');
    expect(file.readAsStringSync(), contains('/old/Tsumige.AppImage'));
    env['APPIMAGE'] = '/new/Tsumige.AppImage';
    await entry.sync();
    expect(file.readAsStringSync(), contains('/new/Tsumige.AppImage'));
    expect(prefs.getBool(PrefKey.startupEntryApplied.key), isTrue);
    file.writeAsStringSync('${file.readAsStringSync()}Hidden=true\n');
    env['APPIMAGE'] = '/newer/Tsumige.AppImage';
    await entry.sync();
    expect(file.readAsStringSync(), contains('Hidden=true'));
    expect(file.readAsStringSync(), contains('/new/Tsumige.AppImage'));
    expect(file.readAsStringSync(), isNot(contains('/newer/Tsumige.AppImage')));
    await autostart.set(true);
    file.writeAsStringSync(
        '${file.readAsStringSync()}X-GNOME-Autostart-enabled=false\n');
    env['APPIMAGE'] = '/newest/Tsumige.AppImage';
    await entry.sync();
    expect(
        file.readAsStringSync(),
        contains('X-GNOME-Autostart-enabled=false'));
    expect(file.readAsStringSync(), contains('/newer/Tsumige.AppImage'));
    expect(
        file.readAsStringSync(), isNot(contains('/newest/Tsumige.AppImage')));
    await file.delete();
    await entry.sync();
    expect(file.existsSync(), isFalse);
    expect(prefs.getBool(PrefKey.startupEntryApplied.key), isTrue);
  });
}
