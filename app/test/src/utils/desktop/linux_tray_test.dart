// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:tsumige/src/utils/desktop/linux_tray.dart';

class _FakeWatcher extends DBusObject {
  _FakeWatcher() : super(DBusObjectPath('/StatusNotifierWatcher'));

  final registered = <String>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == 'org.kde.StatusNotifierWatcher' &&
        call.name == 'RegisterStatusNotifierItem') {
      registered.add(call.values[0].asString());
      return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

Future<void> _waitUntil(bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

Uint8List _testPng() {
  final image = img.Image(width: 128, height: 128);
  img.fill(image, color: img.ColorRgb8(10, 20, 30));
  return img.encodePng(image);
}

List<String> _layoutLabels(DBusValue layout) {
  final parts = layout.asStruct();
  final children = (parts[2] as DBusArray).children;
  return children.map((child) {
    final entry = child.asVariant().asStruct();
    return entry[1].asStringVariantDict()['label']!.asString();
  }).toList();
}

void main() {
  test('registers, shows the menu and routes clicks and Activate', () async {
    final server = DBusServer();
    final address =
        await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    final watcherClient = DBusClient(address);
    final trayClient = DBusClient(address);
    addTearDown(() async {
      await trayClient.close();
      await watcherClient.close();
      await server.close();
    });

    final watcher = _FakeWatcher();
    await watcherClient.registerObject(watcher);
    await watcherClient.requestName('org.kde.StatusNotifierWatcher');

    final opened = <String?>[];
    var quits = 0;
    final tray = LinuxTray(
      iconPng: _testPng(),
      onOpen: opened.add,
      onQuit: () => quits++,
      client: trayClient,
    );
    await tray.start();

    await _waitUntil(() => watcher.registered.isNotEmpty);
    expect(tray.isShown, isTrue);
    expect(watcher.registered, [trayClient.uniqueName]);

    final layout = await watcherClient.callMethod(
      destination: trayClient.uniqueName,
      path: DBusObjectPath('/MenuBar'),
      interface: 'com.canonical.dbusmenu',
      name: 'GetLayout',
      values: [
        DBusInt32(0),
        DBusInt32(-1),
        DBusArray.string([]),
      ],
      replySignature: DBusSignature('u(ia{sv}av)'),
    );
    expect(_layoutLabels(layout.returnValues[1]),
        ['Open Tsumige', 'Quit Tsumige']);

    final group = await watcherClient.callMethod(
      destination: trayClient.uniqueName,
      path: DBusObjectPath('/MenuBar'),
      interface: 'com.canonical.dbusmenu',
      name: 'GetGroupProperties',
      values: [
        DBusArray.int32([]),
        DBusArray.string([]),
      ],
      replySignature: DBusSignature('a(ia{sv})'),
    );
    final groupProps = (group.returnValues[0] as DBusArray).children;
    expect(
        groupProps.map((p) => p.asStruct()[0].asInt32()), [0, 1, 2]);
    expect(
        groupProps[0].asStruct()[1].asStringVariantDict()['children-display']!
            .asString(),
        'submenu');

    Future<void> sendEvent(int id, String eventId) {
      return watcherClient.callMethod(
        destination: trayClient.uniqueName,
        path: DBusObjectPath('/MenuBar'),
        interface: 'com.canonical.dbusmenu',
        name: 'Event',
        values: [
          DBusInt32(id),
          DBusString(eventId),
          DBusVariant(DBusString('')),
          DBusUint32(0),
        ],
      );
    }

    await sendEvent(1, 'clicked');
    await _waitUntil(() => opened.isNotEmpty);
    expect(opened, [null]);
    expect(quits, 0);
    await sendEvent(2, 'hovered');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(quits, 0);
    await sendEvent(2, 'clicked');
    await _waitUntil(() => quits == 1);

    Future<void> activate() {
      return watcherClient.callMethod(
        destination: trayClient.uniqueName,
        path: DBusObjectPath('/StatusNotifierItem'),
        interface: 'org.kde.StatusNotifierItem',
        name: 'Activate',
        values: [DBusInt32(0), DBusInt32(0)],
      );
    }

    await activate();
    await _waitUntil(() => opened.length == 2);
    expect(opened.last, isNull);
    await watcherClient.callMethod(
      destination: trayClient.uniqueName,
      path: DBusObjectPath('/StatusNotifierItem'),
      interface: 'org.kde.StatusNotifierItem',
      name: 'ProvideXdgActivationToken',
      values: [DBusString('token123')],
    );
    await activate();
    await _waitUntil(() => opened.length == 3);
    expect(opened.last, 'token123');
    await activate();
    await _waitUntil(() => opened.length == 4);
    expect(opened.last, isNull);

    final icon = await watcherClient.callMethod(
      destination: trayClient.uniqueName,
      path: DBusObjectPath('/StatusNotifierItem'),
      interface: 'org.freedesktop.DBus.Properties',
      name: 'Get',
      values: [
        DBusString('org.kde.StatusNotifierItem'),
        DBusString('IconPixmap'),
      ],
      replySignature: DBusSignature('v'),
    );
    final pixmaps = icon.returnValues[0].asVariant();
    expect(pixmaps.signature.value, 'a(iiay)');
    expect(
        (pixmaps as DBusArray)
            .children
            .map((p) => p.asStruct()[0].asInt32()),
        [64, 48, 32, 24, 22]);

    await tray.dispose();
  });

  test('registers again after the watcher leaves and returns', () async {
    final server = DBusServer();
    final address =
        await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    final watcherClient = DBusClient(address);
    final trayClient = DBusClient(address);
    addTearDown(() async {
      await trayClient.close();
      await watcherClient.close();
      await server.close();
    });

    final watcher = _FakeWatcher();
    await watcherClient.registerObject(watcher);
    await watcherClient.requestName('org.kde.StatusNotifierWatcher');

    final tray = LinuxTray(
      iconPng: _testPng(),
      onOpen: (_) {},
      onQuit: () {},
      client: trayClient,
    );
    await tray.start();
    await _waitUntil(() => watcher.registered.isNotEmpty);
    expect(tray.isShown, isTrue);

    await watcherClient.releaseName('org.kde.StatusNotifierWatcher');
    await _waitUntil(() => !tray.isShown);

    await watcherClient.requestName('org.kde.StatusNotifierWatcher');
    await _waitUntil(() => watcher.registered.length == 2);
    await _waitUntil(() => tray.isShown);
    expect(watcher.registered, [trayClient.uniqueName, trayClient.uniqueName]);

    await tray.dispose();
  });

  test('without a watcher or bus start does not throw and isShown is false',
      () async {
    final server = DBusServer();
    final address =
        await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    final trayClient = DBusClient(address);
    addTearDown(() async {
      await trayClient.close();
      await server.close();
    });

    final tray = LinuxTray(
      iconPng: _testPng(),
      onOpen: (_) {},
      onQuit: () {},
      client: trayClient,
    );
    await tray.start();
    expect(tray.isShown, isFalse);
    await tray.dispose();

    final noBus = LinuxTray(
      iconPng: _testPng(),
      onOpen: (_) {},
      onQuit: () {},
      client: DBusClient(DBusAddress('unix:path=/nonexistent-tsumige-bus')),
    );
    await noBus.start();
    expect(noBus.isShown, isFalse);
    await noBus.dispose();
  });
}
