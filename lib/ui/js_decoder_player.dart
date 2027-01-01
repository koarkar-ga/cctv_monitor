import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class JsDecoderController {
  InAppWebViewController? _web;
  bool _ready = false;
  final List<String> _pending = [];

  void _attach(InAppWebViewController c) {
    _web = c;
  }

  void _markReady() {
    _ready = true;
    for (final js in _pending) {
      _web?.evaluateJavascript(source: js);
    }
    _pending.clear();
  }

  void _run(String js) {
    if (_ready && _web != null) {
      _web!.evaluateJavascript(source: js);
    } else {
      _pending.add(js);
    }
  }

  void arrange(int split) => _run('window.hikPlayer.arrange($split);');

  void playHls({
    required String url,
    required String label,
    int wndIndex = 0,
  }) {
    _run(
      'window.hikPlayer.playHls(${jsonEncode(url)}, ${jsonEncode(label)}, $wndIndex);',
    );
  }

  void playLive({
    required String accessUrl,
    required String rtspUrl,
    required String auth,
    required int wndIndex,
  }) {
    _run(
      'window.hikPlayer.playLive(${jsonEncode(accessUrl)}, ${jsonEncode(rtspUrl)}, ${jsonEncode(auth)}, $wndIndex);',
    );
  }

  void playBack({
    required String accessUrl,
    required String rtspUrl,
    required String auth,
    int wndIndex = 0,
  }) {
    _run(
      'window.hikPlayer.playBack(${jsonEncode(accessUrl)}, ${jsonEncode(rtspUrl)}, ${jsonEncode(auth)}, $wndIndex);',
    );
  }

  void stop([int? wndIndex]) =>
      _run(wndIndex == null ? 'window.hikPlayer.stop();' : 'window.hikPlayer.stop($wndIndex);');
  void stopAll() => _run('window.hikPlayer.stopAll();');
  void pause([int wndIndex = 0]) =>
      _run('window.hikPlayer.pause ? window.hikPlayer.pause($wndIndex) : window.hikPlayer.stop($wndIndex);');
  void resume([int wndIndex = 0]) =>
      _run('window.hikPlayer.resume ? window.hikPlayer.resume($wndIndex) : null;');
  void fast([int wndIndex = 0]) => _run('window.hikPlayer.fast($wndIndex);');
  void slow([int wndIndex = 0]) => _run('window.hikPlayer.slow($wndIndex);');
  void openSound([int wndIndex = 0]) => _run('window.hikPlayer.openSound($wndIndex);');
  void closeSound() => _run('window.hikPlayer.closeSound();');
  void capture([int wndIndex = 0]) => _run('window.hikPlayer.capture($wndIndex);');
}

/// Hosts both HLS (.m3u8) for Hik-Connect for Teams AND Hikvision's Non-Plugin
/// JS Decoder (JSPlugin v1.2.0 WASM) for Hik DeviceGateway.
class JsDecoderPlayer extends StatelessWidget {
  const JsDecoderPlayer({
    super.key,
    required this.serverBaseUrl,
    required this.controller,
    this.initialSplit = 1,
    this.maxSplit = 3,
    this.onWindowSelected,
    this.onStatus,
    this.onError,
  });

  final String serverBaseUrl;
  final JsDecoderController controller;
  final int initialSplit;
  final int maxSplit;
  final ValueChanged<int>? onWindowSelected;
  final ValueChanged<String>? onStatus;
  final ValueChanged<String>? onError;

  @override
  Widget build(BuildContext context) {
    final url = '$serverBaseUrl/player.html?split=$initialSplit&maxSplit=$maxSplit';
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        transparentBackground: false,
        mediaPlaybackRequiresUserGesture: false,
      ),
      onReceivedServerTrustAuthRequest: (_, _) async => ServerTrustAuthResponse(
        action: ServerTrustAuthResponseAction.PROCEED,
      ),
      onWebViewCreated: (c) {
        controller._attach(c);
        c.addJavaScriptHandler(
          handlerName: 'onEvent',
          callback: (args) {
            if (args.isEmpty) return;
            final type = '${args[0]}';
            final data = args.length > 1 && args[1] is Map
                ? Map<String, dynamic>.from(args[1] as Map)
                : <String, dynamic>{};
            if (type == 'ready') {
              controller._markReady();
            } else if (type == 'select') {
              final wnd = int.tryParse('${data['wnd'] ?? 0}') ?? 0;
              onWindowSelected?.call(wnd);
            } else if (type == 'status') {
              onStatus?.call('${data['msg'] ?? ''}');
            } else if (type == 'error') {
              onError?.call('${data['msg'] ?? 'Playback error'}');
            }
          },
        );
      },
    );
  }
}
