import 'dart:convert';

import '../models/models.dart';
import 'digest_client.dart';
import 'settings.dart';

/// Hik DeviceGateway V1.8.2 REST API client (HTTP Digest Auth).
class GatewayClient {
  GatewayClient(this.s);
  final AppSettings s;

  DigestHttpClient get _http =>
      DigestHttpClient(username: s.username, password: s.password);

  String get _base => s.gatewayUrl.replaceAll(RegExp(r'/+$'), '');

  Uri _uri(String path) => Uri.parse('$_base$path');

  String _isoLocal(DateTime d) {
    String t(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${t(d.month)}-${t(d.day)}T${t(d.hour)}:${t(d.minute)}:${t(d.second)}';
  }

  String _isoUtc(DateTime d) {
    final u = d.toUtc();
    String t(int n) => n.toString().padLeft(2, '0');
    return '${u.year}-${t(u.month)}-${t(u.day)}T${t(u.hour)}:${t(u.minute)}:${t(u.second)}Z';
  }

  String _normalizeRtspUrl(String rawUrl) {
    final url = rawUrl.replaceAll('&amp;', '&').trim();
    if (url.startsWith('rtsp://')) return url;
    final gw = Uri.parse(_base);
    final path = url.startsWith('/') ? url : '/$url';
    return 'rtsp://${gw.host}:554$path';
  }

  /// POST /ISAPI/ContentMgmt/DeviceMgmt/deviceList?format=json
  Future<List<Camera>> fetchCameras() async {
    if (s.demoMode) return [..._demoCameras, ...s.manualCameras];

    final payload = jsonEncode({
      'SearchDescription': {
        'position': 0,
        'maxResult': 100,
        'Filter': {
          'key': '',
          'devType': 'encodingDev',
          'protocolType': ['ehome', 'ehomeV5'],
          'devStatus': ['online', 'offline', 'sleep'],
        },
      },
    });

    final res = await _http.request(
      'POST',
      _uri('/ISAPI/ContentMgmt/DeviceMgmt/deviceList?format=json'),
      body: payload,
    );
    if (res.statusCode != 200) {
      throw Exception('Device list failed (HTTP ${res.statusCode}): ${res.body}');
    }

    final map = jsonDecode(res.body) as Map<String, dynamic>;
    final sr = map['SearchResult'] as Map<String, dynamic>?;
    final matches = (sr?['MatchList'] as List?) ?? const [];

    final cameras = <Camera>[];
    for (final item in matches) {
      final dev = (item as Map<String, dynamic>)['Device'] as Map<String, dynamic>?;
      if (dev == null) continue;
      final devIndex = '${dev['devIndex'] ?? ''}';
      final devName = '${dev['devName'] ?? devIndex}';
      final devMode = '${dev['devMode'] ?? ''}';
      final protocol = '${dev['protocolType'] ?? 'ehomeV5'}';
      final online = '${dev['devStatus'] ?? 'online'}' == 'online';
      final chCount = int.tryParse('${dev['videoChannelNum'] ?? 1}') ?? 1;
      final count = chCount < 1 ? 1 : chCount;
      for (var ch = 1; ch <= count; ch++) {
        cameras.add(Camera(
          id: '$devIndex-$ch',
          devIndex: devIndex,
          name: count == 1 ? devName : '$devName - Ch $ch',
          model: devMode,
          protocolType: protocol,
          channel: ch,
          online: online,
        ));
      }
    }
    return [...cameras, ...s.manualCameras];
  }

  /// `POST /ISAPI/System/streamMedia?format=json&devIndex=<uuid>` (method: preview)
  Future<String> getLiveStreamUrl(Camera cam) async {
    if (cam.customRtspUrl.isNotEmpty) return cam.customRtspUrl;
    if (s.demoMode) {
      return 'rtsp://127.0.0.1:554/dac/realplay/${cam.devIndex}${cam.channel}/SUB/TCP?streamform=rtp';
    }
    final payload = jsonEncode({
      'StreamInfo': {
        'id': '${cam.channel}',
        'streamType': s.streamType,
        'method': 'preview',
      },
    });
    final res = await _http.request(
      'POST',
      _uri('/ISAPI/System/streamMedia?format=json&devIndex=${cam.devIndex}'),
      body: payload,
    );
    if (res.statusCode != 200) {
      throw Exception('Stream URL failed (HTTP ${res.statusCode}): ${res.body}');
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    final url = '${map['MediaAccessInfo']?['URL'] ?? ''}';
    if (url.isEmpty) throw Exception('Empty MediaAccessInfo.URL');
    return _normalizeRtspUrl(url);
  }

  /// `POST /ISAPI/System/streamMedia?format=json&devIndex=<uuid>` (method: playback)
  Future<String> getPlaybackStreamUrl(
    Camera cam,
    DateTime start,
    DateTime end,
  ) async {
    if (cam.customRtspUrl.isNotEmpty) return cam.customRtspUrl;
    if (s.demoMode) {
      return 'rtsp://127.0.0.1:554/dac/playback/camera/${cam.devIndex}${cam.channel}/SUB/TCP?streamform=rtp';
    }
    final payload = jsonEncode({
      'StreamInfo': {
        'id': '${cam.channel}',
        'streamType': s.streamType,
        'method': 'playback',
        'PlayBackParams': {
          'startTime': _isoLocal(start),
          'endTime': _isoLocal(end),
        },
      },
    });
    final res = await _http.request(
      'POST',
      _uri('/ISAPI/System/streamMedia?format=json&devIndex=${cam.devIndex}'),
      body: payload,
    );
    if (res.statusCode != 200) {
      throw Exception('Playback URL failed (HTTP ${res.statusCode}): ${res.body}');
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    final url = '${map['MediaAccessInfo']?['URL'] ?? ''}';
    if (url.isEmpty) throw Exception('Empty MediaAccessInfo.URL');
    return _normalizeRtspUrl(url);
  }

  /// `POST /ISAPI/ContentMgmt/search?format=json&devIndex=<uuid>`
  Future<List<RecordingSegment>> searchRecordings(
    Camera cam,
    DateTime start,
    DateTime end,
  ) async {
    if (s.demoMode) {
      return [
        RecordingSegment(
          startTime: start,
          endTime: start.add(const Duration(minutes: 30)),
          playbackUri:
              'rtsp://127.0.0.1:554/Streaming/tracks/${cam.channel * 100 + 1}/?demo=1',
          trackId: cam.channel * 100 + 1,
          codecType: 'H.264',
        ),
      ];
    }
    final trackId = cam.channel * 100 + 1;
    final payload = jsonEncode({
      'CMSearchDescription': {
        'searchID': 'SEARCH-${DateTime.now().millisecondsSinceEpoch}',
        'trackIDList': [
          {'trackID': trackId},
        ],
        'timeSpanList': [
          {
            'timeSpan': {
              'startTime': _isoUtc(start),
              'endTime': _isoUtc(end),
            },
          },
        ],
        'contentTypeList': [
          {'contentType': 'video'},
        ],
        'maxResults': 40,
        // Exact field spelling per Hik DeviceGateway V1.8.2 Developer Guide A.18
        'searchResultPostion': 0,
        'metadataList': [
          {'metadataDescriptor': 'recordType.meta.hikvision.com'},
        ],
      },
    });
    final res = await _http.request(
      'POST',
      _uri('/ISAPI/ContentMgmt/search?format=json&devIndex=${cam.devIndex}'),
      body: payload,
    );
    if (res.statusCode != 200) {
      throw Exception('Recording search failed (HTTP ${res.statusCode}): ${res.body}');
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    final matches = (map['CMSearchResult']?['matchList'] as List?) ?? const [];
    final out = <RecordingSegment>[];
    for (final m in matches) {
      final item = (m as Map<String, dynamic>)['searchMatchItem'] as Map<String, dynamic>?;
      if (item == null) continue;
      final span = item['timeSpan'] as Map<String, dynamic>? ?? const {};
      final desc = item['mediaSegmentDescriptor'] as Map<String, dynamic>? ?? const {};
      final uri = '${desc['playbackURI'] ?? ''}';
      if (uri.isEmpty) continue;
      out.add(RecordingSegment(
        startTime: DateTime.tryParse('${span['startTime'] ?? ''}')?.toLocal() ?? start,
        endTime: DateTime.tryParse('${span['endTime'] ?? ''}')?.toLocal() ?? end,
        playbackUri: _normalizeRtspUrl(uri),
        trackId: int.tryParse('${item['trackID'] ?? trackId}') ?? trackId,
        codecType: '${desc['codecType'] ?? ''}',
      ));
    }
    return out;
  }

  /// `DELETE /ISAPI/Event/notification/unSubscribeDeviceMgmt/<ID>?format=json`
  Future<void> unsubscribeAlarms(int subscriptionId) async {
    if (s.demoMode) return;
    try {
      await _http.request(
        'DELETE',
        _uri('/ISAPI/Event/notification/unSubscribeDeviceMgmt/$subscriptionId?format=json'),
      );
    } catch (_) {}
  }

  /// Opens the multipart/mixed alarm subscription stream.
  Future<({dynamic client, dynamic response})> openAlarmStream() {
    final payload = jsonEncode({
      'SubscribeDeviceMgmt': {
        'eventMode': 'all',
        'defenceMode': 'all',
      },
    });
    return _http.openStream(
      'POST',
      _uri('/ISAPI/Event/notification/subscribeDeviceMgmt?format=json'),
      body: payload,
    );
  }
}

const _demoCameras = [
  Camera(
    id: 'demo-1-1',
    devIndex: '2cd6716d-767f-4756-ac55-50276a5e3b4a',
    name: 'Front Door (Demo)',
    model: 'DS-2CD2125FWD-IS',
    channel: 1,
  ),
  Camera(
    id: 'demo-2-1',
    devIndex: '2cd6716d-767f-4756-ac55-50276a5e3b4b',
    name: 'Parking Lot (Demo)',
    model: 'DS-7608NI-I2',
    channel: 1,
  ),
  Camera(
    id: 'demo-3-1',
    devIndex: '2cd6716d-767f-4756-ac55-50276a5e3b4c',
    name: 'Warehouse (Demo)',
    model: 'DS-2DF7225IX-AEL',
    channel: 1,
  ),
  Camera(
    id: 'demo-4-1',
    devIndex: '2cd6716d-767f-4756-ac55-50276a5e3b4d',
    name: 'Main Gate (Demo)',
    model: 'DS-2CD2125FWD-IS',
    channel: 1,
  ),
];
