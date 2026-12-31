// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../features/library/domain/vndb_markup.dart';
import 'model.dart';
import 'paths.dart';
import 'phone_host.dart';
import 'phone_play.dart';

const int _maxBodyBytes = 16 * 1024;
const int _maxDrainedBytes = 1024 * 1024;
const Duration _pairingLifetime = Duration(minutes: 10);
const int _maxWrongTokens = 5;
const int _maxConnections = 32;
const Duration _idleTimeout = Duration(seconds: 30);
const Duration _bodyTimeout = Duration(seconds: 10);
const int _streamHttpPort = 48189;
const int _streamHttpsPort = 48184;
const String _streamApp = 'Tsumige';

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
}

abstract class PhoneLinkPhones {
  Future<PhoneDevice> add(String name, String certificatePem);

  Future<void> remove(String id);
}

class PairingCode {
  PairingCode({required this.text, required this.expiresAt});

  final String text;
  final DateTime expiresAt;
}

class _Pairing {
  _Pairing({required this.token, required this.expiresAt});

  final String token;
  final DateTime expiresAt;
}

class _TooLarge {
  const _TooLarge();
}

class _BodyDropped {
  const _BodyDropped();
}

class _BadRequest {
  const _BadRequest();
}

String _base64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

bool _constantTimeEquals(List<int> a, List<int> b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < a.length && i < b.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String _cleanPhoneName(String name) {
  var clean = name.trim().replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
  if (clean.length > 64) clean = clean.substring(0, 64);
  return clean.isEmpty ? 'Phone' : clean;
}

List<int>? _singleCertDer(String pem) {
  final text = pem.trim();
  const begin = '-----BEGIN CERTIFICATE-----';
  const end = '-----END CERTIFICATE-----';
  if (!text.startsWith(begin) || !text.endsWith(end)) return null;
  final inner = text.substring(begin.length, text.length - end.length);
  if (inner.contains('-----BEGIN') || inner.contains('-----END')) {
    return null;
  }
  try {
    return base64.decode(inner.replaceAll(RegExp(r'\s'), ''));
  } catch (_) {
    return null;
  }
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

const Map<String, String> _languageNames = {
  'ja': 'Japanese',
  'en': 'English',
  'zh': 'Chinese',
  'zh-Hant': 'Chinese (Traditional)',
  'ko': 'Korean',
  'ru': 'Russian',
  'de': 'German',
  'fr': 'French',
  'es': 'Spanish',
  'it': 'Italian',
  'pt-br': 'Portuguese (Brazil)',
  'pl': 'Polish',
  'uk': 'Ukrainian',
  'vi': 'Vietnamese',
  'th': 'Thai',
  'id': 'Indonesian',
};

String? _languageName(String? code) {
  if (code == null || code.isEmpty) return null;
  return _languageNames[code] ?? code;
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
  })  : clock = clock ?? (() => DateTime.now().toUtc()),
        random = random ?? Random.secure();

  static const port = 48170;

  final DataDir dir;
  final PhoneLinkLibrary library;
  final PhoneLinkPhones phones;
  final String Function() pcName;
  final DateTime Function() clock;
  final Random random;

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  String? _address;
  String? _certHash;
  _Pairing? _pairing;
  int _wrongTokens = 0;
  int _active = 0;
  final StreamController<PhoneDevice> _paired =
      StreamController<PhoneDevice>.broadcast();

  bool get isRunning => _server != null;

  Stream<PhoneDevice> get paired => _paired.stream;

  File get _linkFile => File(p.join(dir.root, 'phone', 'link.json'));

  File get _certificateFile => File(p.join(
        dir.root,
        'phone',
        'host',
        'sunshine',
        'credentials',
        'cacert.pem',
      ));

  File get _privateKeyFile => File(p.join(
        dir.root,
        'phone',
        'host',
        'sunshine',
        'credentials',
        'cakey.pem',
      ));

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
    final der = _singleCertDer(certPem);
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
    _certHash = _base64(sha256.convert(der).bytes);
    _address = address;
    _server = server;
    _subscription = server.listen(_serve, onError: (_) {});
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _address = null;
    _certHash = null;
    _active = 0;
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
    final expiresAt = clock().add(_pairingLifetime);
    _pairing = _Pairing(token: token, expiresAt: expiresAt);
    _wrongTokens = 0;
    return PairingCode(
      text: 'tsumige://pair?v=1&a=$address&p=${server.port}'
          '&c=$certHash&t=$token',
      expiresAt: expiresAt,
    );
  }

  void cancelPairingCode() {
    _pairing = null;
  }

  Future<void> removePhone(String id) async {
    final entries = await _readLinkEntries();
    entries.removeWhere((entry) => entry['id'] == id);
    await _writeLinkEntries(entries);
    await phones.remove(id);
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
    await writeFileAtomically(_linkFile, jsonEncode({'phones': entries}));
    final result = await Process.run('chmod', ['600', _linkFile.path]);
    if (result.exitCode != 0) {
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

  Future<void> _methodNotAllowed(HttpRequest request) {
    return _sendJson(
      request,
      HttpStatus.methodNotAllowed,
      {'error': 'method-not-allowed'},
    );
  }

  Future<void> _serve(HttpRequest request) async {
    if (_active >= _maxConnections) {
      try {
        await _sendJson(
          request,
          HttpStatus.serviceUnavailable,
          {'error': 'busy'},
        );
      } catch (_) {}
      return;
    }
    _active++;
    try {
      await _route(request);
    } catch (error) {
      if (error is! HttpException && error is! SocketException) {
        debugPrint('phone link request failed');
      }
      try {
        final response = request.response;
        response.statusCode = HttpStatus.internalServerError;
        response.headers.contentType = ContentType.json;
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write('{"error":"failed"}');
        await response.close();
      } catch (_) {}
    } finally {
      _active--;
    }
  }

  Future<void> _route(HttpRequest request) async {
    final segments = [
      for (final part in request.uri.pathSegments)
        if (part.isNotEmpty) part,
    ];
    final pairPath = _matches(segments, const ['v1', 'pair']);
    if (!pairPath && !await _isPaired(request)) {
      await _sendJson(
        request,
        HttpStatus.unauthorized,
        {'error': 'not-paired'},
      );
      return;
    }
    if (pairPath) {
      if (request.method != 'POST') {
        await _methodNotAllowed(request);
        return;
      }
      await _servePair(request);
      return;
    }
    if (_matches(segments, const ['v1', 'library'])) {
      if (request.method != 'GET') {
        await _methodNotAllowed(request);
        return;
      }
      await _serveLibrary(request);
      return;
    }
    if (_matches(segments, const ['v1', 'status'])) {
      if (request.method != 'GET') {
        await _methodNotAllowed(request);
        return;
      }
      await _serveStatus(request);
      return;
    }
    if (_matches(segments, const ['v1', 'play'])) {
      if (request.method != 'POST') {
        await _methodNotAllowed(request);
        return;
      }
      await _servePlay(request);
      return;
    }
    if (segments.length >= 4 &&
        segments[0] == 'v1' &&
        segments[1] == 'art' &&
        (segments[2] == 'cover' || segments[2] == 'background')) {
      if (request.method != 'GET') {
        await _methodNotAllowed(request);
        return;
      }
      await _serveArt(
        request,
        background: segments[2] == 'background',
        id: segments.sublist(3).join('/'),
      );
      return;
    }
    await _sendJson(request, HttpStatus.notFound, {'error': 'not-found'});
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

  Future<List<int>> _readBody(HttpRequest request) async {
    final out = <int>[];
    var total = 0;
    var tooLarge = false;
    try {
      await for (final chunk in request.timeout(_bodyTimeout)) {
        total += chunk.length;
        if (total > _maxDrainedBytes) {
          try {
            await request.response.detachSocket().then((socket) {
              socket.destroy();
            });
          } catch (_) {}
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
    } on TimeoutException {
      try {
        await request.response.detachSocket().then((socket) {
          socket.destroy();
        });
      } catch (_) {}
      throw const _BodyDropped();
    }
    if (tooLarge) throw const _TooLarge();
    return out;
  }

  Future<Map<String, Object?>> _readJsonBody(HttpRequest request) async {
    final bytes = await _readBody(request);
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?>) throw const _BadRequest();
      return decoded;
    } catch (_) {
      throw const _BadRequest();
    }
  }

  Future<void> _servePair(HttpRequest request) async {
    final Map<String, Object?> body;
    try {
      body = await _readJsonBody(request);
    } on _TooLarge {
      await _sendJson(request, 413, {'error': 'too-large'});
      return;
    } on _BodyDropped {
      return;
    } on _BadRequest {
      await _sendJson(
        request,
        HttpStatus.badRequest,
        {'error': 'bad-request'},
      );
      return;
    }
    final token = body['token'];
    final name = body['name'];
    final certificate = body['certificate'];
    if (token is! String || name is! String || certificate is! String) {
      await _sendJson(
        request,
        HttpStatus.badRequest,
        {'error': 'bad-request'},
      );
      return;
    }
    final pairing = _pairing;
    final now = clock();
    if (pairing == null ||
        now.isAfter(pairing.expiresAt) ||
        !_constantTimeEquals(utf8.encode(token), utf8.encode(pairing.token))) {
      if (pairing != null && !now.isAfter(pairing.expiresAt)) {
        _wrongTokens++;
        if (_wrongTokens >= _maxWrongTokens) _pairing = null;
      }
      await _sendJson(
        request,
        HttpStatus.forbidden,
        {'error': 'code-expired'},
      );
      return;
    }
    _pairing = null;
    final PhoneDevice device;
    try {
      device = await phones.add(_cleanPhoneName(name), certificate);
    } catch (_) {
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'pair-failed'},
      );
      return;
    }
    final secret = _newSecret();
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
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'pair-failed'},
      );
      return;
    }
    _paired.add(device);
    await _sendJson(request, HttpStatus.ok, {
      'phoneId': device.id,
      'secret': secret,
      'pcName': pcName(),
      'stream': {
        'httpPort': _streamHttpPort,
        'httpsPort': _streamHttpsPort,
        'app': _streamApp,
      },
    });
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
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) return null;
      return '${p.basename(file.path)}:'
          '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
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
  ) async {
    final cover = await _artVersion(game, background: false);
    final background = await _artVersion(game, background: true);
    final tags = game.vndbTags.where((tag) => tag.spoiler == 0).toList()
      ..sort((a, b) => b.rating.compareTo(a.rating));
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
      'language': _languageName(game.originalLanguage),
      'description': vndbPlainText(game.description),
      'tags': [for (final tag in tags.take(12)) tag.name],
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
    final PhoneLibraryData snapshot;
    try {
      snapshot = await library.read();
    } catch (_) {
      debugPrint('phone link library failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    final games = <Map<String, Object?>>[];
    try {
      for (final game in snapshot.games) {
        games.add(await _gameBody(game, snapshot));
      }
    } catch (_) {
      debugPrint('phone link library failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    final bytes = utf8.encode(jsonEncode({
      'pcName': pcName(),
      'running': _runningBody(snapshot)['running'],
      'games': games,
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
    final PhoneLibraryData snapshot;
    try {
      snapshot = await library.read();
    } catch (_) {
      debugPrint('phone link status failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    await _sendJson(request, HttpStatus.ok, _runningBody(snapshot));
  }

  Future<void> _servePlay(HttpRequest request) async {
    final Map<String, Object?> body;
    try {
      body = await _readJsonBody(request);
    } on _TooLarge {
      await _sendJson(request, 413, {'error': 'too-large'});
      return;
    } on _BodyDropped {
      return;
    } on _BadRequest {
      await _sendJson(
        request,
        HttpStatus.badRequest,
        {'error': 'bad-request'},
      );
      return;
    }
    final gameId = body['gameId'];
    if (gameId is! String) {
      await _sendJson(
        request,
        HttpStatus.badRequest,
        {'error': 'bad-request'},
      );
      return;
    }
    final PhoneLibraryData snapshot;
    try {
      snapshot = await library.read();
    } catch (_) {
      debugPrint('phone link play failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    Game? game;
    for (final candidate in snapshot.games) {
      if (candidate.id == gameId) game = candidate;
    }
    if (game == null) {
      await _sendJson(request, HttpStatus.notFound, {'error': 'not-found'});
      return;
    }
    if (snapshot.runningId != null) {
      await _sendJson(request, HttpStatus.conflict, {
        'error': 'already-running',
        'gameId': snapshot.runningId,
        'onPhone': snapshot.runningOnPhone,
      });
      return;
    }
    if (!(snapshot.installed[gameId] ?? true)) {
      await _sendJson(request, HttpStatus.conflict, {
        'error': 'not-playable',
        'message': 'This game is not installed.',
      });
      return;
    }
    final String? refusal;
    try {
      refusal = library.refusal(game);
    } catch (_) {
      debugPrint('phone link play failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    if (refusal != null) {
      await _sendJson(request, HttpStatus.conflict, {
        'error': 'not-playable',
        'message': refusal,
      });
      return;
    }
    try {
      await library.choose(gameId);
    } catch (_) {
      debugPrint('phone link play failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    final response = request.response;
    response.statusCode = HttpStatus.noContent;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    await response.close();
  }

  Future<void> _serveArt(
    HttpRequest request, {
    required bool background,
    required String id,
  }) async {
    var width = 256;
    if (!background) {
      final parsed = int.tryParse(request.uri.queryParameters['w'] ?? '');
      if (parsed != 256 && parsed != 512) {
        await _sendJson(
          request,
          HttpStatus.badRequest,
          {'error': 'bad-request'},
        );
        return;
      }
      width = parsed!;
    }
    final PhoneLibraryData snapshot;
    try {
      snapshot = await library.read();
    } catch (_) {
      debugPrint('phone link art failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    Game? game;
    for (final candidate in snapshot.games) {
      if (candidate.id == id) game = candidate;
    }
    if (game == null || id.isEmpty) {
      await _sendJson(request, HttpStatus.notFound, {'error': 'not-found'});
      return;
    }
    final File? file;
    try {
      file = await library.art(game, background: background, width: width);
    } catch (_) {
      debugPrint('phone link art failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    if (file == null || !file.existsSync()) {
      await _sendJson(request, HttpStatus.notFound, {'error': 'not-found'});
      return;
    }
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      debugPrint('phone link art failed');
      await _sendJson(
        request,
        HttpStatus.internalServerError,
        {'error': 'failed'},
      );
      return;
    }
    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = _artContentType(file.path);
    response.headers.set(
      HttpHeaders.cacheControlHeader,
      'private, max-age=3153600, immutable',
    );
    response.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }
}
