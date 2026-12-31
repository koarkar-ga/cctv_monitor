import 'dart:io';

import 'package:flutter/services.dart';

/// Serves bundled `assets/websdk/*` over `http://127.0.0.1:<port>/` so JSPlugin's
/// Web Workers and WASM decoder load cleanly in macOS WKWebView & Windows WebView2.
class LocalAssetServer {
  HttpServer? _server;
  int get port => _server?.port ?? 0;
  String get baseUrl => 'http://127.0.0.1:$port';

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    var path = req.uri.path;
    if (path == '/' || path.isEmpty) path = '/player.html';
    if (path.contains('..')) {
      req.response
        ..statusCode = HttpStatus.forbidden
        ..close();
      return;
    }
    try {
      final data = await rootBundle.load('assets/websdk$path');
      req.response.headers.contentType = _contentType(path);
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      req.response.add(data.buffer.asUint8List());
    } catch (_) {
      req.response.statusCode = HttpStatus.notFound;
      req.response.write('Not found: $path');
    } finally {
      await req.response.close();
    }
  }

  ContentType _contentType(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html')) return ContentType.html;
    if (p.endsWith('.js')) return ContentType('application', 'javascript', charset: 'utf-8');
    if (p.endsWith('.wasm')) return ContentType('application', 'wasm');
    if (p.endsWith('.css')) return ContentType('text', 'css', charset: 'utf-8');
    if (p.endsWith('.mem')) return ContentType('application', 'octet-stream');
    return ContentType.binary;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}
