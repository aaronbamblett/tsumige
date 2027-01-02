// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:tsumige_shared/tsumige_shared.dart' as shared;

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

  // Below 32768 to stay clear of Linux ephemeral ports.
  static const defaultPort = 28070;
  static const pairingTimeout = Duration(seconds: 40);
  static const searchTimeout = Duration(seconds: 8);
  static const quitTimeout = Duration(seconds: 40);

  PinnedClient? _pooled;
  String? _pooledKey;
  Future<LibraryRefresh>? _refreshFlight;
  Future<List<String>>? _discoverFlight;

  /// Closes the kept client, if any. Safe to call more than once.
  void dispose() {
    _closePooled();
  }

  Future<void> forget() async {
    _closePooled();
    await store.forget();
    await cache.clear();
  }

  PinnedClient _clientFor(PairedPc pc, String address, int port) {
    final key =
        '${pc.phoneId}.${pc.secret}.${PairingCodeCrypto.encodeUnpadded(pc.certificateDer)}@$address:$port';
    final pooled = _pooled;
    if (pooled != null && _pooledKey == key) {
      return pooled;
    }
    _closePooled();
    final client = PinnedClient(pin: _pinFor(pc));
    _pooled = client;
    _pooledKey = key;
    return client;
  }

  void _closePooled() {
    final pooled = _pooled;
    _pooled = null;
    _pooledKey = null;
    try {
      pooled?.close();
    } catch (_) {}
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
          'name': shared.PairingCodeCrypto.cleanPhoneName(name),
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
      _closePooled();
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
      final probe = PinnedClient(requestTimeout: pairingTimeout);
      try {
        LinkResponse probeResponse;
        try {
          probeResponse = await probe.get(
            linkUri(target.address, target.port, '/v1/status'),
          );
        } on LinkError {
          // No answer on this address; try the next candidate.
          continue;
        }
        final probeDer = probeResponse.certificateDer;
        if (probeDer == null) {
          continue;
        }
        final seenHash = PairingCodeCrypto.sha256Bytes(probeDer);
        final nonce = _randomBytes(16);
        // Pin the proof to the probed certificate so a relay never sees it.
        final client = PinnedClient(
          pin: seenHash,
          requestTimeout: pairingTimeout,
        );
        try {
          final response = await client.post(
            linkUri(target.address, target.port, '/v1/pair-code'),
            jsonBody: {
              'name': shared.PairingCodeCrypto.cleanPhoneName(name),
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
            certificateDer: probeDer,
            address: target.address,
            port: target.port,
          );
          await store.save(pc);
          _closePooled();
          return pc;
        } on LinkOffline {
          lastError = const LinkOffline();
        } finally {
          client.close();
        }
      } finally {
        probe.close();
      }
    }
    throw lastError ?? const LinkOffline();
  }

  Future<LibraryRefresh> refreshLibrary() {
    final flight = _refreshFlight;
    if (flight != null) {
      return flight;
    }
    final next = _refreshLibraryNow();
    _refreshFlight = next;
    next
        .whenComplete(() {
          if (_refreshFlight == next) {
            _refreshFlight = null;
          }
        })
        .then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<LibraryRefresh> _refreshLibraryNow() async {
    final pc = store.loadSync();
    if (pc == null) {
      _closePooled();
      throw const LinkNotPaired();
    }
    final cached = cache.loadSync();
    final result = await _withRecovery<LibraryRefresh>(
      pc,
      (address, port) async {
        final client = _clientFor(pc, address, port);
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
        final current = store.loadSync();
        if (current != null &&
            current.phoneId == pc.phoneId &&
            current.secret == pc.secret) {
          try {
            await cache.save(response.body, response.headers['etag']);
          } catch (_) {
            // A full disk must not hide the library that just arrived.
          }
        }
        return LibraryRefresh(library: library, online: true);
      },
    );
    return result;
  }

  Future<File?> artFile(String gameId, ArtKind kind, String version) async {
    final pc = store.loadSync();
    if (pc == null) {
      _closePooled();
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
    // Covers stay on the stored address and return null when silent.
    try {
      final client = _clientFor(pc, pc.address, pc.port);
      final response = await client.get(
        linkUri(pc.address, pc.port, '${kind.path}/$gameId', kind.query),
        headers: _authHeaders(pc),
      );
      _throwForStatus(response.status, response.body);
      if (response.status != 200) {
        throw const LinkFailed();
      }
      await cache.saveArt(gameId, kind, version, response.body);
      return cached;
    } on LinkError {
      return null;
    } on IOException {
      return null;
    }
  }

  Future<void> choose(String gameId) async {
    final pc = store.loadSync();
    if (pc == null) {
      _closePooled();
      throw const LinkNotPaired();
    }
    await _withRecovery<void>(pc, (address, port) async {
      final client = _clientFor(pc, address, port);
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
    });
  }

  Future<void> quit(String gameId) async {
    final pc = store.loadSync();
    if (pc == null) {
      _closePooled();
      throw const LinkNotPaired();
    }
    await _withRecovery<void>(pc, (address, port) async {
      final client = PinnedClient(
        pin: _pinFor(pc),
        requestTimeout: quitTimeout,
      );
      try {
        final response = await client.post(
          linkUri(address, port, '/v1/quit'),
          headers: _authHeaders(pc),
          jsonBody: {'gameId': gameId},
        );
        if (response.status == 204) {
          return;
        }
        if (response.status == 401) {
          throw const LinkNotPaired();
        }
        throw const LinkFailed();
      } finally {
        client.close();
      }
    });
  }

  Future<LinkRunning?> status() async {
    final pc = store.loadSync();
    if (pc == null) {
      _closePooled();
      throw const LinkNotPaired();
    }
    return _withRecovery<LinkRunning?>(pc, (address, port) async {
      final client = _clientFor(pc, address, port);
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
    });
  }

  Uint8List _pinFor(PairedPc pc) =>
      PairingCodeCrypto.sha256Bytes(pc.certificateDer);

  /// Concurrent callers share one running search.
  Future<List<String>> _sharedDiscover() {
    final flight = _discoverFlight;
    if (flight != null) {
      return flight;
    }
    final next = discover().timeout(
      searchTimeout,
      onTimeout: () => const <String>[],
    );
    _discoverFlight = next;
    next
        .whenComplete(() {
          if (_discoverFlight == next) {
            _discoverFlight = null;
          }
        })
        .then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<T> _withRecovery<T>(
    PairedPc pc,
    Future<T> Function(String address, int port) run,
  ) async {
    try {
      return await run(pc.address, pc.port);
    } on LinkOffline {
      final candidates = await _sharedDiscover();
      LinkError lastError = const LinkOffline();
      for (final candidate in candidates) {
        final target = _parseCandidate(candidate);
        if (target == null) {
          continue;
        }
        try {
          final result = await run(target.address, target.port);
          final current = store.loadSync();
          if (current != null &&
              current.phoneId == pc.phoneId &&
              current.secret == pc.secret) {
            await store.save(pc.atAddress(target.address, target.port));
          }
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
    try {
      final json = jsonDecode(utf8.decode(body));
      if (json is! Map<String, dynamic>) {
        throw const LinkFailed();
      }
      return json;
    } on LinkError {
      rethrow;
    } catch (_) {
      throw const LinkFailed();
    }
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
