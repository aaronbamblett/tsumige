// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:image/image.dart' as img;

const _watcherName = 'org.kde.StatusNotifierWatcher';
const _watcherPath = '/StatusNotifierWatcher';
const _itemInterface = 'org.kde.StatusNotifierItem';
const _menuInterface = 'com.canonical.dbusmenu';
const _openId = 1;
const _quitId = 2;
const _menuRevision = 1;

class LinuxTray {
  LinuxTray({
    required this.iconPng,
    required this.onOpen,
    required this.onQuit,
    DBusClient? client,
  }) : _client = client; // ignore: prefer_initializing_formals

  final Uint8List iconPng;
  final void Function(String? activationToken) onOpen;
  final void Function() onQuit;

  final DBusClient? _client;
  DBusClient? _ownedClient;
  StreamSubscription<DBusNameOwnerChangedEvent>? _watcherSubscription;
  _StatusNotifierItem? _item;
  _MenuBar? _menu;
  List<DBusValue>? _pixmaps;
  String? _token;
  bool _shown = false;
  bool _started = false;

  /// True while the item is registered with a tray.
  bool get isShown => _shown;

  Future<void> start() async {
    if (_started) {
      return;
    }
    _started = true;
    try {
      final client = _client ?? DBusClient.session();
      if (_client == null) {
        _ownedClient = client;
      }
      _item = _StatusNotifierItem(this);
      _menu = _MenuBar(this);
      await client.registerObject(_item!);
      await client.registerObject(_menu!);
      _watcherSubscription = client.nameOwnerChanged.listen(
        (event) {
          try {
            if (event.name != _watcherName) {
              return;
            }
            if (event.newOwner != null) {
              _register(client);
            } else {
              _shown = false;
            }
          } catch (_) {
            _shown = false;
          }
        },
        onError: (_) => _shown = false,
      );
      if (await client.getNameOwner(_watcherName) != null) {
        await _register(client);
      }
    } catch (_) {
      _shown = false;
    }
  }

  Future<void> dispose() async {
    _shown = false;
    _started = false;
    try {
      await _watcherSubscription?.cancel();
    } catch (_) {}
    _watcherSubscription = null;
    final client = _client ?? _ownedClient;
    if (client != null) {
      for (final object in [_item, _menu]) {
        if (object != null) {
          try {
            await client.unregisterObject(object);
          } catch (_) {}
        }
      }
    }
    _item = null;
    _menu = null;
    try {
      await _ownedClient?.close();
    } catch (_) {}
    _ownedClient = null;
  }

  Future<void> _register(DBusClient client) async {
    try {
      await client.callMethod(
        destination: _watcherName,
        path: DBusObjectPath(_watcherPath),
        interface: _watcherName,
        name: 'RegisterStatusNotifierItem',
        values: [DBusString(client.uniqueName)],
      );
      _shown = true;
    } catch (_) {
      _shown = false;
    }
  }

  List<DBusValue> get pixmaps => _pixmaps ??= _decodePixmaps(iconPng);

  static List<DBusValue> _decodePixmaps(Uint8List png) {
    try {
      final decoded = img.decodePng(png);
      if (decoded == null) {
        return [];
      }
      return [64, 32].map((size) {
        final resized =
            img.copyResize(decoded, width: size, height: size);
        final bytes = <int>[];
        for (var y = 0; y < resized.height; y++) {
          for (var x = 0; x < resized.width; x++) {
            final pixel = resized.getPixel(x, y);
            bytes.add(pixel.a.toInt());
            bytes.add(pixel.r.toInt());
            bytes.add(pixel.g.toInt());
            bytes.add(pixel.b.toInt());
          }
        }
        return DBusStruct([
          DBusInt32(resized.width),
          DBusInt32(resized.height),
          DBusArray.byte(bytes),
        ]);
      }).toList();
    } catch (_) {
      return [];
    }
  }
}

class _StatusNotifierItem extends DBusObject {
  _StatusNotifierItem(this._tray)
      : super(DBusObjectPath('/StatusNotifierItem'));

  final LinuxTray _tray;

  @override
  List<DBusIntrospectInterface> introspect() {
    return [
      DBusIntrospectInterface(
        _itemInterface,
        methods: [
          DBusIntrospectMethod('ProvideXdgActivationToken', args: [
            DBusIntrospectArgument(DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'token'),
          ]),
          for (final name in ['Activate', 'SecondaryActivate', 'ContextMenu'])
            DBusIntrospectMethod(name, args: [
              DBusIntrospectArgument(DBusSignature('i'),
                  DBusArgumentDirection.in_,
                  name: 'x'),
              DBusIntrospectArgument(DBusSignature('i'),
                  DBusArgumentDirection.in_,
                  name: 'y'),
            ]),
          DBusIntrospectMethod('Scroll', args: [
            DBusIntrospectArgument(DBusSignature('i'),
                DBusArgumentDirection.in_,
                name: 'delta'),
            DBusIntrospectArgument(DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'orientation'),
          ]),
        ],
        properties: [
          DBusIntrospectProperty(
              'Category', DBusSignature('s'), access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Id', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Title', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Status', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('WindowId', DBusSignature('i'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('IconName', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('IconPixmap', DBusSignature('a(iiay)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('OverlayIconName', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('OverlayIconPixmap', DBusSignature('a(iiay)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('AttentionIconName', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty(
              'AttentionIconPixmap', DBusSignature('a(iiay)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('AttentionMovieName', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('ToolTip', DBusSignature('(sa(iiay)ss)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('ItemIsMenu', DBusSignature('b'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Menu', DBusSignature('o'),
              access: DBusPropertyAccess.read),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface != _itemInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (methodCall.name) {
      case 'ProvideXdgActivationToken':
        if (methodCall.values.isNotEmpty) {
          _tray._token = methodCall.values.first.asString();
        }
        return DBusMethodSuccessResponse();
      case 'Activate':
        final token = _tray._token;
        _tray._token = null;
        _tray.onOpen(token);
        return DBusMethodSuccessResponse();
      case 'SecondaryActivate':
      case 'ContextMenu':
      case 'Scroll':
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Map<String, DBusValue> get _properties => {
        'Category': DBusString('ApplicationStatus'),
        'Id': DBusString('tsumige'),
        'Title': DBusString('Tsumige'),
        'Status': DBusString('Active'),
        'WindowId': DBusInt32(0),
        'IconName': DBusString(''),
        'IconPixmap':
            DBusArray(DBusSignature('(iiay)'), _tray.pixmaps),
        'OverlayIconName': DBusString(''),
        'OverlayIconPixmap': DBusArray(DBusSignature('(iiay)')),
        'AttentionIconName': DBusString(''),
        'AttentionIconPixmap': DBusArray(DBusSignature('(iiay)')),
        'AttentionMovieName': DBusString(''),
        'ToolTip': DBusStruct([
          DBusString(''),
          DBusArray(DBusSignature('(iiay)')),
          DBusString('Tsumige'),
          DBusString(''),
        ]),
        'ItemIsMenu': DBusBoolean(false),
        'Menu': DBusObjectPath('/MenuBar'),
      };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != _itemInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final value = _properties[name];
    if (value == null) {
      return DBusMethodErrorResponse.unknownProperty();
    }
    return DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != _itemInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    return DBusGetAllPropertiesResponse(_properties);
  }
}

class _MenuBar extends DBusObject {
  _MenuBar(this._tray) : super(DBusObjectPath('/MenuBar'));

  final LinuxTray _tray;

  @override
  List<DBusIntrospectInterface> introspect() {
    return [
      DBusIntrospectInterface(
        _menuInterface,
        methods: [
          DBusIntrospectMethod('GetLayout', args: [
            DBusIntrospectArgument(DBusSignature('i'),
                DBusArgumentDirection.in_,
                name: 'parentId'),
            DBusIntrospectArgument(DBusSignature('i'),
                DBusArgumentDirection.in_,
                name: 'recursionDepth'),
            DBusIntrospectArgument(DBusSignature('as'),
                DBusArgumentDirection.in_,
                name: 'propertyNames'),
            DBusIntrospectArgument(DBusSignature('u'),
                DBusArgumentDirection.out,
                name: 'revision'),
            DBusIntrospectArgument(DBusSignature('(ia{sv}av)'),
                DBusArgumentDirection.out,
                name: 'layout'),
          ]),
          DBusIntrospectMethod('GetGroupProperties', args: [
            DBusIntrospectArgument(DBusSignature('ai'),
                DBusArgumentDirection.in_,
                name: 'ids'),
            DBusIntrospectArgument(DBusSignature('as'),
                DBusArgumentDirection.in_,
                name: 'propertyNames'),
            DBusIntrospectArgument(DBusSignature('a(ia{sv})'),
                DBusArgumentDirection.out,
                name: 'properties'),
          ]),
          DBusIntrospectMethod('GetProperty', args: [
            DBusIntrospectArgument(DBusSignature('i'),
                DBusArgumentDirection.in_,
                name: 'id'),
            DBusIntrospectArgument(DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'name'),
            DBusIntrospectArgument(DBusSignature('v'),
                DBusArgumentDirection.out,
                name: 'value'),
          ]),
          DBusIntrospectMethod('Event', args: [
            DBusIntrospectArgument(DBusSignature('i'),
                DBusArgumentDirection.in_,
                name: 'id'),
            DBusIntrospectArgument(DBusSignature('s'),
                DBusArgumentDirection.in_,
                name: 'eventId'),
            DBusIntrospectArgument(DBusSignature('v'),
                DBusArgumentDirection.in_,
                name: 'data'),
            DBusIntrospectArgument(DBusSignature('u'),
                DBusArgumentDirection.in_,
                name: 'timestamp'),
          ]),
          DBusIntrospectMethod('EventGroup', args: [
            DBusIntrospectArgument(DBusSignature('a(isvu)'),
                DBusArgumentDirection.in_,
                name: 'events'),
            DBusIntrospectArgument(DBusSignature('ai'),
                DBusArgumentDirection.out,
                name: 'idErrors'),
          ]),
          DBusIntrospectMethod('AboutToShow', args: [
            DBusIntrospectArgument(DBusSignature('i'),
                DBusArgumentDirection.in_,
                name: 'id'),
            DBusIntrospectArgument(DBusSignature('b'),
                DBusArgumentDirection.out,
                name: 'needUpdate'),
          ]),
          DBusIntrospectMethod('AboutToShowGroup', args: [
            DBusIntrospectArgument(DBusSignature('ai'),
                DBusArgumentDirection.in_,
                name: 'ids'),
            DBusIntrospectArgument(DBusSignature('a(ib)'),
                DBusArgumentDirection.out,
                name: 'updatesNeeded'),
            DBusIntrospectArgument(DBusSignature('ai'),
                DBusArgumentDirection.out,
                name: 'idErrors'),
          ]),
        ],
        properties: [
          DBusIntrospectProperty('Version', DBusSignature('u'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('TextDirection', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Status', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('IconThemePathDirs', DBusSignature('as'),
              access: DBusPropertyAccess.read),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface != _menuInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (methodCall.name) {
      case 'GetLayout':
        final parentId = methodCall.values[0].asInt32();
        final depth = methodCall.values[1].asInt32();
        final names = methodCall.values[2].asStringArray().toList();
        final node = _node(parentId, depth, names);
        if (node == null) {
          return DBusMethodErrorResponse.invalidArgs();
        }
        return DBusMethodSuccessResponse(
            [DBusUint32(_menuRevision), node]);
      case 'GetGroupProperties':
        final ids = methodCall.values[0].asInt32Array().toList();
        final names = methodCall.values[1].asStringArray().toList();
        return DBusMethodSuccessResponse([
          DBusArray(
            DBusSignature('(ia{sv})'),
            ids.map((id) => DBusStruct(
                [DBusInt32(id), DBusDict.stringVariant(_entry(id, names))])),
          ),
        ]);
      case 'GetProperty':
        final id = methodCall.values[0].asInt32();
        final name = methodCall.values[1].asString();
        final value = _entry(id, const []).containsKey(name)
            ? _entry(id, const [])[name]
            : (id == 0 && name == 'children-display'
                ? DBusString('submenu')
                : null);
        if (value == null) {
          return DBusMethodErrorResponse.unknownProperty();
        }
        return DBusMethodSuccessResponse([DBusVariant(value)]);
      case 'Event':
        _fire(methodCall.values[0].asInt32(),
            methodCall.values[1].asString());
        return DBusMethodSuccessResponse();
      case 'EventGroup':
        final events = (methodCall.values[0] as DBusArray).children;
        for (final event in events) {
          final parts = event.asStruct();
          _fire(parts[0].asInt32(), parts[1].asString());
        }
        return DBusMethodSuccessResponse([DBusArray.int32([])]);
      case 'AboutToShow':
        return DBusMethodSuccessResponse([DBusBoolean(false)]);
      case 'AboutToShowGroup':
        final ids = methodCall.values[0].asInt32Array().toList();
        return DBusMethodSuccessResponse([
          DBusArray(
            DBusSignature('(ib)'),
            ids.map((id) => DBusStruct([DBusInt32(id), DBusBoolean(false)])),
          ),
          DBusArray.int32([]),
        ]);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  void _fire(int id, String event) {
    if (event != 'clicked') {
      return;
    }
    if (id == _openId) {
      _tray.onOpen(null);
    } else if (id == _quitId) {
      _tray.onQuit();
    }
  }

  Map<String, DBusValue> _entry(int id, List<String> names) {
    final all = {
      _openId: {
        'label': DBusString('Open Tsumige'),
        'enabled': DBusBoolean(true),
        'visible': DBusBoolean(true),
      },
      _quitId: {
        'label': DBusString('Quit Tsumige'),
        'enabled': DBusBoolean(true),
        'visible': DBusBoolean(true),
      },
    }[id];
    if (all == null) {
      return {};
    }
    if (names.isEmpty) {
      return all;
    }
    return {for (final name in names) if (all.containsKey(name)) name: all[name]!};
  }

  DBusValue? _node(int id, int depth, List<String> names) {
    final children = <DBusValue>[];
    if (id == 0) {
      if (depth != 0) {
        final next = depth < 0 ? depth : depth - 1;
        children.add(DBusVariant(_node(_openId, next, names)!));
        children.add(DBusVariant(_node(_quitId, next, names)!));
      }
      return DBusStruct([
        DBusInt32(0),
        DBusDict.stringVariant(
            names.contains('children-display') || names.isEmpty
                ? {'children-display': DBusString('submenu')}
                : {}),
        DBusArray(DBusSignature('v'), children),
      ]);
    }
    final entry = _entry(id, names);
    if (id != _openId && id != _quitId) {
      return null;
    }
    return DBusStruct([
      DBusInt32(id),
      DBusDict.stringVariant(entry),
      DBusArray(DBusSignature('v')),
    ]);
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    if (interface != _menuInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final value = _menuProperties[name];
    if (value == null) {
      return DBusMethodErrorResponse.unknownProperty();
    }
    return DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != _menuInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    return DBusGetAllPropertiesResponse(_menuProperties);
  }

  Map<String, DBusValue> get _menuProperties => {
        'Version': DBusUint32(3),
        'TextDirection': DBusString('ltr'),
        'Status': DBusString('normal'),
        'IconThemePathDirs': DBusArray.string([]),
      };
}
