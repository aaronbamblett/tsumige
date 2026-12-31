// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'link_error.dart';

abstract final class PairingCodeCrypto {
  static const salt = 'tsumige-pair-v1';
  static const rounds = 200000;
  static const alphabet = 'ABCDEFGHJKMNPQRSTVWXYZ23456789';

  static String normalize(String code) {
    final cleaned = code
        .toUpperCase()
        .replaceAll(RegExp(r'[\s-]'), '');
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

  static Uint8List deriveKey(String code) {
    final password = utf8.encode(normalize(code));
    return _pbkdf2(password, utf8.encode(salt), rounds, 32);
  }

  static Uint8List _pbkdf2(
    List<int> password,
    List<int> salt,
    int iterations,
    int length,
  ) {
    final hmac = Hmac(sha256, password);
    final out = BytesBuilder();
    final blocks = (length + 31) ~/ 32;
    for (var block = 1; block <= blocks; block++) {
      final input = BytesBuilder()
        ..add(salt)
        ..add(_blockBytes(block));
      var sum = hmac.convert(input.takeBytes()).bytes;
      final acc = Uint8List.fromList(sum);
      for (var i = 1; i < iterations; i++) {
        sum = hmac.convert(sum).bytes;
        for (var j = 0; j < acc.length; j++) {
          acc[j] ^= sum[j];
        }
      }
      out.add(acc);
    }
    return Uint8List.fromList(out.takeBytes().sublist(0, length));
  }

  static Uint8List _blockBytes(int block) => Uint8List(4)
    ..buffer.asByteData().setUint32(0, block);

  static Uint8List phoneProof({
    required Uint8List key,
    required Uint8List seenCertificateHash,
    required Uint8List phoneCertificateHash,
    required Uint8List nonce,
  }) => _proof('phone', key, seenCertificateHash, phoneCertificateHash, nonce);

  static Uint8List pcProof({
    required Uint8List key,
    required Uint8List seenCertificateHash,
    required Uint8List phoneCertificateHash,
    required Uint8List nonce,
  }) => _proof('pc', key, seenCertificateHash, phoneCertificateHash, nonce);

  static Uint8List _proof(
    String label,
    Uint8List key,
    Uint8List seenCertificateHash,
    Uint8List phoneCertificateHash,
    Uint8List nonce,
  ) {
    final message = BytesBuilder()
      ..add(utf8.encode(label))
      ..add(seenCertificateHash)
      ..add(phoneCertificateHash)
      ..add(nonce);
    return Uint8List.fromList(
      Hmac(sha256, key).convert(message.takeBytes()).bytes,
    );
  }

  static String encodeUnpadded(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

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
}
