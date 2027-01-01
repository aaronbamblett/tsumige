// Copyright (c) Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../features/library/domain/cover_source.dart';
import '../features/library/domain/library_query.dart';
import '../features/library/domain/vndb_markup.dart';
import 'atomic_write.dart';
import 'model.dart';
import 'paths.dart';
import 'phone_host.dart';

const int _maxBodyBytes = 16 * 1024;
const int _maxDrainedBytes = 1024 * 1024;
const Duration _pairingLifetime = Duration(minutes: 5);
const int _maxWrongTokens = 5;
const int _maxConnections = 32;
const Duration _idleTimeout = Duration(seconds: 30);
const Duration _defaultBodyTimeout = Duration(seconds: 10);
const String _streamApp = 'Tsumige';
const String _pairSalt = 'tsumige-pair-v1';
const int _pairRounds = 200000;
const int _pairKeyLength = 32;
const String _manualAlphabet = 'ABCDEFGHJKMNPQRSTVWXYZ23456789';

class PhoneLibraryData {
  PhoneLibraryData({
    required this.games,
    required this.groups,
    required this.installed,
    required this.runningId,
    required this.runningOnPhone,
  });

  final List<Game> games;
  final List<GameGroup> groups;
  final Map<String, bool> installed;
  final String? runningId;
  final bool runningOnPhone;
}

abstract class PhoneLinkLibrary {
  Future<PhoneLibraryData> read();

  Future<File?> art(Game game, {required bool background, required int width});

  String? refusal(Game game);

  Future<void> choose(String gameId);

  Future<bool> quit(String gameId);

  Future<bool> shown();
}

abstract class PhoneLinkPhones {
  Future<PhoneDevice> add(String name, String certificatePem);

  Future<void> remove(String id);
}

class PairingCode {
  PairingCode({
    required this.text,
    required this.manual,
    required this.expiresAt,
  });

  final String text;
  final String manual;
  final DateTime expiresAt;
}

class _Pairing {
  _Pairing({
    required this.token,
    required this.code,
    required this.key,
    required this.expiresAt,
  });

  final String token;
  final String code;
  final Future<List<int>> key;
  final DateTime expiresAt;
}

/// An answer the server sends on purpose: status, error code and extra fields.
class _HttpError implements Exception {
  const _HttpError(this.status, this.code, [this.extra = const {}]);

  final int status;
  final String code;
  final Map<String, Object?> extra;
}

/// The server destroyed a connection while its body was still arriving.
class _BodyDropped implements Exception {
  const _BodyDropped();
}

/// PBKDF2 with HMAC-SHA256. Public so tests can check it against a vector.
List<int> pbkdf2HmacSha256(
  List<int> password,
  List<int> salt,
  int rounds,
  int dkLength,
) {
  final out = <int>[];
  var block = 1;
  while (out.length < dkLength) {
    var u = Hmac(sha256, password).convert([
      ...salt,
      block >> 24 & 0xFF,
      block >> 16 & 0xFF,
      block >> 8 & 0xFF,
      block & 0xFF,
    ]).bytes;
    final x = List<int>.from(u);
    for (var i = 1; i < rounds; i++) {
      u = Hmac(sha256, password).convert(u).bytes;
      for (var j = 0; j < x.length; j++) {
        x[j] ^= u[j];
      }
    }
    out.addAll(x);
    block++;
  }
  return out.sublist(0, dkLength);
}

/// The pairing key for a manual code, without separators.
List<int> pairingKey(String code) => pbkdf2HmacSha256(
      utf8.encode(code),
      utf8.encode(_pairSalt),
      _pairRounds,
      _pairKeyLength,
    );

/// A manual code as the user may type it: case, spaces and dashes ignored.
String normalizeManualCode(String input) =>
    input.toUpperCase().replaceAll(RegExp(r'[ \-]'), '');

/// The pairing key for one code, derived off the event loop. Top-level so
/// the closure sent to the isolate never captures the server.
Future<List<int>> _derivePairingKey(String code) =>
    Isolate.run(() => pairingKey(code));

String _base64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

bool _constantTimeEquals(List<int> a, List<int> b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < a.length && i < b.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

List<int> _pairProof(
  List<int> key,
  String tag,
  List<int> serverHash,
  List<int> phoneHash,
  List<int> nonce,
) {
  return Hmac(sha256, key).convert([
    ...utf8.encode(tag),
    ...serverHash,
    ...phoneHash,
    ...nonce,
  ]).bytes;
}

ContentType _artContentType(String path) {
  switch (p.extension(path).toLowerCase()) {
    case '.png':
      return ContentType('image', 'png');
    case '.jpg':
    case '.jpeg':
      return ContentType('image', 'jpeg');
    case '.gif':
      return ContentType('image', 'gif');
    default:
      return ContentType('image', 'webp');
  }
}

bool _matches(List<String> segments, List<String> pattern) {
  if (segments.length != pattern.length) return false;
  for (var i = 0; i < segments.length; i++) {
    if (segments[i] != pattern[i]) return false;
  }
  return true;
}

class PhoneLink {
  PhoneLink({
    required this.dir,
    required this.library,
    required this.phones,
    required this.pcName,
    DateTime Function()? clock,
    Random? random,
    Duration? bodyTimeout,
  })  : clock = clock ?? (() => DateTime.now().toUtc()),
        random = random ?? Random.secure(),
        bodyTimeout = bodyTimeout ?? _defaultBodyTimeout;

  static const port = 28070;

  final DataDir dir;
  final PhoneLinkLibrary library;
  final PhoneLinkPhones phones;
  final String Function() pcName;
  final DateTime Function() clock;
  final Random random;
  final Duration bodyTimeout;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  String? _address;
  List<int>? _certDer;
  String? _certHash;
  _Pairing? _pairing;
  int _wrongTokens = 0;
  Future<void> _tail = Future<void>.value();
  final Map<String, Future<bool>> _quitInFlight = {};
  final StreamController<PhoneDevice> _paired =
      StreamController<PhoneDevice>.broadcast();

  bool get isRunning => _server != null;

  Stream<PhoneDevice> get paired => _paired.stream;

  File get _linkFile => File(p.join(dir.root, 'phone', 'link.json'));

  File get _certificateFile => phoneCertificateFile(dir);

  File get _privateKeyFile => phonePrivateKeyFile(dir);

  /// Every change to the phones file runs through here, so a pairing can
  /// never read between another phone's read and write and bring it back.
  Future<T> _enqueue<T>(Future<T> Function() work) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await work());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  Future<void> start(String address, {int port = PhoneLink.port}) async {
    if (_server != null) {
      throw const PhoneHostException('The phone link is already running.');
    }
    final parsed = InternetAddress.tryParse(address);
    if (parsed == null || parsed.rawAddress.every((byte) => byte == 0)) {
      throw const PhoneHostException('The phone link could not be started.');
    }
    final String certPem;
    final String keyPem;
    try {
      certPem = await _certificateFile.readAsString();
      keyPem = await _privateKeyFile.readAsString();
    } catch (_) {
      throw const PhoneHostException('The phone link could not be started.');
    }
    final der = singleCertificateDer(certPem);
    if (der == null) {
      throw const PhoneHostException('The phone link could not be started.');
    }
    final context = SecurityContext();
    try {
      context.minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;
      context.useCertificateChainBytes(utf8.encode(certPem));
      context.usePrivateKeyBytes(utf8.encode(keyPem));
    } catch (_) {
      throw const PhoneHostException('The phone link could not be started.');
    }
    final HttpServer server;
    try {
      server = await HttpServer.bindSecure(address, port, context);
    } catch (_) {
      throw const PhoneHostException('The phone link could not be started.');
    }
    server.idleTimeout = _idleTimeout;
    _certDer = der;
    _certHash = _base64(sha256.convert(der).bytes);
    _address = address;
    _server = server;
    _subscription = server.listen(_serve, onError: (_) {});
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _address = null;
    _certDer = null;
    _certHash = null;
    await _subscription?.cancel();
    _subscription = null;
    if (server != null) await server.close(force: true);
  }

  PairingCode newPairingCode() {
    final server = _server;
    final address = _address;
    final certHash = _certHash;
    if (server == null || address == null || certHash == null) {
      throw const PhoneHostException('The phone link is not running.');
    }
    final token = _base64(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    final code = String.fromCharCodes(
      List<int>.generate(
        8,
        (_) => _manualAlphabet.codeUnitAt(
          random.nextInt(_manualAlphabet.length),
        ),
      ),
    );
    final expiresAt = clock().add(_pairingLifetime);
    final key = _derivePairingKey(code);
    _pairing = _Pairing(token: token, code: code, key: key, expiresAt: expiresAt);
    _wrongTokens = 0;
    return PairingCode(
      text: 'tsumige://pair?v=1&a=$address&p=${server.port}'
          '&c=$certHash&t=$token',
      manual: '${code.substring(0, 4)} ${code.substring(4)}',
      expiresAt: expiresAt,
    );
  }

  void cancelPairingCode() {
    _pairing = null;
  }

  Future<void> removePhone(String id) {
    return _enqueue(() async {
      final entries = await _readLinkEntries();
      entries.removeWhere((entry) => entry['id'] == id);
      await _writeLinkEntries(entries);
      await phones.remove(id);
    });
  }

  Future<List<Map<String, Object?>>> _readLinkEntries() async {
    try {
      final decoded = jsonDecode(await _linkFile.readAsString());
      if (decoded is! Map) return [];
      final stored = decoded['phones'];
      if (stored is! List) return [];
      final entries = <Map<String, Object?>>[];
      for (final entry in stored) {
        if (entry is Map) {
          try {
            entries.add(Map<String, Object?>.from(entry));
          } catch (_) {}
        }
      }
      return entries;
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeLinkEntries(List<Map<String, Object?>> entries) async {
    await _linkFile.parent.create(recursive: true);
    try {
      await writeFileAtomically(
        _linkFile,
        jsonEncode({'phones': entries}),
        prepare: (tmp) async {
          final chmod = await Process.run('chmod', ['600', tmp.path]);
          if (chmod.exitCode != 0) {
            throw ProcessException('chmod', ['600', tmp.path]);
          }
        },
      );
    } catch (_) {
      throw const PhoneHostException('The phone link could not save a phone.');
    }
  }

  String _newSecret() {
    return _base64(List<int>.generate(32, (_) => random.nextInt(256)));
  }

  Future<void> _sendJson(
    HttpRequest request,
    int status,
    Map<String, Object?> data,
  ) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.write(jsonEncode(data));
    await response.close();
  }

  Future<void> _serve(HttpRequest request) async {
    if ((_server?.connectionsInfo().active ?? 1) > _maxConnections) {
      try {
        await _sendJson(
          request,
          HttpStatus.serviceUnavailable,
          {'error': 'busy'},
        );
      } catch (_) {}
      return;
    }
    try {
      await _route(request);
    } on _BodyDropped {
      return;
    } on _HttpError catch (error) {
      try {
        await _sendJson(request, error.status, {
          'error': error.code,
          ...error.extra,
        });
      } catch (_) {}
    } catch (_) {
      debugPrint('phone link request failed');
      try {
        await _sendJson(request, HttpStatus.internalServerError, {
          'error': 'failed',
        });
      } catch (_) {}
    }
  }

  Future<bool> _serveIf(
    HttpRequest request,
    List<String> segments,
    List<String> pattern,
    String method,
    Future<void> Function() serve,
  ) async {
    if (!_matches(segments, pattern)) return false;
    if (request.method != method) {
      throw const _HttpError(HttpStatus.methodNotAllowed, 'method-not-allowed');
    }
    await serve();
    return true;
  }

  Future<void> _route(HttpRequest request) async {
    List<String> segments;
    try {
      segments = [
        for (final part in request.uri.pathSegments)
          if (part.isNotEmpty) part,
      ];
    } catch (_) {
      segments = const ['v1', 'unknown-path'];
    }
    final pairPath = _matches(segments, const ['v1', 'pair']);
    final pairCodePath = _matches(segments, const ['v1', 'pair-code']);
    if (!pairPath && !pairCodePath && !await _isPaired(request)) {
      throw const _HttpError(HttpStatus.unauthorized, 'not-paired');
    }
    if (await _serveIf(
      request,
      segments,
      const ['v1', 'pair'],
      'POST',
      () => _servePair(request),
    )) {
      return;
    }
    if (await _serveIf(
      request,
      segments,
      const ['v1', 'pair-code'],
      'POST',
      () => _servePairCode(request),
    )) {
      return;
    }
    if (await _serveIf(
      request,
      segments,
      const ['v1', 'library'],
      'GET',
      () => _serveLibrary(request),
    )) {
      return;
    }
    if (await _serveIf(
      request,
      segments,
      const ['v1', 'status'],
      'GET',
      () => _serveStatus(request),
    )) {
      return;
    }
    if (await _serveIf(
      request,
      segments,
      const ['v1', 'play'],
      'POST',
      () => _servePlay(request),
    )) {
      return;
    }
    if (await _serveIf(
      request,
      segments,
      const ['v1', 'quit'],
      'POST',
      () => _serveQuit(request),
    )) {
      return;
    }
    if (segments.length >= 4 &&
        segments[0] == 'v1' &&
        segments[1] == 'art' &&
        (segments[2] == 'cover' || segments[2] == 'background')) {
      if (request.method != 'GET') {
        throw const _HttpError(HttpStatus.methodNotAllowed, 'method-not-allowed');
      }
      await _serveArt(
        request,
        background: segments[2] == 'background',
        id: segments.sublist(3).join('/'),
      );
      return;
    }
    throw const _HttpError(HttpStatus.notFound, 'not-found');
  }

  Future<bool> _isPaired(HttpRequest request) async {
    var id = '';
    var secret = '';
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header != null && header.startsWith('Bearer ')) {
      final token = header.substring('Bearer '.length);
      final dot = token.indexOf('.');
      if (dot > 0 && dot < token.length - 1) {
        id = token.substring(0, dot);
        secret = token.substring(dot + 1);
      }
    }
    final entries = await _readLinkEntries();
    String? expected;
    for (final entry in entries) {
      if (entry['id'] == id && entry['secretHash'] is String) {
        expected = entry['secretHash'] as String;
      }
    }
    final actual = sha256.convert(utf8.encode(secret)).toString();
    if (expected == null) {
      _constantTimeEquals(utf8.encode(actual), List<int>.filled(64, 48));
      return false;
    }
    return _constantTimeEquals(utf8.encode(actual), utf8.encode(expected));
  }

  Future<void> _drop(HttpRequest request) async {
    try {
      await request.response.detachSocket().then((socket) {
        socket.destroy();
      });
    } catch (_) {}
  }

  Future<List<int>> _readBody(HttpRequest request) async {
    final out = <int>[];
    var total = 0;
    var tooLarge = false;
    try {
      await Future<void>(() async {
        await for (final chunk in request) {
          total += chunk.length;
          if (total > _maxDrainedBytes) {
            await _drop(request);
            throw const _BodyDropped();
          }
          if (!tooLarge) {
            out.addAll(chunk);
            if (out.length > _maxBodyBytes) {
              tooLarge = true;
              out.clear();
            }
          }
        }
      }).timeout(bodyTimeout);
    } on TimeoutException {
      await _drop(request);
      throw const _BodyDropped();
    }
    if (tooLarge) {
      throw const _HttpError(413, 'too-large');
    }
    return out;
  }

  Future<Map<String, Object?>> _readJsonBody(HttpRequest request) async {
    final bytes = await _readBody(request);
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, Object?>) return decoded;
    } catch (_) {}
    throw const _HttpError(HttpStatus.badRequest, 'bad-request');
  }

  void _spendPairing(_Pairing pairing) {
    if (!identical(_pairing, pairing)) {
      throw const _HttpError(HttpStatus.forbidden, 'code-expired');
    }
    _pairing = null;
  }

  void _countWrongToken(_Pairing pairing) {
    if (identical(_pairing, pairing) &&
        !clock().isAfter(pairing.expiresAt)) {
      _wrongTokens++;
      if (_wrongTokens >= _maxWrongTokens) _pairing = null;
    }
  }

  Future<void> _servePair(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final token = body['token'];
    final name = body['name'];
    final certificate = body['certificate'];
    if (token is! String || name is! String || certificate is! String) {
      throw const _HttpError(HttpStatus.badRequest, 'bad-request');
    }
    final pairing = _pairing;
    final now = clock();
    if (pairing == null ||
        now.isAfter(pairing.expiresAt) ||
        !_constantTimeEquals(utf8.encode(token), utf8.encode(pairing.token))) {
      if (pairing != null) _countWrongToken(pairing);
      throw const _HttpError(HttpStatus.forbidden, 'code-expired');
    }
    _spendPairing(pairing);
    await _storeAndAnswer(request, name, certificate);
  }

  Future<void> _servePairCode(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final name = body['name'];
    final certificate = body['certificate'];
    final nonceText = body['nonce'];
    final proofText = body['proof'];
    if (name is! String ||
        certificate is! String ||
        nonceText is! String ||
        proofText is! String) {
      throw const _HttpError(HttpStatus.badRequest, 'bad-request');
    }
    final phoneDer = singleCertificateDer(certificate);
    final List<int> nonce;
    final List<int> proof;
    try {
      nonce = base64Url.decode(base64Url.normalize(nonceText));
      proof = base64Url.decode(base64Url.normalize(proofText));
    } catch (_) {
      throw const _HttpError(HttpStatus.badRequest, 'bad-request');
    }
    if (phoneDer == null || nonce.length != 16 || proof.length != 32) {
      throw const _HttpError(HttpStatus.badRequest, 'bad-request');
    }
    final pairing = _pairing;
    if (pairing == null || clock().isAfter(pairing.expiresAt)) {
      throw const _HttpError(HttpStatus.forbidden, 'code-expired');
    }
    final key = await pairing.key;
    if (!identical(_pairing, pairing) ||
        clock().isAfter(pairing.expiresAt)) {
      throw const _HttpError(HttpStatus.forbidden, 'code-expired');
    }
    final certDer = _certDer;
    if (certDer == null) {
      throw const _HttpError(HttpStatus.forbidden, 'code-expired');
    }
    final serverHash = sha256.convert(certDer).bytes;
    final phoneHash = sha256.convert(phoneDer).bytes;
    final expected = _pairProof(key, 'phone', serverHash, phoneHash, nonce);
    if (!_constantTimeEquals(proof, expected)) {
      _countWrongToken(pairing);
      throw const _HttpError(HttpStatus.forbidden, 'code-expired');
    }
    _spendPairing(pairing);
    final replyProof = _base64(_pairProof(key, 'pc', serverHash, phoneHash, nonce));
    await _storeAndAnswer(request, name, certificate, proof: replyProof);
  }

  Future<void> _storeAndAnswer(
    HttpRequest request,
    String name,
    String certificate, {
    String? proof,
  }) async {
    final PhoneDevice device;
    try {
      device = await phones.add(cleanPhoneName(name), certificate);
    } catch (_) {
      throw const _HttpError(HttpStatus.internalServerError, 'pair-failed');
    }
    final secret = _newSecret();
    await _enqueue(() async {
      final entries = await _readLinkEntries();
      entries.removeWhere((entry) => entry['id'] == device.id);
      entries.add({
        'id': device.id,
        'secretHash': sha256.convert(utf8.encode(secret)).toString(),
        'addedAt': clock().toUtc().toIso8601String(),
      });
      try {
        await _writeLinkEntries(entries);
      } catch (_) {
        throw const _HttpError(HttpStatus.internalServerError, 'pair-failed');
      }
    });
    _paired.add(device);
    final answer = <String, Object?>{
      'phoneId': device.id,
      'secret': secret,
      'pcName': pcName(),
      'stream': {
        'httpPort': PhoneHost.phonePort,
        'httpsPort': PhoneHost.phoneHttpsPort,
        'app': _streamApp,
      },
    };
    if (proof != null) answer['proof'] = proof;
    await _sendJson(request, HttpStatus.ok, answer);
  }

  Map<String, Object?> _runningBody(PhoneLibraryData snapshot) {
    return {
      'running': snapshot.runningId == null
          ? null
          : {
              'gameId': snapshot.runningId,
              'onPhone': snapshot.runningOnPhone,
            },
    };
  }

  Future<String?> _artVersion(Game game, {required bool background}) async {
    final file = await library.art(game, background: background, width: 256);
    if (file == null) return null;
    try {
      return artVersionOf(file.path);
    } catch (_) {
      return null;
    }
  }

  List<Object?>? _alignment(Alignment? alignment) {
    if (alignment == null) return null;
    return [alignment.x, alignment.y];
  }

  Future<Map<String, Object?>> _gameBody(
    Game game,
    PhoneLibraryData snapshot,
    Map<String, int> vndbTagIndexes,
  ) async {
    final cover = await _artVersion(game, background: false);
    final background = await _artVersion(game, background: true);
    final tags = game.vndbTags.where((tag) => tag.spoiler == 0).toList()
      ..sort((a, b) => b.rating.compareTo(a.rating));
    final vndbIndexes = <int>[];
    final seenIndexes = <int>{};
    for (final tag in game.vndbTags) {
      final lower = tag.name.toLowerCase();
      if (!matchesVndbTag(tag, lower)) continue;
      final index = vndbTagIndexes[lower];
      if (index == null || !seenIndexes.add(index)) continue;
      vndbIndexes.add(index);
    }
    return {
      'id': game.id,
      'title': game.title,
      'originalTitle': game.vndbOriginalTitle,
      'cover': cover,
      'coverAlignment': _alignment(game.coverAlignment),
      'background': background,
      'backgroundAlignment': _alignment(game.backgroundAlignment),
      'rating': game.vndbRating,
      'votes': game.vndbVotecount,
      'released': game.released,
      'lengthMinutes': game.lengthMinutes,
      'developers': [for (final developer in game.developers) developer.name],
      'language': languageName(game.originalLanguage),
      'description': vndbPlainText(game.description),
      'tags': [for (final tag in tags.take(12)) tag.name],
      'userTags': game.tags,
      'vndbTags': vndbIndexes,
      'status': game.playStatus?.label,
      'favourite': game.favourite,
      'adult': game.isAdult,
      'playtimeSeconds': game.totalPlaytimeSeconds,
      'lastPlayedAt': game.lastPlayedAt?.toUtc().toIso8601String(),
      'addedAt': game.addedAt.toUtc().toIso8601String(),
      'installed': snapshot.installed[game.id] ?? true,
      'refusal': library.refusal(game),
    };
  }

  Future<void> _serveLibrary(HttpRequest request) async {
    final PhoneLibraryData snapshot = await library.read();
    final vndbCounts = vndbTagCounts(snapshot.games);
    final vndbTagIndexes = <String, int>{
      for (var i = 0; i < vndbCounts.length; i++)
        vndbCounts[i].$1.toLowerCase(): i,
    };
    final games = <Map<String, Object?>>[];
    for (final game in snapshot.games) {
      games.add(await _gameBody(game, snapshot, vndbTagIndexes));
    }
    final bytes = utf8.encode(jsonEncode({
      'pcName': pcName(),
      'running': _runningBody(snapshot)['running'],
      'games': games,
      'vndbTags': [
        for (final entry in vndbCounts) [entry.$1, entry.$2],
      ],
      'groups': [
        for (final group in snapshot.groups)
          {
            'id': group.id,
            'name': group.name,
            'memberIds': group.memberIds,
          },
      ],
    }));
    final etag = sha256.convert(bytes).toString();
    if (request.headers.value('if-none-match') == etag) {
      final response = request.response;
      response.statusCode = HttpStatus.notModified;
      response.headers.set('etag', etag);
      await response.close();
      return;
    }
    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('etag', etag);
    response.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }

  Future<void> _serveStatus(HttpRequest request) async {
    final PhoneLibraryData snapshot = await library.read();
    final runningId = snapshot.runningId;
    if (runningId == null) {
      await _sendJson(request, HttpStatus.ok, const {
        'running': null,
      });
      return;
    }
    var ready = true;
    if (snapshot.runningOnPhone) {
      try {
        ready = await library.shown();
      } catch (_) {
        ready = false;
      }
    }
    await _sendJson(request, HttpStatus.ok, {
      'running': {
        'gameId': runningId,
        'onPhone': snapshot.runningOnPhone,
        'ready': ready,
      },
    });
  }

  Future<void> _servePlay(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final gameId = body['gameId'];
    if (gameId is! String) {
      throw const _HttpError(HttpStatus.badRequest, 'bad-request');
    }
    final PhoneLibraryData snapshot = await library.read();
    Game? game;
    for (final candidate in snapshot.games) {
      if (candidate.id == gameId) game = candidate;
    }
    if (game == null) {
      throw const _HttpError(HttpStatus.notFound, 'not-found');
    }
    if (snapshot.runningId != null) {
      if (snapshot.runningId == gameId && snapshot.runningOnPhone) {
        await library.choose(gameId);
        await _sendNoContent(request);
        return;
      }
      throw _HttpError(HttpStatus.conflict, 'already-running', {
        'gameId': snapshot.runningId,
        'onPhone': snapshot.runningOnPhone,
      });
    }
    if (!(snapshot.installed[gameId] ?? true)) {
      throw const _HttpError(HttpStatus.conflict, 'not-playable', {
        'message': 'This game is not installed.',
      });
    }
    if (library.refusal(game) case final refusal?) {
      throw _HttpError(HttpStatus.conflict, 'not-playable', {
        'message': refusal,
      });
    }
    await library.choose(gameId);
    await _sendNoContent(request);
  }

  Future<void> _sendNoContent(HttpRequest request) async {
    final response = request.response;
    response.statusCode = HttpStatus.noContent;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    await response.close();
  }

  Future<void> _serveQuit(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final gameId = body['gameId'];
    if (gameId is! String) {
      throw const _HttpError(HttpStatus.badRequest, 'bad-request');
    }
    final PhoneLibraryData snapshot = await library.read();
    if (snapshot.runningId == null) {
      await _sendNoContent(request);
      return;
    }
    if (snapshot.runningId != gameId || !snapshot.runningOnPhone) {
      throw const _HttpError(HttpStatus.conflict, 'not-on-phone');
    }
    final inFlight = _quitInFlight[gameId];
    final bool ok;
    if (inFlight != null) {
      ok = await inFlight;
    } else {
      final call = library.quit(gameId);
      _quitInFlight[gameId] = call;
      try {
        ok = await call;
      } finally {
        _quitInFlight.remove(gameId);
      }
    }
    if (!ok) {
      throw const _HttpError(HttpStatus.internalServerError, 'quit-failed');
    }
    await _sendNoContent(request);
  }

  Future<void> _serveArt(
    HttpRequest request, {
    required bool background,
    required String id,
  }) async {
    var width = 256;
    if (!background) {
      String? rawWidth;
      try {
        rawWidth = request.uri.queryParameters['w'];
      } catch (_) {
        rawWidth = null;
      }
      final parsed = int.tryParse(rawWidth ?? '');
      if (parsed != 256 && parsed != 512) {
        throw const _HttpError(HttpStatus.badRequest, 'bad-request');
      }
      width = parsed!;
    }
    final PhoneLibraryData snapshot = await library.read();
    Game? game;
    for (final candidate in snapshot.games) {
      if (candidate.id == id) game = candidate;
    }
    if (game == null || id.isEmpty) {
      throw const _HttpError(HttpStatus.notFound, 'not-found');
    }
    final file = await library.art(game, background: background, width: width);
    if (file == null || !file.existsSync()) {
      throw const _HttpError(HttpStatus.notFound, 'not-found');
    }
    final bytes = await file.readAsBytes();
    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = _artContentType(file.path);
    response.headers.set(
      HttpHeaders.cacheControlHeader,
      'private, max-age=31536000, immutable',
    );
    response.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }
}
