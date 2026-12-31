import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// HTTP Digest Authentication (RFC 2617, MD5) client for Hik DeviceGateway.
class DigestHttpClient {
  DigestHttpClient({required this.username, required this.password});

  final String username;
  final String password;
  int _nc = 0;

  HttpClient _newClient({Duration? timeout}) {
    final c = HttpClient();
    c.badCertificateCallback = (_, _, _) => true; // allow LAN self-signed HTTPS
    if (timeout != null) c.connectionTimeout = timeout;
    return c;
  }

  Future<({int statusCode, String body})> request(
    String method,
    Uri uri, {
    String? body,
    String contentType = 'application/json',
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final client = _newClient(timeout: timeout);
    try {
      final resp = await _sendWithDigest(
        client,
        method,
        uri,
        body: body,
        contentType: contentType,
      ).timeout(timeout);
      final text = await utf8.decoder.bind(resp).join();
      return (statusCode: resp.statusCode, body: text);
    } finally {
      client.close(force: true);
    }
  }

  /// Opens a long-lived streaming response (for multipart alarm subscription).
  /// Caller must close [client] when done.
  Future<({HttpClient client, HttpClientResponse response})> openStream(
    String method,
    Uri uri, {
    String? body,
    String contentType = 'application/json',
  }) async {
    final client = _newClient(timeout: const Duration(seconds: 15));
    try {
      final resp = await _sendWithDigest(
        client,
        method,
        uri,
        body: body,
        contentType: contentType,
      );
      return (client: client, response: resp);
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  Future<HttpClientResponse> _sendWithDigest(
    HttpClient client,
    String method,
    Uri uri, {
    String? body,
    required String contentType,
  }) async {
    final bytes = body == null ? null : utf8.encode(body);

    Future<HttpClientResponse> sendOnce(String? authHeader) async {
      final req = await client.openUrl(method, uri);
      req.headers.set('Accept', 'application/json, multipart/mixed, */*');
      if (bytes != null) {
        req.headers.set(HttpHeaders.contentTypeHeader, contentType);
        req.contentLength = bytes.length;
      }
      if (authHeader != null) {
        req.headers.set(HttpHeaders.authorizationHeader, authHeader);
      }
      if (bytes != null) req.add(bytes);
      return req.close();
    }

    final first = await sendOnce(null);
    if (first.statusCode != 401) return first;

    final challenge = first.headers.value(HttpHeaders.wwwAuthenticateHeader);
    await first.drain<void>();
    if (challenge == null) return first;

    final auth = challenge.toLowerCase().startsWith('digest')
        ? _buildDigestHeader(method, uri, challenge)
        : 'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    return sendOnce(auth);
  }

  String _md5(String s) => md5.convert(utf8.encode(s)).toString();

  String _buildDigestHeader(String method, Uri uri, String challenge) {
    final params = <String, String>{};
    final re = RegExp(r'(\w+)=(?:"([^"]*)"|([^\s,]*))');
    for (final m in re.allMatches(challenge)) {
      params[m.group(1)!.toLowerCase()] = m.group(2) ?? m.group(3) ?? '';
    }

    final realm = params['realm'] ?? '';
    final nonce = params['nonce'] ?? '';
    final opaque = params['opaque'];
    final qopRaw = params['qop'] ?? '';
    final qop = qopRaw.split(',').map((e) => e.trim()).contains('auth')
        ? 'auth'
        : (qopRaw.isNotEmpty ? qopRaw.split(',').first.trim() : '');

    final uriPath = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    final ha1 = _md5('$username:$realm:$password');
    final ha2 = _md5('$method:$uriPath');

    String response;
    final sb = StringBuffer()
      ..write('Digest username="$username", realm="$realm", nonce="$nonce", uri="$uriPath"');

    if (qop.isNotEmpty) {
      _nc++;
      final ncStr = _nc.toRadixString(16).padLeft(8, '0');
      final rnd = Random.secure();
      final cnonce = List.generate(16, (_) => rnd.nextInt(16).toRadixString(16)).join();
      response = _md5('$ha1:$nonce:$ncStr:$cnonce:$qop:$ha2');
      sb
        ..write(', qop=$qop, nc=$ncStr, cnonce="$cnonce"')
        ..write(', response="$response"');
    } else {
      response = _md5('$ha1:$nonce:$ha2');
      sb.write(', response="$response"');
    }
    if (opaque != null && opaque.isNotEmpty) {
      sb.write(', opaque="$opaque"');
    }
    return sb.toString();
  }
}
