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
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumige/src/core/model.dart';
import 'package:tsumige/src/core/paths.dart';
import 'package:tsumige/src/core/phone_host.dart';
import 'package:tsumige/src/core/phone_link.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

const _testCert = '''
-----BEGIN CERTIFICATE-----
MIIDBDCCAeygAwIBAgIUIX6CgeXeoMwuDxviT+rS6IDTgJ8wDQYJKoZIhvcNAQEL
BQAwIjEgMB4GA1UEAwwXdHN1bWlnZS1waG9uZS1saW5rLXRlc3QwHhcNMjYxMjMx
MDgwMTI0WhcNMzYxMjI4MDgwMTI0WjAiMSAwHgYDVQQDDBd0c3VtaWdlLXBob25l
LWxpbmstdGVzdDCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBALdX3bGO
sE2QeM/TOdZ94JArDW103ID3nz9bfO+nR3uZRwruhBo2KrVoenSkvYhS28HKmI3F
5UWWvkcOvcSSnR4F0Rql3bTu8DJCEp/99p3Bv2XIU056bFBQ8ysIreAvsepEPCYA
yqTyBO08Sr6HP043f+b7BqVD/ChDKQYaKHa7P52CuojS5YwUhtUaVFM0s/mrmH7R
oKKaLNDNcUt2Ot/7F8tVwmYBh1lZDjXqVxwhnaS4U8HzC3pFN3fT9DnVpJbnD2yP
A8MKJ2fclNXIyC065t9A3/wd8L8KXY9elFoMRSVJ3Sogy45FxOgn5FOxQj+qsbRa
DVx8dZ4Zff85+4MCAwEAAaMyMDAwHQYDVR0OBBYEFASzs6LUffsfKuXSWckslCng
xh+bMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQELBQADggEBAGe4XUGXTglA
XUY665hRNg4r0GGAe2oUlWS7gVxzzjT9QAsOHM+DLw9BIdFcv/dxbGkGdNF3+94A
qf+Eb5RypbVdTDvaTSJk1eIOckX4U+xl4DGTCd7rcIJs6hJQ8pNVCB2uqvXDPOmL
4esjencficT4AZ8kEZ81kYr6IZtu2M6qE13nuYRwCss9c+6IYkQzXFS4ck7dSYKz
c78UPlxdisojUjdzxF75RsMB0fdEf1CqsJ378CBW262SCknG70bSuvbbw6mvrsTC
vJWpr8I2kH8ivoiptxtfR+hg8bjX9r8H8nKr+Dk0ac4eu8uS7W8mRQEHpFMUcguo
OlFqK3xrkg0=
-----END CERTIFICATE-----''';

const _testKey = '''
-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC3V92xjrBNkHjP
0znWfeCQKw1tdNyA958/W3zvp0d7mUcK7oQaNiq1aHp0pL2IUtvBypiNxeVFlr5H
Dr3Ekp0eBdEapd207vAyQhKf/fadwb9lyFNOemxQUPMrCK3gL7HqRDwmAMqk8gTt
PEq+hz9ON3/m+walQ/woQykGGih2uz+dgrqI0uWMFIbVGlRTNLP5q5h+0aCimizQ
zXFLdjrf+xfLVcJmAYdZWQ416lccIZ2kuFPB8wt6RTd30/Q51aSW5w9sjwPDCidn
3JTVyMgtOubfQN/8HfC/Cl2PXpRaDEUlSd0qIMuORcToJ+RTsUI/qrG0Wg1cfHWe
GX3/OfuDAgMBAAECggEAI0O5xwSwgYLH0gWJSunUTzaQsxx2qzG1xix1N+1fcPUW
9pHRA++mQFVTtGrZb8asMTakKCTHyB5KBAXgV1Zx9QveX/dGUR5iQfB2f6KMFGTn
SQ8CgwZGHh6r3vug4g2adXphbVfaomZQr0bZA5OlCAjhx45CBXixoBbm5Z8TaF6h
MJ+5RYGZcnQRdsFFFRlaRZXhQWzDyi3tbca44IoBHkzZ6bhN2qPV+r7eYOnVSroh
tRX+MS+cSedpR9CUTpm4aC3yvoXpasXcLIOvEHFpVYA0uqotZM3u9shT8+KECDar
UgcT60e8l3uiO9GBbsuIskiTr7yCypjAh/78EZZ0DQKBgQDqZdQzmk6sEjoxheOt
Px1nN6bmV9JpBSog2g5Z3aO61DhWc+g72qUEBK1ljBVDcehuSPyGmjfft8igk3h4
imGmHe20Uuw6y0Mt9gLBg6uTYGTczYjv/NObEYf84QfM5krbgOwwdQjaQa6dmz/3
tLE2LHokbxGTkWmlCOy8uk0K3wKBgQDIPYB9V2SIra4aUQlY9DfObfU+iho7xOxf
rpEPGN+yk+PQNLnnmazSKCrWwhjIEKGKw02ph8ESM3gwWW3ZjExhyJtjuMK95/Yc
mfkwxKex8Yhs5LoJyh2mezWJCj8FDbsv+MfZW9WGokxc2utKWWxxyLuYYhtuRBTV
N9tD8YSH3QKBgACIbLwVTLp9bB5ytHrPWuzCJqH9byAH//mFJWU06Mti8iHYL537
OEbTD+XcNKwrlSCzD8fqj9f1XgJnc22quuAaz1CKo7jaf3OaTJVODFTQckpCOV56
T6zZlFqR1Ge12lO3blIJ4hRE8/Wtxa51fbWm0jxE+GBCg1/5rjgboFM3AoGAJgrh
NW78D6eHk0JgF0FWtOZZGIeeUkqoack9j/O21DOarXzG8QRWPBsbgG+hy6i1OCrA
v3umJ7IVnIHxB8rK3C0DsJ9yiCfgrzBlkmlaPslXlPCjk6aNmYqA8kc7D9e6/3Mx
bM8wswJ0pZOF7jstCjULxviko39Vweh5xN/GwRUCgYEApSbaQbj54OIu1u2upjL4
2LIeRTkFuTswD1R7+RYKxZaz/fkxEPLmLXIcoJJ4iaSanJP5o5bCNe/Tlp/VKjGi
tH+hpWx7blx7yO7qguLhYFFIMhwThgi68r4f4/yf94AHus27DoxE6dpp2+6NZgKx
jZInLzUG6Ltq9gONbFtd8wU=
-----END PRIVATE KEY-----''';

class _FakeLibrary implements PhoneLinkLibrary {
  _FakeLibrary(this.data);

  PhoneLibraryData data;
  final artFiles = <String, File>{};
  final chosen = <String>[];
  final refusals = <String, String>{};

  @override
  Future<PhoneLibraryData> read() async => data;

  @override
  Future<File?> art(
    Game game, {
    required bool background,
    required int width,
  }) async {
    return artFiles['${background ? 'bg' : 'cover'}:$width:${game.id}'];
  }

  @override
  String? refusal(Game game) => refusals[game.id];

  @override
  Future<void> choose(String gameId) async {
    chosen.add(gameId);
  }

  final quitCalls = <String>[];
  bool quitResult = true;
  Completer<void>? quitGate;

  @override
  Future<bool> quit(String gameId) async {
    quitCalls.add(gameId);
    final gate = quitGate;
    if (gate != null) await gate.future;
    return quitResult;
  }

  int shownCalls = 0;
  bool shownResult = true;
  Object? shownError;

  @override
  Future<bool> shown() async {
    final error = shownError;
    if (error != null) throw error;
    shownCalls++;
    return shownResult;
  }
}

class _FakePhones implements PhoneLinkPhones {
  final removed = <String>[];

  @override
  Future<PhoneDevice> add(String name, String certificatePem) async {
    return PhoneDevice(id: 'phone-1', name: name);
  }

  @override
  Future<void> remove(String id) async {
    removed.add(id);
  }
}

PhoneLibraryData _emptyData() => PhoneLibraryData(
      games: [],
      groups: [],
      installed: {},
      runningId: null,
      runningOnPhone: false,
    );

Game _simpleGame(String id) => Game(id: id, title: 'Game $id');

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

class _Response {
  _Response(this.status, this.headers, this.body);

  final int status;
  final HttpHeaders headers;
  final List<int> body;

  String get text => utf8.decode(body);

  Map<String, Object?> get json => jsonDecode(text) as Map<String, Object?>;
}

Future<List<int>> _drain(HttpClientResponse response) {
  return response.fold<List<int>>([], (out, chunk) => out..addAll(chunk));
}

Future<_Harness> _startHarness({
  PhoneLibraryData? data,
  Duration? bodyTimeout,
}) async {
  final harness = _Harness();
  await harness.open(data: data, bodyTimeout: bodyTimeout);
  return harness;
}

class _Harness {
  late Directory temp;
  late DataDir dir;
  late _FakeLibrary library;
  late _FakePhones phones;
  late PhoneLink link;
  late HttpClient client;
  late int port;
  DateTime now = DateTime.utc(2026, 6, 1, 12);
  final seenCerts = <X509Certificate>[];

  Future<void> open({PhoneLibraryData? data, Duration? bodyTimeout}) async {
    temp = await Directory.systemTemp.createTemp('tsumige_phone_link_');
    dir = DataDir(temp.path);
    final creds = Directory(
      p.join(temp.path, 'phone', 'host', 'sunshine', 'credentials'),
    );
    await creds.create(recursive: true);
    await File(p.join(creds.path, 'cacert.pem')).writeAsString(_testCert);
    await File(p.join(creds.path, 'cakey.pem')).writeAsString(_testKey);
    library = _FakeLibrary(data ?? _emptyData());
    phones = _FakePhones();
    link = PhoneLink(
      dir: dir,
      library: library,
      phones: phones,
      pcName: () => 'TestPC',
      clock: () => now,
      random: Random(7),
      bodyTimeout: bodyTimeout,
    );
    port = await _freePort();
    await link.start('127.0.0.1', port: port);
    client = HttpClient()
      ..badCertificateCallback = (cert, host, remotePort) {
        seenCerts.add(cert);
        return true;
      };
  }

  Future<void> close() async {
    client.close(force: true);
    await link.stop();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  }

  Uri get _base => Uri.parse('https://127.0.0.1:$port');

  Future<_Response> get(String path, {String? auth}) async {
    final request = await client.getUrl(_base.resolve(path));
    if (auth != null) request.headers.set('authorization', auth);
    final response = await request.close();
    return _Response(response.statusCode, response.headers, await _drain(response));
  }

  Future<_Response> post(String path, Object? body, {String? auth}) async {
    final request = await client.postUrl(_base.resolve(path));
    if (auth != null) request.headers.set('authorization', auth);
    request.headers.contentType = ContentType.json;
    if (body != null) request.write(body is String ? body : jsonEncode(body));
    final response = await request.close();
    return _Response(response.statusCode, response.headers, await _drain(response));
  }
}

String _certFingerprint(X509Certificate cert) {
  return base64Url.encode(sha256.convert(cert.der).bytes).replaceAll('=', '');
}

Future<Map<String, Object?>> _pair(
  _Harness harness, {
  required String token,
  String name = 'Phone',
}) {
  return harness
      .post('/v1/pair', {
        'token': token,
        'name': name,
        'certificate': _testCert,
      })
      .then((response) => response.json);
}

const _fiveMinutes = Duration(minutes: 5);

String _pairToken(PhoneLink link) {
  return Uri.parse(link.newPairingCode().text).queryParameters['t']!;
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

List<int> _proofBytes(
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

Future<void> _expectNoTmpLeftovers(Directory temp) async {
  await for (final entity in Directory(
    p.join(temp.path, 'phone'),
  ).list(recursive: true)) {
    expect(entity.path.endsWith('.tmp'), isFalse, reason: entity.path);
  }
}

void main() {
  test('pair with a good code, then read the library', () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [GameGroup(id: 'gr1', name: 'Group', memberIds: ['g1'])],
        installed: {},
        runningId: null,
        runningOnPhone: false,
      ),
    );
    addTearDown(harness.close);
    final paired = harness.link.paired.first;
    final code = harness.link.newPairingCode();
    expect(code.expiresAt.difference(harness.now), _fiveMinutes);
    final params = Uri.parse(code.text).queryParameters;
    expect(params['v'], '1');
    expect(params['a'], '127.0.0.1');
    expect(params['p'], '${harness.port}');
    expect(params['c'], isNotEmpty);
    expect(params['t'], isNotEmpty);
    final response = await harness.post('/v1/pair', {
      'token': params['t'],
      'name': '  My Phone\t',
      'certificate': _testCert,
    });
    expect(response.status, 200);
    final pairedDevice = await paired;
    expect(pairedDevice.id, 'phone-1');
    expect(pairedDevice.name, 'My Phone');
    expect(response.headers.value('cache-control'), 'no-store');
    final body = response.json;
    expect(body['phoneId'], 'phone-1');
    expect(body['pcName'], 'TestPC');
    expect(body['stream'], {
      'httpPort': 28089,
      'httpsPort': 28084,
      'app': 'Tsumige',
    });
    final secret = body['secret'];
    expect(secret, isA<String>());
    expect((secret as String).length, greaterThanOrEqualTo(32));
    final auth = 'Bearer phone-1.' '$secret';
    final libraryResponse = await harness.get('/v1/library', auth: auth);
    expect(libraryResponse.status, 200);
    final library = libraryResponse.json;
    expect(library['pcName'], 'TestPC');
    expect(library['running'], isNull);
    expect((library['games'] as List).single['id'], 'g1');
    expect((library['groups'] as List).single['name'], 'Group');
    expect(harness.seenCerts, isNotEmpty);
    expect(_certFingerprint(harness.seenCerts.last), params['c']);
    final linkText = await File(
      p.join(harness.temp.path, 'phone', 'link.json'),
    ).readAsString();
    expect(linkText, contains(sha256.convert(utf8.encode(secret)).toString()));
    expect(linkText, isNot(contains(secret)));
    expect(FileStat.statSync(p.join(
      harness.temp.path,
      'phone',
      'link.json',
    )).mode & 0xFFF, 0x180);
    await _expectNoTmpLeftovers(harness.temp);
  });

  test('codes work once, expire, cancel and die after five wrong tokens',
      () async {
    final harness = await _startHarness();
    addTearDown(harness.close);
    final token = _pairToken(harness.link);
    expect((await _pair(harness, token: token))['phoneId'], 'phone-1');
    final reuse = await harness.post('/v1/pair', {
      'token': token,
      'name': 'Phone',
      'certificate': _testCert,
    });
    expect(reuse.status, 403);
    expect(reuse.json, {'error': 'code-expired'});
    final expiring = _pairToken(harness.link);
    harness.now = harness.now.add(const Duration(minutes: 6));
    final expired = await harness.post('/v1/pair', {
      'token': expiring,
      'name': 'Phone',
      'certificate': _testCert,
    });
    expect(expired.status, 403);
    expect(expired.json, {'error': 'code-expired'});
    harness.now = harness.now.subtract(const Duration(minutes: 6));
    final cancelled = _pairToken(harness.link);
    harness.link.cancelPairingCode();
    final gone = await harness.post('/v1/pair', {
      'token': cancelled,
      'name': 'Phone',
      'certificate': _testCert,
    });
    expect(gone.status, 403);
    expect(gone.json, {'error': 'code-expired'});
    final guarded = _pairToken(harness.link);
    for (var i = 0; i < 5; i++) {
      final wrong = await harness.post('/v1/pair', {
        'token': 'wrong-$i',
        'name': 'Phone',
        'certificate': _testCert,
      });
      expect(wrong.status, 403);
      expect(wrong.json, {'error': 'code-expired'});
    }
    final killed = await harness.post('/v1/pair', {
      'token': guarded,
      'name': 'Phone',
      'certificate': _testCert,
    });
    expect(killed.status, 403);
    expect(killed.json, {'error': 'code-expired'});
  });

  test('every request needs the right secret and fails the same way',
      () async {
    final cover = File(p.join(
      (await Directory.systemTemp.createTemp('tsumige_art_')).path,
      'cover.webp',
    ));
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [],
        installed: {},
        runningId: null,
        runningOnPhone: false,
      ),
    );
    addTearDown(harness.close);
    addTearDown(() {
      try {
        cover.parent.deleteSync(recursive: true);
      } catch (_) {}
    });
    await cover.writeAsBytes([10, 20, 30]);
    harness.library.artFiles['cover:256:g1'] = cover;
    harness.library.artFiles['bg:256:g1'] = cover;
    final token = _pairToken(harness.link);
    final paired = await _pair(harness, token: token);
    final good = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    await harness.link.removePhone('phone-1');
    expect(harness.phones.removed, ['phone-1']);
    final removed = good;
    final attempts = <Future<_Response> Function(String? auth)>[
      (auth) => harness.get('/v1/library', auth: auth),
      (auth) => harness.get('/v1/art/cover/g1?w=256', auth: auth),
      (auth) => harness.get('/v1/art/background/g1', auth: auth),
      (auth) => harness.post('/v1/play', {'gameId': 'g1'}, auth: auth),
      (auth) => harness.get('/v1/status', auth: auth),
    ];
    for (final attempt in attempts) {
      for (final auth in [null, 'Bearer wrong', 'Bearer phone-1.nope', removed]) {
        final response = await attempt(auth);
        expect(response.status, 401);
        expect(response.json, {'error': 'not-paired'});
      }
    }
    final fresh = _pairToken(harness.link);
    final repaired = await _pair(harness, token: fresh);
    final status = await harness.get(
      '/v1/status',
      auth: 'Bearer ${repaired['phoneId']}.${repaired['secret']}',
    );
    expect(status.status, 200);
    expect(status.json, {'running': isNull});
  });

  test('the library holds exactly the allowed keys and no private values',
      () async {
    final harness = await _startHarness();
    addTearDown(harness.close);
    final cover = File(p.join(harness.temp.path, 'cover.webp'));
    final background = File(p.join(harness.temp.path, 'background.png'));
    await cover.writeAsBytes([1, 2, 3]);
    await background.writeAsBytes([4, 5, 6]);
    final game = Game(
      id: 'g-full',
      title: 'Full Game',
      description: 'Hello [b]brave[/b] world',
      notes: 'private-note-9482',
      favourite: true,
      addedAt: DateTime.utc(2024, 5, 6, 7, 8, 9),
      vndbId: 'v-fifty',
      released: '2020-02-02',
      vndbRating: 8.25,
      vndbVotecount: 321,
      cover: 'g-full.png',
      background: 'g-full.png',
      coverSource: 'hidden-source-2468',
      coverAlignment: const Alignment(0.25, -0.5),
      backgroundAlignment: const Alignment(0, 1),
      launch: LaunchOverrides(
        executable: '/hidden/games/full/game.exe',
        prefix: '/hidden/prefix',
        environment: 'HIDDEN_ENV=1',
        arguments: '--hidden-arg',
        steamAppId: 424242,
      ),
      playSessions: [
        PlaySession(
          startedAt: DateTime.utc(2024, 6, 1, 2),
          durationSeconds: 90,
          notes: 'session-note-1357',
        ),
      ],
      vndbOriginalTitle: 'Original Title',
      developers: [
        const Developer(id: 'd1', name: 'Dev One'),
        const Developer(id: 'd2', name: 'Dev Two'),
      ],
      lengthMinutes: 95,
      lengthVotes: 11,
      originalLanguage: 'ja',
      vndbTags: const [
        VndbTag(name: 'Romance', rating: 8.0, spoiler: 0, category: 'cont'),
        VndbTag(name: 'Spoilered', rating: 9.5, spoiler: 2, category: 'cont'),
      ],
      adultVndb: true,
      playStatus: PlayStatus.playing,
    );
    final tagged = Game(
      id: 'g-tags',
      title: 'Tagged Game',
      tags: ['Mine', 'Wishlist'],
      vndbTags: const [
        VndbTag(name: 'Below', rating: 0.9, spoiler: 0, category: 'cont'),
        VndbTag(name: 'Edge', rating: 1.0, spoiler: 0, category: 'cont'),
        VndbTag(name: 'Top', rating: 2.0, spoiler: 0, category: 'cont'),
        VndbTag(name: 'Shared', rating: 2.5, spoiler: 1, category: 'cont'),
      ],
    );
    final friend = Game(
      id: 'g-friend',
      title: 'Friend Game',
      vndbTags: const [
        VndbTag(name: 'Shared', rating: 3.0, spoiler: 0, category: 'cont'),
      ],
    );
    harness.library.data = PhoneLibraryData(
      games: [game, tagged, friend],
      groups: [GameGroup(id: 'gr1', name: 'Group', memberIds: ['g-full'])],
      installed: {},
      runningId: null,
      runningOnPhone: false,
    );
    harness.library.artFiles['cover:256:g-full'] = cover;
    harness.library.artFiles['bg:256:g-full'] = background;
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    final response = await harness.get('/v1/library', auth: auth);
    expect(response.status, 200);
    final library = response.json;
    expect(
      library.keys.toSet(),
      {'pcName', 'running', 'games', 'vndbTags', 'groups'},
    );
    expect(library['vndbTags'], [
      ['Romance', 1],
      ['Shared', 1],
      ['Top', 1],
    ]);
    final entries = <String, Map<String, dynamic>>{};
    for (final gameEntry in library['games'] as List) {
      final map = gameEntry as Map<String, dynamic>;
      entries[map['id'] as String] = map;
    }
    final entry = entries['g-full']!;
    expect(entry.keys.toSet(), {
      'id',
      'title',
      'originalTitle',
      'cover',
      'coverAlignment',
      'background',
      'backgroundAlignment',
      'rating',
      'votes',
      'released',
      'lengthMinutes',
      'developers',
      'language',
      'description',
      'tags',
      'userTags',
      'vndbTags',
      'status',
      'favourite',
      'adult',
      'playtimeSeconds',
      'lastPlayedAt',
      'addedAt',
      'installed',
      'refusal',
    });
    expect(entry['userTags'], isEmpty);
    expect(entry['vndbTags'], [0]);
    final taggedEntry = entries['g-tags']!;
    expect(taggedEntry['userTags'], ['Mine', 'Wishlist']);
    expect(taggedEntry['vndbTags'], [2, 1]);
    expect(taggedEntry['tags'], ['Top', 'Edge', 'Below']);
    expect(entries['g-friend']!['vndbTags'], [1]);
    expect(entry['title'], 'Full Game');
    expect(entry['originalTitle'], 'Original Title');
    expect(entry['cover'], isA<String>());
    expect(entry['coverAlignment'], [0.25, -0.5]);
    expect(entry['background'], isA<String>());
    expect(entry['backgroundAlignment'], [0.0, 1.0]);
    expect(entry['rating'], 8.25);
    expect(entry['votes'], 321);
    expect(entry['released'], '2020-02-02');
    expect(entry['lengthMinutes'], 95);
    expect(entry['developers'], ['Dev One', 'Dev Two']);
    expect(entry['language'], 'Japanese');
    expect(entry['description'], 'Hello brave world');
    expect(entry['tags'], ['Romance']);
    expect(entry['status'], 'Playing');
    expect(entry['favourite'], isTrue);
    expect(entry['adult'], isTrue);
    expect(entry['playtimeSeconds'], 90);
    expect(entry['lastPlayedAt'], '2024-06-01T02:00:00.000Z');
    expect(entry['addedAt'], '2024-05-06T07:08:09.000Z');
    expect(entry['installed'], isTrue);
    expect(entry['refusal'], isNull);
    final group = (library['groups'] as List).single as Map<String, dynamic>;
    expect(group.keys.toSet(), {'id', 'name', 'memberIds'});
    for (final hidden in [
      '/hidden/games/full/game.exe',
      '/hidden/prefix',
      'HIDDEN_ENV=1',
      '--hidden-arg',
      'private-note-9482',
      'session-note-1357',
      '424242',
      'hidden-source-2468',
      'v-fifty',
      'started_at',
      'duration_seconds',
      'steam_app_id',
      'cover_source',
      'play_sessions',
    ]) {
      expect(response.text, isNot(contains(hidden)), reason: hidden);
    }
  });

  test('etag answers 304 until the library changes', () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [],
        installed: {},
        runningId: null,
        runningOnPhone: false,
      ),
    );
    addTearDown(harness.close);
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    final first = await harness.get('/v1/library', auth: auth);
    expect(first.status, 200);
    final etag = first.headers.value('etag');
    expect(etag, isNotNull);
    final cached = await harness.client
        .getUrl(harness._base.resolve('/v1/library'))
        .then((request) async {
      request.headers.set('authorization', auth);
      request.headers.set('if-none-match', etag!);
      final response = await request.close();
      return _Response(response.statusCode, response.headers, await _drain(response));
    });
    expect(cached.status, 304);
    expect(cached.body, isEmpty);
    harness.library.data = PhoneLibraryData(
      games: [Game(id: 'g1', title: 'Changed')],
      groups: [],
      installed: {},
      runningId: null,
      runningOnPhone: false,
    );
    final changed = await harness.client
        .getUrl(harness._base.resolve('/v1/library'))
        .then((request) async {
      request.headers.set('authorization', auth);
      request.headers.set('if-none-match', etag!);
      final response = await request.close();
      return _Response(response.statusCode, response.headers, await _drain(response));
    });
    expect(changed.status, 200);
    expect(changed.headers.value('etag'), isNot(etag));
    expect(changed.text, contains('Changed'));
  });

  test('art serves bytes and types, and rejects bad ids and widths', () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [],
        installed: {},
        runningId: null,
        runningOnPhone: false,
      ),
    );
    addTearDown(harness.close);
    final cover256 = File(p.join(harness.temp.path, 'cover256.webp'));
    final cover512 = File(p.join(harness.temp.path, 'cover512.png'));
    await cover256.writeAsBytes([10, 20, 30]);
    await cover512.writeAsBytes([40, 50, 60, 70]);
    harness.library.artFiles['cover:256:g1'] = cover256;
    harness.library.artFiles['cover:512:g1'] = cover512;
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    final small = await harness.get('/v1/art/cover/g1?w=256', auth: auth);
    expect(small.status, 200);
    expect(small.body, [10, 20, 30]);
    expect(small.headers.value('content-type'), 'image/webp');
    expect(
      small.headers.value('cache-control'),
      'private, max-age=31536000, immutable',
    );
    final large = await harness.get('/v1/art/cover/g1?w=512', auth: auth);
    expect(large.status, 200);
    expect(large.body, [40, 50, 60, 70]);
    expect(large.headers.value('content-type'), 'image/png');
    final missing = await harness.get('/v1/art/cover/nope?w=256', auth: auth);
    expect(missing.status, 404);
    expect(missing.json, {'error': 'not-found'});
    final traversal = await harness.get(
      '/v1/art/cover/..%2f..?w=256',
      auth: auth,
    );
    expect(traversal.status, 404);
    for (final bad in ['100', 'abc', '']) {
      final response = await harness.get(
        '/v1/art/cover/g1${bad.isEmpty ? '' : '?w=$bad'}',
        auth: auth,
      );
      expect(response.status, 400, reason: 'w=$bad');
      expect(response.json, {'error': 'bad-request'});
    }
  });

  test('play starts one game and refuses the rest', () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [],
        installed: {},
        runningId: null,
        runningOnPhone: false,
      ),
    );
    addTearDown(harness.close);
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    final started = await harness.post('/v1/play', {'gameId': 'g1'}, auth: auth);
    expect(started.status, 204);
    expect(started.body, isEmpty);
    expect(harness.library.chosen, ['g1']);
    final unknown = await harness.post(
      '/v1/play',
      {'gameId': 'nope'},
      auth: auth,
    );
    expect(unknown.status, 404);
    expect(unknown.json, {'error': 'not-found'});
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1')],
      groups: [],
      installed: {'g1': false},
      runningId: null,
      runningOnPhone: false,
    );
    final notInstalled = await harness.post(
      '/v1/play',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(notInstalled.status, 409);
    expect(notInstalled.json['error'], 'not-playable');
    expect(notInstalled.json['message'], isA<String>());
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1')],
      groups: [],
      installed: {},
      runningId: null,
      runningOnPhone: false,
    );
    harness.library.refusals['g1'] = 'Steam games only';
    final refused = await harness.post(
      '/v1/play',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(refused.status, 409);
    expect(refused.json, {'error': 'not-playable', 'message': 'Steam games only'});
    harness.library.refusals.clear();
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1')],
      groups: [],
      installed: {'g1': false},
      runningId: 'g1',
      runningOnPhone: true,
    );
    harness.library.refusals['g1'] = 'Steam games only';
    final resumed = await harness.post(
      '/v1/play',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(resumed.status, 204);
    expect(resumed.body, isEmpty);
    expect(harness.library.chosen, ['g1', 'g1']);
    harness.library.refusals.clear();
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1')],
      groups: [],
      installed: {},
      runningId: 'g1',
      runningOnPhone: false,
    );
    final onPc = await harness.post(
      '/v1/play',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(onPc.status, 409);
    expect(
      onPc.json,
      {'error': 'already-running', 'gameId': 'g1', 'onPhone': false},
    );
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1')],
      groups: [],
      installed: {},
      runningId: 'g2',
      runningOnPhone: true,
    );
    final running = await harness.post(
      '/v1/play',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(running.status, 409);
    expect(
      running.json,
      {'error': 'already-running', 'gameId': 'g2', 'onPhone': true},
    );
    expect(harness.library.chosen, ['g1', 'g1']);
  });

  test('quit ends the phone game and joins concurrent quits', () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1'), _simpleGame('g2')],
        groups: [],
        installed: {},
        runningId: 'g1',
        runningOnPhone: true,
      ),
    );
    addTearDown(harness.close);
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    harness.library.quitResult = true;
    final ended = await harness.post(
      '/v1/quit',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(ended.status, 204);
    expect(ended.body, isEmpty);
    expect(harness.library.quitCalls, ['g1']);
    harness.library.quitResult = false;
    final failed = await harness.post(
      '/v1/quit',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(failed.status, 500);
    expect(failed.json, {'error': 'quit-failed'});
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1'), _simpleGame('g2')],
      groups: [],
      installed: {},
      runningId: null,
      runningOnPhone: false,
    );
    final idleCalls = harness.library.quitCalls.length;
    final idle = await harness.post(
      '/v1/quit',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(idle.status, 204);
    expect(idle.body, isEmpty);
    expect(harness.library.quitCalls.length, idleCalls);
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1'), _simpleGame('g2')],
      groups: [],
      installed: {},
      runningId: 'g2',
      runningOnPhone: true,
    );
    final other = await harness.post(
      '/v1/quit',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(other.status, 409);
    expect(other.json, {'error': 'not-on-phone'});
    expect(harness.library.quitCalls.length, idleCalls);
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1'), _simpleGame('g2')],
      groups: [],
      installed: {},
      runningId: 'g1',
      runningOnPhone: false,
    );
    final onPc = await harness.post(
      '/v1/quit',
      {'gameId': 'g1'},
      auth: auth,
    );
    expect(onPc.status, 409);
    expect(onPc.json, {'error': 'not-on-phone'});
    expect(harness.library.quitCalls.length, idleCalls);
    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1'), _simpleGame('g2')],
      groups: [],
      installed: {},
      runningId: 'g1',
      runningOnPhone: true,
    );
    harness.library.quitResult = true;
    harness.library.quitCalls.clear();
    harness.library.quitGate = Completer<void>();
    final first = harness.post('/v1/quit', {'gameId': 'g1'}, auth: auth);
    final second = harness.post('/v1/quit', {'gameId': 'g1'}, auth: auth);
    for (var i = 0;
        i < 100 && harness.library.quitCalls.isEmpty;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(harness.library.quitCalls.length, 1);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    harness.library.quitGate!.complete();
    harness.library.quitGate = null;
    final answers = await Future.wait([first, second]);
    expect(answers[0].status, 204);
    expect(answers[1].status, 204);
    expect(harness.library.quitCalls, ['g1']);
  });

  test('status reports ready once the game is on the hidden screen', () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [],
        installed: {},
        runningId: 'g1',
        runningOnPhone: true,
      ),
    );
    addTearDown(harness.close);
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';

    harness.library.shownResult = false;
    var status = await harness.get('/v1/status', auth: auth);
    expect(status.status, 200);
    expect(status.json, {
      'running': {'gameId': 'g1', 'onPhone': true, 'ready': false},
    });

    harness.library.shownResult = true;
    status = await harness.get('/v1/status', auth: auth);
    expect(status.status, 200);
    expect(status.json, {
      'running': {'gameId': 'g1', 'onPhone': true, 'ready': true},
    });
    expect(harness.library.shownCalls, 2);

    harness.library.shownError = StateError('probe failed');
    status = await harness.get('/v1/status', auth: auth);
    expect(status.status, 200);
    expect(status.json, {
      'running': {'gameId': 'g1', 'onPhone': true, 'ready': false},
    });
    harness.library.shownError = null;

    harness.library.data = PhoneLibraryData(
      games: [_simpleGame('g1')],
      groups: [],
      installed: {},
      runningId: 'g1',
      runningOnPhone: false,
    );
    harness.library.shownCalls = 0;
    status = await harness.get('/v1/status', auth: auth);
    expect(status.status, 200);
    expect(status.json, {
      'running': {'gameId': 'g1', 'onPhone': false, 'ready': true},
    });
    expect(harness.library.shownCalls, 0);

    final library = await harness.get('/v1/library', auth: auth);
    expect(library.status, 200);
    expect(
      (library.json['running'] as Map<String, dynamic>).keys.toSet(),
      {'gameId', 'onPhone'},
    );
  });

  test('huge and broken bodies fail but the server keeps answering', () async {
    final harness = await _startHarness(
      data: _emptyData(),
    );
    addTearDown(harness.close);
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    final big = await harness.post(
      '/v1/play',
      {'gameId': 'x' * 20000},
      auth: auth,
    );
    expect(big.status, 413);
    final broken = await harness.post('/v1/play', '{oops', auth: auth);
    expect(broken.status, 400);
    expect(broken.json, {'error': 'bad-request'});
    final status = await harness.get('/v1/status', auth: auth);
    expect(status.status, 200);
    expect(status.json, {'running': isNull});
  });

  test('stop frees the port and ends open connections', () async {
    final harness = await _startHarness(data: _emptyData());
    addTearDown(harness.close);
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final secret = paired['secret'] as String;
    final auth = 'Bearer ${paired['phoneId']}.$secret';
    expect(harness.link.isRunning, isTrue);
    final status = await harness.get('/v1/status', auth: auth);
    expect(status.status, 200);
    final pending = await harness.client.postUrl(
      harness._base.resolve('/v1/play'),
    );
    pending.headers.set('authorization', auth);
    pending.headers.contentType = ContentType.json;
    pending.add(utf8.encode('{"gameId":'));
    await pending.flush();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await harness.link.stop();
    expect(harness.link.isRunning, isFalse);
    await expectLater(pending.close(), throwsA(isA<Exception>()));
    await expectLater(
      harness.get('/v1/status', auth: auth),
      throwsA(isA<Exception>()),
    );
    final linkFile = File(p.join(harness.temp.path, 'phone', 'link.json'));
    expect(linkFile.existsSync(), isTrue);
    expect(FileStat.statSync(linkFile.path).mode & 0x1FF, 0x180);
    final linkText = await linkFile.readAsString();
    expect(linkText, contains(sha256.convert(utf8.encode(secret)).toString()));
    expect(linkText, isNot(contains(secret)));
    await _expectNoTmpLeftovers(harness.temp);
    final fresh = PhoneLink(
      dir: harness.dir,
      library: harness.library,
      phones: harness.phones,
      pcName: () => 'TestPC',
      clock: () => harness.now,
      random: Random(7),
    );
    await fresh.start('127.0.0.1', port: harness.port);
    addTearDown(fresh.stop);
    expect(fresh.isRunning, isTrue);
  });

  test('concurrent phone changes never resurrect a removed phone', () async {
    final harness = await _startHarness(data: _emptyData());
    addTearDown(harness.close);
    final linkFile = File(p.join(harness.temp.path, 'phone', 'link.json'));
    await linkFile.parent.create(recursive: true);
    final addedAt = harness.now.toUtc().toIso8601String();
    await linkFile.writeAsString(jsonEncode({
      'phones': [
        {'id': 'a', 'secretHash': 'x', 'addedAt': addedAt},
        {'id': 'b', 'secretHash': 'y', 'addedAt': addedAt},
        {'id': 'c', 'secretHash': 'z', 'addedAt': addedAt},
      ],
    }));
    await Future.wait([
      harness.link.removePhone('a'),
      harness.link.removePhone('b'),
    ]);
    final stored = jsonDecode(await linkFile.readAsString()) as Map;
    expect(
      (stored['phones'] as List)
          .map((entry) => (entry as Map)['id'])
          .toList(),
      ['c'],
    );
    expect(harness.phones.removed, containsAll(['a', 'b']));
    await _expectNoTmpLeftovers(harness.temp);
  });

  test('a slow body trickle is dropped after the whole-body limit', () async {
    final harness = await _startHarness(
      bodyTimeout: const Duration(milliseconds: 300),
    );
    addTearDown(harness.close);
    final request =
        await harness.client.postUrl(harness._base.resolve('/v1/pair'));
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode('{"token":'));
    await request.flush();
    var dropped = false;
    for (var i = 0; i < 10 && !dropped; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      try {
        request.add([32]);
        await request.flush();
      } catch (_) {
        dropped = true;
      }
    }
    try {
      final response = await request.close();
      await response.drain();
    } catch (_) {
      dropped = true;
    }
    expect(dropped, isTrue);
    final status = await harness.get('/v1/status');
    expect(status.status, 401);
  });

  test('an address with bad percent-encoding answers like any unknown path',
      () async {
    final harness = await _startHarness();
    addTearDown(harness.close);
    Future<_Response> bad({String? auth}) async {
      final request = await harness.client
          .getUrl(harness._base.resolve('/v1/%c0%80'));
      if (auth != null) request.headers.set('authorization', auth);
      final response = await request.close();
      return _Response(
        response.statusCode,
        response.headers,
        await _drain(response),
      );
    }

    final noAuth = await bad();
    expect(noAuth.status, 401);
    expect(noAuth.json, {'error': 'not-paired'});
    final paired = await _pair(harness, token: _pairToken(harness.link));
    final auth = 'Bearer ${paired['phoneId']}.${paired['secret']}';
    final authed = await bad(auth: auth);
    expect(authed.status, 404);
    expect(authed.json, {'error': 'not-found'});
  });

  test('pbkdf2 matches fixed vectors', () {
    String hex(List<int> bytes) =>
        bytes.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
    expect(
      hex(PairingCodeCrypto.pbkdf2(utf8.encode('password'), utf8.encode('salt'), 1, 32)),
      '120fb6cffcf8b32c43e7225256c4f837a86548c'
      '92ccc35480805987cb70be17b',
    );
    expect(
      hex(PairingCodeCrypto.pbkdf2(utf8.encode('password'), utf8.encode('salt'), 2, 32)),
      'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef'
      '3c251dfd6e2d85a95474c43',
    );
    expect(
      hex(
        PairingCodeCrypto.pbkdf2(utf8.encode('password'), utf8.encode('salt'), 4096, 32),
      ),
      'c5e478d59288c841aa530db6845c4c8d962893a0'
      '01ce4e11a4963873aa98134a',
    );
    expect(hex(pairingKey('K7QX3MPD')), '8c303a890ebe5b5b5d539ce23e80285'
        '0c68a67585cb015adce5d329334007b0b');
  });

  test('manual codes use only the allowed characters', () async {
    final harness = await _startHarness();
    addTearDown(harness.close);
    final pattern = RegExp(r'^[ABCDEFGHJKMNPQRSTVWXYZ23456789]{4} '
        r'[ABCDEFGHJKMNPQRSTVWXYZ23456789]{4}$');
    final seen = <String>{};
    for (var i = 0; i < 12; i++) {
      final code = harness.link.newPairingCode();
      expect(code.manual, matches(pattern));
      expect(code.expiresAt.difference(harness.now), _fiveMinutes);
      seen.add(code.manual);
    }
    expect(seen.length, greaterThan(1));
  });

  test('pairs with the typed code and answers with a checkable proof',
      () async {
    final harness = await _startHarness(
      data: PhoneLibraryData(
        games: [_simpleGame('g1')],
        groups: [],
        installed: {},
        runningId: null,
        runningOnPhone: false,
      ),
    );
    addTearDown(harness.close);
    final code = harness.link.newPairingCode();
    final key = pairingKey(code.manual.replaceAll(' ', ''));
    final serverHash = sha256.convert(singleCertificateDer(_testCert)!).bytes;
    final phoneHash = sha256.convert(singleCertificateDer(_testCert)!).bytes;
    final nonce = List<int>.generate(16, (_) => Random().nextInt(256));
    final response = await harness.post('/v1/pair-code', {
      'name': '  My Phone\t',
      'certificate': _testCert,
      'nonce': _b64(nonce),
      'proof': _b64(_proofBytes(key, 'phone', serverHash, phoneHash, nonce)),
    });
    expect(response.status, 200);
    final body = response.json;
    expect(body['phoneId'], 'phone-1');
    expect(body['pcName'], 'TestPC');
    expect(body['secret'], isA<String>());
    expect(
      body['proof'],
      _b64(_proofBytes(key, 'pc', serverHash, phoneHash, nonce)),
    );
    final auth = 'Bearer ${body['phoneId']}.${body['secret']}';
    final library = await harness.get('/v1/library', auth: auth);
    expect(library.status, 200);
  });

  test('wrong codes, wrong hashes and replays give 403 and five ends both',
      () async {
    final harness = await _startHarness();
    addTearDown(harness.close);
    Future<_Response> pairCode(String manual, List<int> serverHash) {
      final key = pairingKey(manual.replaceAll(' ', ''));
      final phoneHash = sha256.convert(singleCertificateDer(_testCert)!).bytes;
      final nonce = List<int>.generate(16, (_) => Random().nextInt(256));
      return harness.post('/v1/pair-code', {
        'name': 'Phone',
        'certificate': _testCert,
        'nonce': _b64(nonce),
        'proof': _b64(_proofBytes(key, 'phone', serverHash, phoneHash, nonce)),
      });
    }

    final code = harness.link.newPairingCode();
    final token = Uri.parse(code.text).queryParameters['t']!;
    final serverHash = sha256.convert(singleCertificateDer(_testCert)!).bytes;
    final wrongHash = sha256.convert([1, 2, 3]).bytes;
    var wrong = await pairCode('AAAAAAAA', serverHash);
    expect(wrong.status, 403);
    expect(wrong.json, {'error': 'code-expired'});
    wrong = await pairCode(code.manual, wrongHash);
    expect(wrong.status, 403);
    expect(wrong.json, {'error': 'code-expired'});
    final key = pairingKey(code.manual.replaceAll(' ', ''));
    final phoneHash = sha256.convert(singleCertificateDer(_testCert)!).bytes;
    final nonce = List<int>.generate(16, (_) => Random().nextInt(256));
    final proof = _b64(_proofBytes(key, 'phone', serverHash, phoneHash, nonce));
    final good = await harness.post('/v1/pair-code', {
      'name': 'Phone',
      'certificate': _testCert,
      'nonce': _b64(nonce),
      'proof': proof,
    });
    expect(good.status, 200);
    final replay = await harness.post('/v1/pair-code', {
      'name': 'Phone',
      'certificate': _testCert,
      'nonce': _b64(nonce),
      'proof': proof,
    });
    expect(replay.status, 403);
    expect(replay.json, {'error': 'code-expired'});
    final reuse = await harness.post('/v1/pair', {
      'token': token,
      'name': 'Phone',
      'certificate': _testCert,
    });
    expect(reuse.status, 403);

    final next = harness.link.newPairingCode();
    final nextToken = Uri.parse(next.text).queryParameters['t']!;
    final nextHash = sha256.convert(singleCertificateDer(_testCert)!).bytes;
    for (var i = 0; i < 3; i++) {
      final attempt = await harness.post('/v1/pair', {
        'token': 'wrong-$i',
        'name': 'Phone',
        'certificate': _testCert,
      });
      expect(attempt.status, 403);
    }
    for (var i = 0; i < 2; i++) {
      final attempt = await pairCode('AAAAAAAA', nextHash);
      expect(attempt.status, 403);
      expect(attempt.json, {'error': 'code-expired'});
    }
    final killedCode = await pairCode(next.manual, nextHash);
    expect(killedCode.status, 403);
    expect(killedCode.json, {'error': 'code-expired'});
    final killedToken = await harness.post('/v1/pair', {
      'token': nextToken,
      'name': 'Phone',
      'certificate': _testCert,
    });
    expect(killedToken.status, 403);
    expect(killedToken.json, {'error': 'code-expired'});
  });
}
