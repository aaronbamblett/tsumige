// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

abstract final class PairingCodeCrypto {
  static const salt = 'tsumige-pair-v1';
  static const rounds = 200000;
  static const keyLength = 32;
  static const alphabet = 'ABCDEFGHJKMNPQRSTVWXYZ23456789';

  static Uint8List deriveKey(String code) =>
      pbkdf2(utf8.encode(code), utf8.encode(salt), rounds, keyLength);

  static Uint8List pbkdf2(
    List<int> password,
    List<int> salt,
    int iterations,
    int length,
  ) {
    final out = <int>[];
    var block = 1;
    final hmac = Hmac(sha256, password);
    while (out.length < length) {
      var u = hmac.convert([
        ...salt,
        block >> 24 & 0xFF,
        block >> 16 & 0xFF,
        block >> 8 & 0xFF,
        block & 0xFF,
      ]).bytes;
      final x = List<int>.from(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < x.length; j++) {
          x[j] ^= u[j];
        }
      }
      out.addAll(x);
      block++;
    }
    return Uint8List.fromList(out.sublist(0, length));
  }

  static Uint8List phoneProof({
    required List<int> key,
    required List<int> seenCertificateHash,
    required List<int> phoneCertificateHash,
    required List<int> nonce,
  }) => _proof('phone', key, seenCertificateHash, phoneCertificateHash, nonce);

  static Uint8List pcProof({
    required List<int> key,
    required List<int> seenCertificateHash,
    required List<int> phoneCertificateHash,
    required List<int> nonce,
  }) => _proof('pc', key, seenCertificateHash, phoneCertificateHash, nonce);

  static Uint8List _proof(
    String tag,
    List<int> key,
    List<int> server,
    List<int> phone,
    List<int> nonce,
  ) =>
      Uint8List.fromList(Hmac(sha256, key).convert([
        ...utf8.encode(tag), ...server, ...phone, ...nonce,
      ]).bytes);

  static String encodeUnpadded(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List sha256Bytes(List<int> bytes) =>
      Uint8List.fromList(sha256.convert(bytes).bytes);

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String cleanPhoneName(String name) {
    var clean = name.trim().replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
    if (clean.length > 64) clean = clean.substring(0, 64);
    return clean.isEmpty ? 'Phone' : clean;
  }
}
