// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'link_error.dart';

class PairingInfo {
  const PairingInfo({
    required this.address,
    required this.port,
    required this.certificateHash,
    required this.token,
  });

  final String address;
  final int port;
  final Uint8List certificateHash;
  final String token;

  static PairingInfo parse(String text, {bool allowLoopback = false}) {
    try {
      return _parse(text, allowLoopback: allowLoopback);
    } on LinkError {
      rethrow;
    } catch (_) {
      throw const LinkFailed();
    }
  }

  static PairingInfo _parse(String text, {bool allowLoopback = false}) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null ||
        uri.scheme != 'tsumige' ||
        uri.host != 'pair' ||
        uri.hasFragment) {
      throw const LinkFailed();
    }
    final params = uri.queryParameters;
    final version = params['v'];
    final addressText = params['a'];
    final portText = params['p'];
    final hashText = params['c'];
    final tokenText = params['t'];
    if (version != '1' ||
        addressText == null ||
        portText == null ||
        hashText == null ||
        tokenText == null ||
        params.length != 5) {
      throw const LinkFailed();
    }
    final address = InternetAddress.tryParse(addressText);
    if (address == null || !_isAllowed(address, allowLoopback)) {
      throw const LinkFailed();
    }
    final port = int.tryParse(portText);
    if (port == null || port < 1 || port > 65535) {
      throw const LinkFailed();
    }
    final hash = _decodeBytes(hashText, 32);
    final token = _decodeBytes(tokenText, 32);
    if (hash == null || token == null) {
      throw const LinkFailed();
    }
    return PairingInfo(
      address: addressText,
      port: port,
      certificateHash: hash,
      token: tokenText,
    );
  }

  static Uint8List? _decodeBytes(String text, int length) {
    if (text.isEmpty || text.length % 4 == 1) {
      return null;
    }
    var padded = text;
    while (padded.length % 4 != 0) {
      padded += '=';
    }
    try {
      final bytes = base64Url.decode(padded);
      if (bytes.length != length) {
        return null;
      }
      return Uint8List.fromList(bytes);
    } on FormatException {
      return null;
    }
  }

  static bool _isAllowed(InternetAddress address, bool allowLoopback) {
    if (address.isLoopback) {
      return allowLoopback;
    }
    if (address.type == InternetAddressType.IPv4) {
      final b = address.rawAddress;
      if (b[0] == 10) {
        return true;
      }
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) {
        return true;
      }
      if (b[0] == 192 && b[1] == 168) {
        return true;
      }
      return b[0] == 169 && b[1] == 254;
    }
    final b = address.rawAddress;
    if (b.length != 16) {
      return false;
    }
    if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) {
      return true;
    }
    return (b[0] & 0xFE) == 0xFC;
  }
}
