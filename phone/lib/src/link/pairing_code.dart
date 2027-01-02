// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:tsumige_shared/tsumige_shared.dart' as shared;

import 'link_error.dart';

abstract final class PairingCodeCrypto {
  static const alphabet = shared.PairingCodeCrypto.alphabet;

  static String normalize(String code) {
    final cleaned = code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (cleaned.length != 8) {
      throw const LinkFailed();
    }
    for (var i = 0; i < cleaned.length; i++) {
      if (!alphabet.contains(cleaned[i])) {
        throw const LinkFailed();
      }
    }
    return cleaned;
  }

  static Uint8List deriveKey(String code) =>
      shared.PairingCodeCrypto.deriveKey(normalize(code));

  static final phoneProof = shared.PairingCodeCrypto.phoneProof;

  static final pcProof = shared.PairingCodeCrypto.pcProof;

  static final encodeUnpadded = shared.PairingCodeCrypto.encodeUnpadded;

  static Uint8List certificateDer(String certificatePem) {
    final lines = const LineSplitter().convert(certificatePem);
    final body = lines
        .where((line) => !line.startsWith('-----'))
        .join()
        .replaceAll(RegExp(r'\s'), '');
    if (body.isEmpty) {
      throw const LinkFailed();
    }
    try {
      return Uint8List.fromList(base64.decode(body));
    } on FormatException {
      throw const LinkFailed();
    }
  }

  static final sha256Bytes = shared.PairingCodeCrypto.sha256Bytes;

  static final constantTimeEquals = shared.PairingCodeCrypto.constantTimeEquals;
}
