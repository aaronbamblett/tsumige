// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:tsumige_phone/src/link/link_cache.dart';
import 'package:tsumige_phone/src/link/link_error.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';
import 'package:tsumige_phone/src/link/link_service.dart';
import 'package:tsumige_phone/src/link/paired_pc.dart';
import 'package:tsumige_phone/src/link/pairing_code.dart';
import 'package:tsumige_phone/src/link/pairing_text.dart';

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

String _b64u(Uint8List bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

Map<String, dynamic> _game({
  required String id,
  bool installed = true,
  String? refusal,
  List<String>? userTags,
  List<int>? vndbTags,
}) {
  final json = <String, dynamic>{
    'id': id,
    'title': 'Game $id',
    'originalTitle': 'Original $id',
    'cover': 'cover-v1',
    'coverAlignment': [0.5, 0.25],
    'background': 'bg-v1',
    'backgroundAlignment': [0.0, 1.0],
    'rating': 8.5,
    'votes': 12,
    'released': '2020',
    'lengthMinutes': 600,
    'developers': ['Dev One'],
    'language': 'English',
    'description': 'A tale.',
    'tags': ['Mystery'],
    'status': 'Finished',
    'favourite': true,
    'adult': false,
    'playtimeSeconds': 3600,
    'lastPlayedAt': '2026-01-02T03:04:05Z',
    'addedAt': '2026-01-01T00:00:00Z',
    'installed': installed,
    'refusal': refusal,
    'unknownFutureKey': {
      'nested': [1, 2, 3],
    },
  };
  if (userTags != null) json['userTags'] = userTags;
  if (vndbTags != null) json['vndbTags'] = vndbTags;
  return json;
}

Map<String, dynamic> _library(
  List<Map<String, dynamic>> games, {
  List<List<dynamic>>? vndbTags,
}) {
  final json = <String, dynamic>{
    'pcName': 'TestPC',
    'running': null,
    'games': games,
    'groups': [
      {
        'id': 'gr1',
        'name': 'Fav',
        'memberIds': ['g1'],
      },
    ],
  };
  if (vndbTags != null) json['vndbTags'] = vndbTags;
  return json;
}

class _FakePc {
  _FakePc._({
    required this.server,
    required this.key,
    required this.certificateHash,
    required this.token,
    required this.phones,
    required this.library,
  }) : secret = _b64u(_randomBytes(32));

  final HttpServer server;
  final Uint8List key;
  final Uint8List certificateHash;
  String token;
  final Map<String, String> phones;
  Map<String, dynamic> library;

  final String secret;
  String etag = 'etag-1';
  bool unauthorized = false;
  bool badProof = false;
  bool codeSpent = false;
  int requests = 0;
  Map<String, dynamic>? running;
  final artHits = <String>[];
  Uint8List? libraryRaw;

  int get port => server.port;
  String get address => '127.0.0.1:$port';

  static Future<_FakePc> start({
    required String certPath,
    required String keyPath,
    required Uint8List key,
    required String token,
    required Map<String, dynamic> library,
    Map<String, String>? phones,
  }) async {
    final context = SecurityContext()
      ..useCertificateChain(certPath)
      ..usePrivateKey(keyPath);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    final certPem = await File(certPath).readAsString();
    final fake = _FakePc._(
      server: server,
      key: key,
      certificateHash: PairingCodeCrypto.sha256Bytes(
        PairingCodeCrypto.certificateDer(certPem),
      ),
      token: token,
      phones: phones ?? {},
      library: library,
    );
    server.listen(fake._handle);
    return fake;
  }

  Future<void> close() => server.close(force: true);

  bool _authed(HttpRequest request) {
    if (unauthorized) {
      return false;
    }
    final auth = request.headers.value('authorization');
    for (final entry in phones.entries) {
      if (auth == 'Bearer ${entry.key}.${entry.value}') {
        return true;
      }
    }
    return false;
  }

  void _json(HttpRequest request, int status, Object? body) {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.headers.set('cache-control', 'no-store');
    if (body != null) {
      request.response.write(jsonEncode(body));
    }
    request.response.close();
  }

  Future<void> _handle(HttpRequest request) async {
    requests++;
    final path = request.uri.path;
    if (request.method == 'POST' &&
        (path == '/v1/pair' || path == '/v1/pair-code')) {
      await _handlePair(request, path == '/v1/pair-code');
      return;
    }
    if (!_authed(request)) {
      _json(request, 401, {'error': 'not-paired'});
      return;
    }
    if (request.method == 'GET' && path == '/v1/library') {
      final raw = libraryRaw;
      if (raw != null) {
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.headers.set('etag', etag);
        request.response.headers.set('cache-control', 'no-store');
        request.response.add(raw);
        await request.response.close();
        return;
      }
      final seen = request.headers.value('if-none-match');
      if (seen != null && seen == etag) {
        request.response.statusCode = 304;
        await request.response.close();
        return;
      }
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType.json;
      request.response.headers.set('etag', etag);
      request.response.headers.set('cache-control', 'no-store');
      request.response.write(jsonEncode(library));
      await request.response.close();
      return;
    }
    if (request.method == 'GET' && path.startsWith('/v1/art/')) {
      _handleArt(request, path);
      return;
    }
    if (request.method == 'POST' && path == '/v1/play') {
      await _handlePlay(request);
      return;
    }
    if (request.method == 'POST' && path == '/v1/quit') {
      await _handleQuit(request);
      return;
    }
    if (request.method == 'GET' && path == '/v1/status') {
      _json(request, 200, {'running': running});
      return;
    }
    request.response.statusCode = 404;
    await request.response.close();
  }

  Future<void> _handlePair(HttpRequest request, bool withCode) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join());
    if (body is! Map<String, dynamic>) {
      _json(request, 400, {'error': 'bad-request'});
      return;
    }
    if (withCode) {
      if (codeSpent) {
        _json(request, 403, {'error': 'code-expired'});
        return;
      }
      final proofText = body['proof'];
      final nonceText = body['nonce'];
      final certPem = body['certificate'];
      if (proofText is! String ||
          nonceText is! String ||
          certPem is! String) {
        _json(request, 400, {'error': 'bad-request'});
        return;
      }
      Uint8List phoneHash;
      Uint8List nonce;
      try {
        phoneHash = PairingCodeCrypto.sha256Bytes(
          PairingCodeCrypto.certificateDer(certPem),
        );
        nonce = Uint8List.fromList(base64Url.decode(_pad(nonceText)));
      } catch (_) {
        _json(request, 403, {'error': 'code-expired'});
        return;
      }
      final expected = PairingCodeCrypto.phoneProof(
        key: key,
        seenCertificateHash: certificateHash,
        phoneCertificateHash: phoneHash,
        nonce: nonce,
      );
      Uint8List actual;
      try {
        actual = Uint8List.fromList(base64Url.decode(_pad(proofText)));
      } catch (_) {
        _json(request, 403, {'error': 'code-expired'});
        return;
      }
      if (!PairingCodeCrypto.constantTimeEquals(expected, actual)) {
        _json(request, 403, {'error': 'code-expired'});
        return;
      }
      codeSpent = true;
      final proof = badProof
          ? _b64u(_randomBytes(32))
          : _b64u(
              PairingCodeCrypto.pcProof(
                key: key,
                seenCertificateHash: certificateHash,
                phoneCertificateHash: phoneHash,
                nonce: nonce,
              ),
            );
      phones['p1'] = secret;
      _json(request, 200, {
        'phoneId': 'p1',
        'secret': secret,
        'pcName': 'TestPC',
        'stream': {'httpPort': 28089, 'httpsPort': 28084, 'app': 'Tsumige'},
        'proof': proof,
      });
      return;
    }
    final tokenText = body['token'];
    if (tokenText is! String ||
        !_constantTimeString(tokenText, token) ||
        codeSpent) {
      _json(request, 403, {'error': 'code-expired'});
      return;
    }
    codeSpent = true;
    phones['p1'] = secret;
    _json(request, 200, {
      'phoneId': 'p1',
      'secret': secret,
      'pcName': 'TestPC',
      'stream': {'httpPort': 28089, 'httpsPort': 28084, 'app': 'Tsumige'},
    });
  }

  void _handleArt(HttpRequest request, String path) {
    final segments = request.uri.pathSegments;
    if (segments.length != 4) {
      request.response.statusCode = 404;
      request.response.close();
      return;
    }
    final kind = segments[2];
    final id = segments[3];
    Uint8List? bytes;
    if (kind == 'cover') {
      final width = request.uri.queryParameters['w'];
      if (width != '256' && width != '512') {
        _json(request, 400, {'error': 'bad-request'});
        return;
      }
      if (id == 'g1') {
        bytes = Uint8List.fromList(utf8.encode('cover-$width-bytes'));
      }
    } else if (kind == 'background') {
      if (id == 'g1') {
        bytes = Uint8List.fromList(utf8.encode('background-bytes'));
      }
    } else {
      request.response.statusCode = 404;
      request.response.close();
      return;
    }
    if (bytes == null) {
      request.response.statusCode = 404;
      request.response.close();
      return;
    }
    artHits.add('$kind/$id');
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType('image', 'png');
    request.response.headers.set(
      'cache-control',
      'private, max-age=31536000, immutable',
    );
    request.response.add(bytes);
    request.response.close();
  }

  Future<void> _handlePlay(HttpRequest request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join());
    final gameId = body is Map<String, dynamic> ? body['gameId'] : null;
    if (gameId is! String) {
      _json(request, 400, {'error': 'bad-request'});
      return;
    }
    if (running != null) {
      _json(request, 409, {
        'error': 'already-running',
        'gameId': running!['gameId'],
        'onPhone': running!['onPhone'],
      });
      return;
    }
    if (gameId == 'g2') {
      _json(request, 409, {
        'error': 'not-playable',
        'message': 'Not installed.',
      });
      return;
    }
    if (gameId == 'g3') {
      _json(request, 409, {
        'error': 'not-playable',
        'message': 'Steam games cannot start from the phone.',
      });
      return;
    }
    if (gameId != 'g1') {
      _json(request, 404, {'error': 'not-found'});
      return;
    }
    running = {'gameId': gameId, 'onPhone': false};
    request.response.statusCode = 204;
    await request.response.close();
  }

  Future<void> _handleQuit(HttpRequest request) async {
    final body = jsonDecode(await utf8.decoder.bind(request).join());
    final gameId = body is Map<String, dynamic> ? body['gameId'] : null;
    if (gameId is! String) {
      _json(request, 400, {'error': 'bad-request'});
      return;
    }
    if (running == null || running!['gameId'] != gameId) {
      _json(request, 409, {'error': 'not-running'});
      return;
    }
    running = null;
    request.response.statusCode = 204;
    await request.response.close();
  }

  static Future<void> makeCert(String dir, String name) async {
    final result = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-keyout',
      '$dir/$name-key.pem',
      '-out',
      '$dir/$name-cert.pem',
      '-days',
      '2',
      '-nodes',
      '-subj',
      '/CN=tsumige-test-$name',
    ]);
    if (result.exitCode != 0) {
      throw StateError('openssl failed: ${result.stderr}');
    }
  }

  static bool _constantTimeString(String a, String b) {
    final aa = utf8.encode(a);
    final bb = utf8.encode(b);
    if (aa.length != bb.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < aa.length; i++) {
      diff |= aa[i] ^ bb[i];
    }
    return diff == 0;
  }

  static String _pad(String text) {
    var padded = text;
    while (padded.length % 4 != 0) {
      padded += '=';
    }
    return padded;
  }
}

class _Env {
  _Env._({
    required this.files,
    required this.cache,
    required this.service,
    required this.phonePem,
  });

  final Directory files;
  final Directory cache;
  final LinkService service;
  final String phonePem;

  LinkEnvironment get environment => LinkEnvironment(
    filesDir: files,
    cacheDir: cache,
    deviceName: 'Test Phone',
    certificatePem: phonePem,
    discover: () async => const [],
    allowLoopback: true,
  );

  static Future<_Env> make(
    String phonePem, {
    DiscoverPcs? discover,
  }) async {
    final root = await Directory.systemTemp.createTemp('tsumige-link-test');
    final files = Directory('${root.path}/files');
    final cache = Directory('${root.path}/cache');
    final service = LinkService(
      store: PairedPcStore(files),
      cache: LinkCache(cache),
      discover: discover ?? (() async => const []),
      allowLoopback: true,
    );
    return _Env._(
      files: files,
      cache: cache,
      service: service,
      phonePem: phonePem,
    );
  }
}

String _pairText(_FakePc fake) =>
    'tsumige://pair?v=1&a=127.0.0.1&p=${fake.port}'
    '&c=${_b64u(fake.certificateHash)}&t=${fake.token}';

void main() {
  late Directory certDir;
  late String phonePem;
  late Uint8List codeKey;
  const code = 'K7QX 3MPD';

  setUpAll(() async {
    certDir = await Directory.systemTemp.createTemp('tsumige-link-certs');
    await _FakePc.makeCert(certDir.path, 'a');
    await _FakePc.makeCert(certDir.path, 'b');
    await _FakePc.makeCert(certDir.path, 'phone');
    phonePem = await File('${certDir.path}/phone-cert.pem').readAsString();
    codeKey = PairingCodeCrypto.deriveKey(code);
  });

  Future<_FakePc> startFake({
    String cert = 'a',
    Map<String, String>? phones,
    List<Map<String, dynamic>>? games,
  }) => _FakePc.start(
    certPath: '${certDir.path}/$cert-cert.pem',
    keyPath: '${certDir.path}/$cert-key.pem',
    key: codeKey,
    token: _b64u(_randomBytes(32)),
    library: _library(
      games ??
          [
            _game(id: 'g1'),
            _game(id: 'g2', installed: false),
            _game(id: 'g3', refusal: 'Steam games cannot start.'),
          ],
    ),
    phones: phones,
  );

  group('pairing', () {
    test('pairs by text', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        final pc = await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        expect(pc.pcName, 'TestPC');
        expect(pc.streamHttpPort, 28089);
        expect(pc.streamHttpsPort, 28084);
        expect(pc.streamApp, 'Tsumige');
        expect(
          PairingCodeCrypto.sha256Bytes(pc.certificateDer),
          fake.certificateHash,
        );
        final stored = env.service.store.loadSync();
        expect(stored, isNotNull);
        expect(stored!.phoneId, 'p1');
        final refresh = await env.service.refreshLibrary();
        expect(refresh.library.pcName, 'TestPC');
        expect(refresh.online, isTrue);
        expect(refresh.library.games.map((g) => g.id), ['g1', 'g2', 'g3']);
      } finally {
        await fake.close();
      }
    });

    test('pairs by code', () async {
      final fake = await startFake();
      final env = await _Env.make(
        phonePem,
        discover: () async => [fake.address],
      );
      try {
        final pc = await env.service.pairWithCode(code, 'Test Phone', phonePem);
        expect(pc.pcName, 'TestPC');
        expect(env.service.store.loadSync(), isNotNull);
        final refresh = await env.service.refreshLibrary();
        expect(refresh.library.games.map((g) => g.id), ['g1', 'g2', 'g3']);
      } finally {
        await fake.close();
      }
    });

    test('a server with another certificate is refused before anything is sent', () async {
      final fake = await startFake(cert: 'b');
      final real = await startFake(cert: 'a');
      final env = await _Env.make(phonePem);
      try {
        final text = 'tsumige://pair?v=1&a=127.0.0.1&p=${fake.port}'
            '&c=${_b64u(real.certificateHash)}&t=${fake.token}';
        await expectLater(
          env.service.pairWithText(text, 'Test Phone', phonePem),
          throwsA(isA<LinkOffline>()),
        );
        expect(fake.requests, 0);
        expect(env.service.store.loadSync(), isNull);
      } finally {
        await fake.close();
        await real.close();
      }
    });

    test('a server that cannot prove the code stores nothing', () async {
      final fake = await startFake();
      fake.badProof = true;
      final env = await _Env.make(
        phonePem,
        discover: () async => [fake.address],
      );
      try {
        await expectLater(
          env.service.pairWithCode(code, 'Test Phone', phonePem),
          throwsA(isA<LinkError>()),
        );
        expect(env.service.store.loadSync(), isNull);
      } finally {
        await fake.close();
      }
      // A relay showing another certificate to the proof connection never sees HTTP there.
      SecurityContext relayContext(String name) => SecurityContext()
        ..useCertificateChain('${certDir.path}/$name-cert.pem')
        ..usePrivateKey('${certDir.path}/$name-key.pem');
      final tlsA = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        relayContext('a'),
      );
      final tlsSockets = <SecureSocket>[];
      tlsA.listen((SecureSocket secure) async {
        tlsSockets.add(secure);
        try {
          final buffer = BytesBuilder();
          await for (final chunk in secure.timeout(
            const Duration(seconds: 5),
          )) {
            buffer.add(chunk);
            if (utf8
                .decode(buffer.toBytes(), allowMalformed: true)
                .contains('\r\n\r\n')) {
              break;
            }
          }
          secure.write(
            'HTTP/1.1 401 Unauthorized\r\n'
            'Content-Length: 0\r\n'
            'Connection: keep-alive\r\n'
            '\r\n',
          );
          await secure.flush();
        } catch (_) {}
      }, onError: (_) {});
      final tlsB = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        relayContext('b'),
      );
      var relaySawHttp = false;
      tlsB.listen((SecureSocket secure) {
        secure.listen(
          (_) {
            relaySawHttp = true;
          },
          onError: (_) {},
          onDone: () {},
        );
      }, onError: (_) {});
      final relay = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final relaySockets = <Socket>[];
      void pipe(Socket a, Socket b) {
        var shut = false;
        void closeBoth() {
          if (shut) {
            return;
          }
          shut = true;
          try {
            a.destroy();
          } catch (_) {}
          try {
            b.destroy();
          } catch (_) {}
        }

        a.listen(b.add, onError: (_) => closeBoth(), onDone: closeBoth);
        b.listen(a.add, onError: (_) => closeBoth(), onDone: closeBoth);
      }

      var connections = 0;
      relay.listen(
        (Socket socket) {
          connections++;
          final target = connections == 1 ? tlsA.port : tlsB.port;
          relaySockets.add(socket);
          Socket.connect(
            InternetAddress.loopbackIPv4,
            target,
          ).then((Socket upstream) {
            relaySockets.add(upstream);
            pipe(socket, upstream);
          }).catchError((_) {});
        },
        onError: (_) {},
      );
      final relayEnv = await _Env.make(
        phonePem,
        discover: () async => ['127.0.0.1:${relay.port}'],
      );
      try {
        await expectLater(
          relayEnv.service.pairWithCode(code, 'Test Phone', phonePem),
          throwsA(isA<LinkError>()),
        );
        expect(relayEnv.service.store.loadSync(), isNull);
        await Future.delayed(const Duration(milliseconds: 200));
        expect(connections, 2);
        expect(relaySawHttp, isFalse);
      } finally {
        for (final socket in relaySockets) {
          try {
            socket.destroy();
          } catch (_) {}
        }
        for (final socket in tlsSockets) {
          try {
            socket.destroy();
          } catch (_) {}
        }
        await relay.close();
        await tlsA.close();
        await tlsB.close();
      }
    });
  });

  group('library', () {
    test('304 keeps the cache', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        final first = await env.service.refreshLibrary();
        expect(first.library.games.map((g) => g.id), ['g1', 'g2', 'g3']);
        final second = await env.service.refreshLibrary();
        expect(
          second.library.games.map((g) => g.id),
          first.library.games.map((g) => g.id),
        );
        fake.etag = 'etag-2';
        fake.library = _library([_game(id: 'g1')]);
        final third = await env.service.refreshLibrary();
        expect(third.library.games.map((g) => g.id), ['g1']);
        // Concurrent refreshes share one library request and both see its result.
        fake.etag = 'etag-3';
        fake.library = _library([_game(id: 'g1')]);
        final before = fake.requests;
        final pair = await Future.wait([
          env.service.refreshLibrary(),
          env.service.refreshLibrary(),
        ]);
        expect(pair[0].library.games.map((g) => g.id), ['g1']);
        expect(pair[1].library.games.map((g) => g.id), ['g1']);
        expect(fake.requests, before + 1);
        final cached = env.service.cache.loadSync();
        expect(cached, isNotNull);
        expect(cached!.etag, 'etag-3');
        expect(cached.library.games.map((g) => g.id), ['g1']);
      } finally {
        await fake.close();
      }
    });

    test('library stays readable with the server gone', () async {
      final fake = await startFake();
      final env = await _Env.make(
        phonePem,
        discover: () async => [fake.address],
      );
      final container = ProviderContainer(
        overrides: [linkEnvironmentProvider.overrideWithValue(env.environment)],
      );
      try {
        await container.read(pairedPcProvider.notifier).pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        await container.read(libraryProvider.notifier).refresh();
        var state = container.read(libraryProvider);
        expect(state.library, isNotNull);
        expect(state.online, isTrue);
        await fake.close();
        await container.read(libraryProvider.notifier).refresh();
        state = container.read(libraryProvider);
        expect(
          state.library!.games.map((g) => g.id),
          ['g1', 'g2', 'g3'],
        );
        expect(state.online, isFalse);
        expect(state.refreshing, isFalse);
      } finally {
        container.dispose();
      }
    });

    test('pairing starts a fresh library load', () async {
      final first = await startFake();
      final env = await _Env.make(phonePem);
      final container = ProviderContainer(
        overrides: [linkEnvironmentProvider.overrideWithValue(env.environment)],
      );
      try {
        expect(container.read(libraryProvider).library, isNull);
        await container.read(pairedPcProvider.notifier).pairWithText(
          _pairText(first),
          'Test Phone',
          phonePem,
        );
        var loaded = false;
        for (var i = 0; i < 100; i++) {
          final state = container.read(libraryProvider);
          if (state.library != null && !state.refreshing) {
            loaded = true;
            break;
          }
          await Future.delayed(const Duration(milliseconds: 50));
        }
        expect(loaded, isTrue);
        expect(
          container.read(libraryProvider).library!.games.map((g) => g.id),
          ['g1', 'g2', 'g3'],
        );
        first.unauthorized = true;
        await container.read(libraryProvider.notifier).refresh();
        expect(container.read(libraryProvider).notPaired, isTrue);
        final second = await startFake();
        try {
          await container.read(pairedPcProvider.notifier).pairWithText(
            _pairText(second),
            'Test Phone',
            phonePem,
          );
          loaded = false;
          for (var i = 0; i < 100; i++) {
            final state = container.read(libraryProvider);
            if (state.library != null &&
                !state.refreshing &&
                !state.notPaired) {
              loaded = true;
              break;
            }
            await Future.delayed(const Duration(milliseconds: 50));
          }
          expect(loaded, isTrue);
          expect(container.read(libraryProvider).notPaired, isFalse);
        } finally {
          await second.close();
        }
        await container.read(pairedPcProvider.notifier).forget();
        final cleared = container.read(libraryProvider);
        expect(cleared.library, isNull);
        expect(cleared.notPaired, isFalse);
      } finally {
        container.dispose();
        await first.close();
      }
    });

    test('an address change is found through discover', () async {
      final first = await startFake();
      final env = await _Env.make(phonePem);
      var secondAddress = '';
      var thirdAddress = '';
      var discoverCalls = 0;
      final searching = LinkService(
        store: env.service.store,
        cache: env.service.cache,
        discover: () async {
          discoverCalls++;
          if (thirdAddress.isNotEmpty) {
            return [thirdAddress];
          }
          if (secondAddress.isNotEmpty) {
            return [secondAddress];
          }
          return const [];
        },
        allowLoopback: true,
      );
      try {
        await env.service.pairWithText(
          _pairText(first),
          'Test Phone',
          phonePem,
        );
        final phones = first.phones;
        await first.close();
        final second = await _FakePc.start(
          certPath: '${certDir.path}/a-cert.pem',
          keyPath: '${certDir.path}/a-key.pem',
          key: codeKey,
          token: first.token,
          library: _library([_game(id: 'g1')]),
          phones: phones,
        );
        secondAddress = second.address;
        try {
          final refresh = await searching.refreshLibrary();
          expect(refresh.online, isTrue);
          expect(refresh.library.games.map((g) => g.id), ['g1']);
          expect(searching.store.loadSync()!.port, second.port);
        } finally {
          await second.close();
        }
        // Offline covers return null without searching; one shared search serves the refresh.
        final third = await _FakePc.start(
          certPath: '${certDir.path}/a-cert.pem',
          keyPath: '${certDir.path}/a-key.pem',
          key: codeKey,
          token: first.token,
          library: _library([_game(id: 'g1')]),
          phones: phones,
        );
        thirdAddress = third.address;
        discoverCalls = 0;
        try {
          final pending = await Future.wait([
            for (var i = 0; i < 10; i++)
              searching.artFile('g1', ArtKind.cover256, 'cover-v1'),
            searching.refreshLibrary(),
          ]);
          for (var i = 0; i < 10; i++) {
            expect(pending[i], isNull);
          }
          final found = pending[10] as LibraryRefresh;
          expect(found.library.games.map((g) => g.id), ['g1']);
          expect(discoverCalls, 1);
          final cover = await searching.artFile(
            'g1',
            ArtKind.cover256,
            'cover-v1',
          );
          expect(cover, isNotNull);
          expect(await cover!.exists(), isTrue);
        } finally {
          await third.close();
        }
      } finally {
        await first.close();
      }
    });

    test('a late rediscovery never restores a forgotten pairing', () async {
      final first = await startFake();
      final env = await _Env.make(phonePem);
      final gate = Completer<List<String>>();
      final searching = LinkService(
        store: env.service.store,
        cache: env.service.cache,
        discover: () => gate.future,
        allowLoopback: true,
      );
      try {
        await env.service.pairWithText(
          _pairText(first),
          'Test Phone',
          phonePem,
        );
        final phones = first.phones;
        await first.close();
        final second = await _FakePc.start(
          certPath: '${certDir.path}/a-cert.pem',
          keyPath: '${certDir.path}/a-key.pem',
          key: codeKey,
          token: first.token,
          library: _library([_game(id: 'g1')]),
          phones: phones,
        );
        try {
          final pending = searching.refreshLibrary();
          await env.service.forget();
          gate.complete([second.address]);
          final refresh = await pending;
          expect(refresh.online, isTrue);
          expect(env.service.store.loadSync(), isNull);
          expect(env.service.cache.loadSync(), isNull);
        } finally {
          await second.close();
        }
      } finally {
        if (!gate.isCompleted) gate.complete(const []);
      }
    });

    test('library resolves user and vndb tags', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        fake.etag = 'etag-tags';
        fake.library = _library(
          [
            _game(id: 'g1', userTags: ['Cozy', 'Short'], vndbTags: [0, 7]),
            _game(id: 'g2'),
          ],
          vndbTags: [
            ['Romance', 2],
            ['Horror', 1],
          ],
        );
        final refresh = await env.service.refreshLibrary();
        expect(refresh.library.vndbTags, [('Romance', 2), ('Horror', 1)]);
        final tagged =
            refresh.library.games.firstWhere((g) => g.id == 'g1');
        expect(tagged.userTags, ['Cozy', 'Short']);
        expect(tagged.vndbTags, ['Romance']);
        final plain =
            refresh.library.games.firstWhere((g) => g.id == 'g2');
        expect(plain.userTags, isEmpty);
        expect(plain.vndbTags, isEmpty);
      } finally {
        await fake.close();
      }
    });

    test('a broken game entry is skipped', () async {
      final fake = await startFake(
        games: [
          _game(id: 'g1'),
          {'id': 'broken'},
          {'id': 7, 'title': 'Wrong types'},
          {'title': 'No id at all'},
        ],
      );
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        final refresh = await env.service.refreshLibrary();
        expect(refresh.library.games.map((g) => g.id), ['g1']);
        final game = refresh.library.games.single;
        expect(game.developers, ['Dev One']);
        expect(game.coverAlignment!.x, 0.5);
        expect(game.installed, isTrue);
        expect(refresh.library.groups.single.memberIds, ['g1']);
      } finally {
        await fake.close();
      }
    });
  });

  group('errors', () {
    test('offline', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        await fake.close();
        await expectLater(
          env.service.choose('g1'),
          throwsA(isA<LinkOffline>()),
        );
      } finally {
        await fake.close();
      }
    });

    test('not paired', () async {
      final fake = await startFake();
      fake.unauthorized = true;
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        await expectLater(env.service.status(), throwsA(isA<LinkNotPaired>()));
        expect(env.service.store.loadSync(), isNotNull);
      } finally {
        await fake.close();
      }
    });

    test('code expired', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        final text = 'tsumige://pair?v=1&a=127.0.0.1&p=${fake.port}'
            '&c=${_b64u(fake.certificateHash)}&t=${_b64u(_randomBytes(32))}';
        await expectLater(
          env.service.pairWithText(text, 'Test Phone', phonePem),
          throwsA(isA<LinkCodeExpired>()),
        );
        expect(env.service.store.loadSync(), isNull);
      } finally {
        await fake.close();
      }
    });

    test('already running', () async {
      final fake = await startFake();
      fake.running = {'gameId': 'g1', 'onPhone': true};
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        LinkError? error;
        try {
          await env.service.choose('g1');
        } on LinkError catch (e) {
          error = e;
        }
        expect(error, isA<LinkAlreadyRunning>());
        final running = error as LinkAlreadyRunning;
        expect(running.gameId, 'g1');
        expect(running.onPhone, isTrue);
        await env.service.quit('g1');
        await expectLater(
          env.service.quit('g1'),
          throwsA(isA<LinkFailed>()),
        );
        fake.unauthorized = true;
        await expectLater(
          env.service.quit('g1'),
          throwsA(isA<LinkNotPaired>()),
        );
      } finally {
        await fake.close();
      }
    });

    test('not playable', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        LinkError? error;
        try {
          await env.service.choose('g3');
        } on LinkError catch (e) {
          error = e;
        }
        expect(error, isA<LinkNotPlayable>());
        expect((error as LinkNotPlayable).message, isNotEmpty);
      } finally {
        await fake.close();
      }
    });

    test('failed', () async {
      final fake = await startFake();
      final env = await _Env.make(phonePem);
      try {
        await env.service.pairWithText(
          _pairText(fake),
          'Test Phone',
          phonePem,
        );
        await expectLater(
          env.service.choose('nope'),
          throwsA(isA<LinkFailed>()),
        );
        // Any parse problem on a strange QR code is LinkFailed.
        expect(
          () => PairingInfo.parse(
            'tsumige://pair?v=%FF',
            allowLoopback: true,
          ),
          throwsA(isA<LinkFailed>()),
        );
        // A broken library answer is LinkFailed, not a raw format error.
        fake.libraryRaw = Uint8List.fromList(utf8.encode('not json{'));
        await expectLater(
          env.service.refreshLibrary(),
          throwsA(isA<LinkFailed>()),
        );
        fake.libraryRaw = null;
        // A cache write failure still shows the library that arrived.
        final blocker = File('${env.cache.path}/blocker');
        await blocker.create(recursive: true);
        final noCache = LinkService(
          store: env.service.store,
          cache: LinkCache(Directory(blocker.path)),
          discover: () async => const [],
          allowLoopback: true,
        );
        final refresh = await noCache.refreshLibrary();
        expect(
          refresh.library.games.map((g) => g.id),
          ['g1', 'g2', 'g3'],
        );
      } finally {
        await fake.close();
      }
    });
  });

  group('art cache', () {
    test('cover and background of different versions coexist', () async {
      final root = await Directory.systemTemp.createTemp('tsumige-art-cache');
      final cache = LinkCache(root);
      await cache.saveArt(
        'g1',
        ArtKind.cover512,
        'cover-v1',
        Uint8List.fromList([1, 2, 3]),
      );
      await cache.saveArt(
        'g1',
        ArtKind.background,
        'bg-v1',
        Uint8List.fromList([4, 5, 6]),
      );
      expect(
        await cache.artFile('g1', ArtKind.cover512, 'cover-v1').exists(),
        isTrue,
      );
      expect(
        await cache.artFile('g1', ArtKind.background, 'bg-v1').exists(),
        isTrue,
      );
      await cache.saveArt(
        'g1',
        ArtKind.cover512,
        'cover-v2',
        Uint8List.fromList([7, 8, 9]),
      );
      expect(
        await cache.artFile('g1', ArtKind.cover512, 'cover-v2').exists(),
        isTrue,
      );
      expect(
        await cache.artFile('g1', ArtKind.cover512, 'cover-v1').exists(),
        isFalse,
      );
      expect(
        await cache.artFile('g1', ArtKind.background, 'bg-v1').exists(),
        isTrue,
      );
    });
  });
}

