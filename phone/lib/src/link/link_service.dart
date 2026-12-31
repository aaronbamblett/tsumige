// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'link_cache.dart';
import 'link_client.dart';
import 'link_error.dart';
import 'link_models.dart';
import 'paired_pc.dart';
import 'pairing_code.dart';
import 'pairing_text.dart';

typedef DiscoverPcs = Future<List<String>> Function();

class LibraryRefresh {
  const LibraryRefresh({required this.library, required this.online});

  final LinkLibrary library;
  final bool online;
}

class LinkService {
  LinkService({
    required this.store,
    required this.cache,
    required this.discover,
    this.allowLoopback = false,
  });

  final PairedPcStore store;
  final LinkCache cache;
  final DiscoverPcs discover;
  final bool allowLoopback;

  static const defaultPort = 48170;
  static const pairingTimeout = Duration(seconds: 40);

  static String cleanDeviceName(String name) {
    final cleaned = name.trim().replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  Map<String, String> _authHeaders(PairedPc pc) => {
    'Authorization': 'Bearer ${pc.phoneId}.${pc.secret}',
  };

  Future<PairedPc> pairWithText(
    String text,
    String name,
    String certificatePem,
  ) async {
    final info = PairingInfo.parse(text, allowLoopback: allowLoopback);
    final client = PinnedClient(
      pin: info.certificateHash,
      requestTimeout: pairingTimeout,
    );
    try {
      final response = await client.post(
        linkUri(info.address, info.port, '/v1/pair'),
        jsonBody: {
          'token': info.token,
          'name': cleanDeviceName(name),
          'certificate': certificatePem,
        },
      );
      if (response.status == 403) {
        throw const LinkCodeExpired();
      }
      if (response.status == 401) {
        throw const LinkNotPaired();
      }
      if (response.status != 200) {
        throw const LinkFailed();
      }
      final der = client.seenCertificateDer;
      if (der == null) {
        throw const LinkFailed();
      }
      final pc = _pairedFromPairBody(
        response.body,
        certificateDer: der,
        address: info.address,
        port: info.port,
      );
      await store.save(pc);
      return pc;
    } finally {
      client.close();
    }
  }

  Future<PairedPc> pairWithCode(
    String code,
    String name,
    String certificatePem,
  ) async {
    final normalized = PairingCodeCrypto.normalize(code);
    final key = await Isolate.run(() => _deriveKey(normalized));
    final phoneDer = PairingCodeCrypto.certificateDer(certificatePem);
    final phoneHash = PairingCodeCrypto.sha256Bytes(phoneDer);
    final candidates = await discover();
    if (candidates.isEmpty) {
      throw const LinkOffline();
    }
    LinkError? lastError;
    for (final candidate in candidates) {
      final target = _parseCandidate(candidate);
      if (target == null) {
        continue;
      }
      final client = PinnedClient(requestTimeout: pairingTimeout);
      try {
        try {
          await client.get(linkUri(target.address, target.port, '/v1/status'));
        } on LinkError {
          // The address may still answer the pair request below.
        }
        final seenHash = client.seenCertificateHash;
        final seenDer = client.seenCertificateDer;
        if (seenHash == null || seenDer == null) {
          lastError = const LinkOffline();
          continue;
        }
        final nonce = _randomBytes(16);
        final response = await client.post(
          linkUri(target.address, target.port, '/v1/pair-code'),
          jsonBody: {
            'name': cleanDeviceName(name),
            'certificate': certificatePem,
            'nonce': PairingCodeCrypto.encodeUnpadded(nonce),
            'proof': PairingCodeCrypto.encodeUnpadded(
              PairingCodeCrypto.phoneProof(
                key: key,
                seenCertificateHash: seenHash,
                phoneCertificateHash: phoneHash,
                nonce: nonce,
              ),
            ),
          },
        );
        if (response.status == 403) {
          lastError = const LinkCodeExpired();
          continue;
        }
        if (response.status != 200) {
          lastError = const LinkFailed();
          continue;
        }
        final body = _decodeMap(response.body);
        final proofText = body['proof'];
        if (proofText is! String) {
          lastError = const LinkCodeExpired();
          continue;
        }
        final expected = PairingCodeCrypto.pcProof(
          key: key,
          seenCertificateHash: seenHash,
          phoneCertificateHash: phoneHash,
          nonce: nonce,
        );
        Uint8List actual;
        try {
          actual = Uint8List.fromList(base64Url.decode(_pad(proofText)));
        } catch (_) {
          lastError = const LinkCodeExpired();
          continue;
        }
        if (!PairingCodeCrypto.constantTimeEquals(expected, actual)) {
          lastError = const LinkCodeExpired();
          continue;
        }
        final pc = _pairedFromPairBody(
          response.body,
          certificateDer: seenDer,
          address: target.address,
          port: target.port,
        );
        await store.save(pc);
        return pc;
      } on LinkOffline {
        lastError = const LinkOffline();
      } finally {
        client.close();
      }
    }
    throw lastError ?? const LinkOffline();
  }

  Future<LibraryRefresh> refreshLibrary() async {
    final pc = store.loadSync();
    if (pc == null) {
      throw const LinkNotPaired();
    }
    final cached = cache.loadSync();
    final result = await _withRecovery<LibraryRefresh>(
      pc,
      (address, port) async {
        final client = PinnedClient(pin: _pinFor(pc));
        try {
          final headers = _authHeaders(pc);
          if (cached?.etag != null) {
            headers['If-None-Match'] = cached!.etag!;
          }
          final response = await client.get(
            linkUri(address, port, '/v1/library'),
            headers: headers,
          );
          if (response.status == 304 && cached != null) {
            return LibraryRefresh(library: cached.library, online: true);
          }
          _throwForStatus(response.status, response.body);
          final json = _decodeMap(response.body);
          final library = LinkLibrary.fromJson(json);
          await cache.save(response.body, response.headers['etag']);
          return LibraryRefresh(library: library, online: true);
        } finally {
          client.close();
        }
      },
    );
    return result;
  }

  Future<File?> artFile(String gameId, ArtKind kind, String version) async {
    final pc = store.loadSync();
    if (pc == null) {
      return null;
    }
    final cached = cache.artFile(gameId, kind, version);
    try {
      if (await cached.exists()) {
        return cached;
      }
    } catch (_) {
      return null;
    }
    try {
      final bytes = await _withRecovery<Uint8List>(pc, (address, port) async {
        final client = PinnedClient(pin: _pinFor(pc));
        try {
          final response = await client.get(
            linkUri(address, port, '${kind.path}/$gameId', kind.query),
            headers: _authHeaders(pc),
          );
          _throwForStatus(response.status, response.body);
          if (response.status != 200) {
            throw const LinkFailed();
          }
          return response.body;
        } finally {
          client.close();
        }
      });
      await cache.saveArt(gameId, kind, version, bytes);
      return cached;
    } on LinkError {
      return null;
    }
  }

  Future<void> choose(String gameId) async {
    final pc = store.loadSync();
    if (pc == null) {
      throw const LinkNotPaired();
    }
    await _withRecovery<void>(pc, (address, port) async {
      final client = PinnedClient(pin: _pinFor(pc));
      try {
        final response = await client.post(
          linkUri(address, port, '/v1/play'),
          headers: _authHeaders(pc),
          jsonBody: {'gameId': gameId},
        );
        if (response.status == 204) {
          return;
        }
        _throwForStatus(response.status, response.body);
        throw const LinkFailed();
      } finally {
        client.close();
      }
    });
  }

  Future<LinkRunning?> status() async {
    final pc = store.loadSync();
    if (pc == null) {
      throw const LinkNotPaired();
    }
    return _withRecovery<LinkRunning?>(pc, (address, port) async {
      final client = PinnedClient(pin: _pinFor(pc));
      try {
        final response = await client.get(
          linkUri(address, port, '/v1/status'),
          headers: _authHeaders(pc),
        );
        _throwForStatus(response.status, response.body);
        if (response.status != 200) {
          throw const LinkFailed();
        }
        final json = _decodeMap(response.body);
        final running = json['running'];
        if (running == null) {
          return null;
        }
        if (running is! Map<String, dynamic>) {
          throw const LinkFailed();
        }
        return LinkRunning.fromJson(running);
      } finally {
        client.close();
      }
    });
  }

  Uint8List _pinFor(PairedPc pc) =>
      PairingCodeCrypto.sha256Bytes(pc.certificateDer);

  Future<T> _withRecovery<T>(
    PairedPc pc,
    Future<T> Function(String address, int port) run,
  ) async {
    try {
      return await run(pc.address, pc.port);
    } on LinkOffline {
      final candidates = await discover();
      LinkError lastError = const LinkOffline();
      for (final candidate in candidates) {
        final target = _parseCandidate(candidate);
        if (target == null) {
          continue;
        }
        try {
          final result = await run(target.address, target.port);
          await store.save(pc.atAddress(target.address, target.port));
          return result;
        } on LinkOffline catch (e) {
          lastError = e;
        }
      }
      throw lastError;
    }
  }

  void _throwForStatus(int status, Uint8List body) {
    if (status == 401) {
      throw const LinkNotPaired();
    }
    if (status == 409 || status == 404) {
      Map<String, dynamic>? json;
      try {
        json = _decodeMap(body);
      } catch (_) {
        json = null;
      }
      final error = json?['error'];
      if (error == 'already-running') {
        final gameId = json?['gameId'];
        final onPhone = json?['onPhone'];
        if (gameId is String && onPhone is bool) {
          throw LinkAlreadyRunning(gameId, onPhone);
        }
        throw const LinkFailed();
      }
      if (error == 'not-playable') {
        final message = json?['message'];
        throw LinkNotPlayable(message is String ? message : '');
      }
      throw const LinkFailed();
    }
    if (status >= 200 && status < 300) {
      return;
    }
    throw const LinkFailed();
  }

  Map<String, dynamic> _decodeMap(Uint8List body) {
    final json = jsonDecode(utf8.decode(body));
    if (json is! Map<String, dynamic>) {
      throw const LinkFailed();
    }
    return json;
  }

  PairedPc _pairedFromPairBody(
    Uint8List body, {
    required Uint8List certificateDer,
    required String address,
    required int port,
  }) {
    final json = _decodeMap(body);
    final phoneId = json['phoneId'];
    final secret = json['secret'];
    final pcName = json['pcName'];
    final stream = json['stream'];
    if (phoneId is! String ||
        secret is! String ||
        pcName is! String ||
        stream is! Map<String, dynamic>) {
      throw const LinkFailed();
    }
    final httpPort = stream['httpPort'];
    final httpsPort = stream['httpsPort'];
    final app = stream['app'];
    if (httpPort is! int || httpsPort is! int || app is! String) {
      throw const LinkFailed();
    }
    return PairedPc(
      phoneId: phoneId,
      secret: secret,
      certificateDer: certificateDer,
      address: address,
      port: port,
      pcName: pcName,
      streamHttpPort: httpPort,
      streamHttpsPort: httpsPort,
      streamApp: app,
    );
  }
}

Uint8List _deriveKey(String code) => PairingCodeCrypto.deriveKey(code);

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

String _pad(String text) {
  var padded = text;
  while (padded.length % 4 != 0) {
    padded += '=';
  }
  return padded;
}

class _Target {
  const _Target(this.address, this.port);

  final String address;
  final int port;
}

_Target? _parseCandidate(String candidate) {
  final text = candidate.trim();
  if (text.isEmpty) {
    return null;
  }
  if (text.startsWith('[')) {
    final end = text.indexOf(']');
    if (end < 0) {
      return null;
    }
    final address = text.substring(1, end);
    if (InternetAddress.tryParse(address) == null) {
      return null;
    }
    var port = LinkService.defaultPort;
    final rest = text.substring(end + 1);
    if (rest.startsWith(':')) {
      final parsed = int.tryParse(rest.substring(1));
      if (parsed == null || parsed < 1 || parsed > 65535) {
        return null;
      }
      port = parsed;
    } else if (rest.isNotEmpty) {
      return null;
    }
    return _Target(address, port);
  }
  final colon = text.lastIndexOf(':');
  if (colon >= 0 && text.indexOf(':') == colon) {
    final port = int.tryParse(text.substring(colon + 1));
    final address = text.substring(0, colon);
    if (port != null && InternetAddress.tryParse(address) != null) {
      if (port < 1 || port > 65535) {
        return null;
      }
      return _Target(address, port);
    }
  }
  if (InternetAddress.tryParse(text) == null) {
    return null;
  }
  return _Target(text, LinkService.defaultPort);
}
