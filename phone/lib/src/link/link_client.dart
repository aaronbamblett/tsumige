// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'link_error.dart';
import 'pairing_code.dart';

class LinkResponse {
  const LinkResponse({
    required this.status,
    required this.headers,
    required this.body,
    required this.certificateDer,
  });

  final int status;
  final Map<String, String> headers;
  final Uint8List body;

  /// DER bytes of the certificate the server showed on the connection
  /// that served this response, or null when it is not available.
  final Uint8List? certificateDer;
}

class PinnedClient {
  PinnedClient({Uint8List? pin, Duration? requestTimeout})
    : _requestTimeout = requestTimeout ?? const Duration(seconds: 15),
      _pin = pin == null ? null : Uint8List.fromList(pin) {
    final context = SecurityContext();
    context.minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;
    final client = HttpClient(context: context);
    client.connectionTimeout = const Duration(seconds: 3);
    client.findProxy = (_) => 'DIRECT';
    client.autoUncompress = false;
    client.maxConnectionsPerHost = 4;
    client.badCertificateCallback = (cert, host, port) {
      _seenDer = Uint8List.fromList(cert.der);
      _seenHash = Uint8List.fromList(sha256.convert(cert.der).bytes);
      final pin = _pin;
      if (pin == null) {
        return true;
      }
      return PairingCodeCrypto.constantTimeEquals(_seenHash!, pin);
    };
    _client = client;
  }

  final Uint8List? _pin;
  final Duration _requestTimeout;
  late final HttpClient _client;
  Uint8List? _seenHash;
  Uint8List? _seenDer;

  Uint8List? get seenCertificateHash => _seenHash;
  Uint8List? get seenCertificateDer => _seenDer;

  Future<LinkResponse> get(
    Uri uri, {
    Map<String, String>? headers,
  }) => _send('GET', uri, headers: headers);

  Future<LinkResponse> post(
    Uri uri, {
    Map<String, String>? headers,
    Object? jsonBody,
  }) => _send('POST', uri, headers: headers, jsonBody: jsonBody);

  Future<LinkResponse> _send(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Object? jsonBody,
  }) async {
    HttpClientRequest? pending;
    try {
      try {
        return await _sendOnce(
          method,
          uri,
          headers: headers,
          jsonBody: jsonBody,
          onRequest: (request) => pending = request,
        ).timeout(_requestTimeout);
      } on TimeoutException {
        try {
          pending?.abort();
        } catch (_) {}
        throw const LinkOffline();
      }
    } on LinkError {
      rethrow;
    } catch (_) {
      throw const LinkOffline();
    }
  }

  Future<LinkResponse> _sendOnce(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Object? jsonBody,
    void Function(HttpClientRequest request)? onRequest,
  }) async {
    final request = method == 'POST'
        ? await _client.postUrl(uri)
        : await _client.getUrl(uri);
    onRequest?.call(request);
    request.followRedirects = false;
    headers?.forEach(request.headers.set);
    if (jsonBody != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(jsonBody));
    }
    final response = await request.close();
    // Read the peer certificate before the body: once the body is done a
    // Connection: close response destroys its own socket.
    Uint8List? certificateDer;
    try {
      final certificate = response.certificate;
      if (certificate != null) {
        certificateDer = Uint8List.fromList(certificate.der);
      }
    } catch (_) {
      certificateDer = null;
    }
    final body = await response.fold<BytesBuilder>(
      BytesBuilder(),
      (builder, chunk) => builder..add(chunk),
    );
    final responseHeaders = <String, String>{};
    response.headers.forEach((name, values) {
      responseHeaders[name] = values.join(',');
    });
    return LinkResponse(
      status: response.statusCode,
      headers: responseHeaders,
      body: Uint8List.fromList(body.takeBytes()),
      certificateDer: certificateDer,
    );
  }

  void close() {
    _client.close(force: true);
  }
}

Uri linkUri(String address, int port, String path, [Map<String, String>? query]) =>
    Uri(scheme: 'https', host: address, port: port, path: path, queryParameters: query);
