import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'settings.dart';

/// Hik-Partner Pro OpenAPI V2.15.500 client.
/// Uses `POST https://api.hik-partner.com/api/hpcgw/v1/token/get`
/// and `Authorization: Bearer <accessToken>` on the returned `areaDomain`.
class HikPartnerProClient {
  HikPartnerProClient(this.s);
  final AppSettings s;

  String? _accessToken;
  String? _areaDomain;
  DateTime? _tokenExpiry;

  void clearToken() {
    _accessToken = null;
    _areaDomain = null;
    _tokenExpiry = null;
  }

  /// Ensures a valid accessToken and returns credentials for HPNetSDK (Windows / Android).
  Future<({String accessToken, String areaDomain})> getSdkCredentials() async {
    await _ensureToken();
    return (
      accessToken: _accessToken ?? '',
      areaDomain: _areaDomain ?? 'https://isgpapi.hik-partner.com',
    );
  }

  String _cleanBase(String url) => url.trim().replaceAll(RegExp(r'/+$'), '');

  /// `POST https://api.hik-partner.com/api/hpcgw/v1/token/get`
  Future<void> _ensureToken() async {
    if (_accessToken != null &&
        _areaDomain != null &&
        _tokenExpiry != null &&
        DateTime.now().isBefore(_tokenExpiry!.subtract(const Duration(minutes: 5)))) {
      return;
    }
    if (s.hppAppKey.isEmpty || s.hppSecretKey.isEmpty) {
      throw Exception('Hik-Partner Pro API Key and API Secret are required in Settings');
    }
    final uri = Uri.parse('https://api.hik-partner.com/api/hpcgw/v1/token/get');
    final res = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'appKey': s.hppAppKey, 'secretKey': s.hppSecretKey}),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('HPP Token failed (HTTP ${res.statusCode}): ${res.body}');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    if ('${body['errorCode'] ?? '0'}' != '0') {
      throw Exception('HPP Token error (${body['errorCode']}): ${body['message'] ?? res.body}');
    }
    final data = (body['data'] is Map<String, dynamic>)
        ? body['data'] as Map<String, dynamic>
        : body;
    _accessToken = '${data['accessToken'] ?? ''}'.trim();
    _areaDomain = _cleanBase('${data['areaDomain'] ?? 'https://isgpapi.hik-partner.com'}');
    final exp = int.tryParse('${data['expireTime'] ?? 0}') ?? 0;
    final expMs = exp > 9999999999 ? exp : exp * 1000;
    _tokenExpiry = expMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(expMs)
        : DateTime.now().add(const Duration(days: 6));
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    await _ensureToken();
    final uri = Uri.parse('$_areaDomain$path');
    final res = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_accessToken',
          },
          body: jsonEncode(payload),
        )
        .timeout(timeout);
    if (res.statusCode != 200) {
      throw Exception('HPP HTTP ${res.statusCode}: ${res.body}');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final code = '${body['errorCode'] ?? '0'}';
    if (code != '0') {
      if (code == 'LAP500004' || code.contains('TOKEN')) clearToken();
      throw Exception('HPP Error $code: ${body['message'] ?? res.body}');
    }
    return body;
  }

  /// `POST /api/hpcgw/v1/site/search`
  Future<List<HikArea>> fetchSites() async {
    if (s.demoMode) {
      return const [HikArea(id: 'demo-site-1', name: 'Main Site (Demo)')];
    }
    final body = await _post('/api/hpcgw/v1/site/search', {
      'search': '',
      'page': 0,
      'pageSize': 100,
    });
    final data = body['data'];
    final rows = data is Map ? (data['rows'] ?? data['list'] ?? const []) : const [];
    return (rows as List)
        .map((e) => HikArea(
              id: '${(e as Map)['id'] ?? e['siteId'] ?? ''}',
              name: '${e['siteName'] ?? e['name'] ?? e['id'] ?? ''}',
            ))
        .where((a) => a.id.isNotEmpty)
        .toList();
  }

  /// `POST /api/hpcgw/v1/device/list`
  Future<List<HikDevice>> fetchDevices() async {
    if (s.demoMode) {
      return const [
        HikDevice(
          id: 'hpp-demo-1',
          name: 'Office NVR (HPP Demo)',
          serialNo: 'Q01728482',
          model: 'DS-7608NI-I2',
          online: true,
        ),
      ];
    }
    final body = await _post('/api/hpcgw/v1/device/list', {
      'page': 1,
      'pageSize': 100,
    });
    final rows = (body['data']?['rows'] as List?) ?? const [];
    return rows.map((raw) {
      final d = raw as Map<String, dynamic>;
      return HikDevice(
        id: '${d['id'] ?? ''}',
        name: '${d['deviceName'] ?? d['deviceSerial'] ?? ''}',
        serialNo: '${d['deviceSerial'] ?? ''}'.trim(),
        category: '${d['deviceCategory'] ?? '1'}',
        model: '${d['deviceType'] ?? ''}',
        online: '${d['deviceOnlineStatus'] ?? 0}' == '1',
        addTime: '${d['deviceAddTime'] ?? ''}',
      );
    }).toList();
  }

  /// `POST /api/hpcgw/v2/device/add`
  Future<({bool ok, String message})> addDevice({
    required String serialNo,
    required String verifyCode,
    required String siteId,
  }) async {
    if (s.demoMode) {
      return (ok: true, message: 'Demo Mode: Device $serialNo added (simulated)');
    }
    if (siteId.isEmpty) {
      return (ok: false, message: 'Please select a Site first');
    }
    final body = await _post('/api/hpcgw/v2/device/add', {
      'deviceList': [
        {
          'deviceSerial': serialNo,
          'validateCode': verifyCode,
        },
      ],
      'siteId': siteId,
    });
    final data = body['data'] as Map<String, dynamic>? ?? const {};
    final okList = (data['addSuccessList'] as List?) ?? const [];
    final failList = (data['addFailedList'] as List?) ?? const [];
    if (okList.isNotEmpty) {
      return (ok: true, message: 'Device $serialNo added to site successfully');
    }
    final reason = failList.isNotEmpty
        ? '${(failList.first as Map)['failReason'] ?? 'unknown'}'
        : 'unknown error';
    return (ok: false, message: 'Add failed: $reason');
  }

  /// `POST /api/hpcgw/v1/device/delete`
  Future<void> deleteDevice(String deviceId) async {
    if (s.demoMode) return;
    await _post('/api/hpcgw/v1/device/delete', {'id': deviceId});
  }

  /// `POST /api/hpcgw/v1/device/camera/list` for each device
  Future<List<Camera>> fetchCameras() async {
    if (s.demoMode) {
      return [
        const Camera(
          id: 'hpp-demo-cam-1',
          devIndex: 'hpp-demo-1',
          deviceSerial: 'Q01728482',
          name: 'Front Door (HPP Demo)',
          model: 'Q01728482',
          protocolType: 'hpp',
          channel: 1,
        ),
        ...s.manualCameras,
      ];
    }
    final devs = await fetchDevices();
    final cams = <Camera>[];
    for (final d in devs) {
      if (d.serialNo.isEmpty) continue;
      try {
        final body = await _post('/api/hpcgw/v1/device/camera/list', {
          'deviceSerial': d.serialNo,
        });
        final list = (body['data'] as List?) ?? const [];
        for (final raw in list) {
          final c = raw as Map<String, dynamic>;
          final ch = int.tryParse('${c['channelNo'] ?? 1}') ?? 1;
          cams.add(Camera(
            id: '${d.serialNo}-$ch',
            devIndex: d.id,
            deviceSerial: d.serialNo,
            name: '${c['channelName'] ?? '${d.name} Ch $ch'}',
            model: d.model.isEmpty ? d.serialNo : d.model,
            protocolType: 'hpp',
            channel: ch,
            online: '${c['status'] ?? 1}' == '1',
          ));
        }
      } catch (_) {
        // Non-video devices (e.g. AlarmHost) may not have cameras
      }
    }
    return [...cams, ...s.manualCameras];
  }

  /// `POST /api/hpcgw/v1/mq/subscribe`
  Future<void> subscribeAlarms() async {
    if (s.demoMode) return;
    await _post('/api/hpcgw/v1/mq/subscribe', {
      'subType': 1,
      'subMode': 'all',
    });
  }

  /// `POST /api/hpcgw/v1/mq/messages` (20s long-polling) + `mq/offset`
  Future<List<AlarmEvent>> pullAlarmMessages() async {
    if (s.demoMode) return const [];
    final body = await _post(
      '/api/hpcgw/v1/mq/messages',
      {},
      timeout: const Duration(seconds: 30),
    );
    final data = body['data'];
    if (data is! Map<String, dynamic>) return const [];
    final batchId = '${data['batchId'] ?? ''}';
    final rawList = (data['list'] as List?) ?? const [];
    final out = <AlarmEvent>[];
    for (final raw in rawList) {
      if (raw is! Map<String, dynamic>) continue;
      final serial = '${raw['deviceSerial'] ?? ''}';
      final fmt = '${raw['formatType'] ?? ''}'.toUpperCase();
      final alarmData = raw['alarmData'];
      if (fmt == 'JSON' && alarmData is String) {
        try {
          final parsed = jsonDecode(alarmData) as Map<String, dynamic>;
          parsed.putIfAbsent('deviceSerial', () => serial);
          out.add(AlarmEvent.fromAlertJson(parsed));
          continue;
        } catch (_) {}
      } else if (alarmData is Map<String, dynamic>) {
        alarmData.putIfAbsent('deviceSerial', () => serial);
        out.add(AlarmEvent.fromAlertJson(alarmData));
        continue;
      }
      out.add(AlarmEvent(
        id: '$serial-${DateTime.now().microsecondsSinceEpoch}',
        devIndex: '',
        deviceSerial: serial,
        cameraId: '$serial-1',
        cameraName: serial.isEmpty ? 'Hik-Partner Pro' : serial,
        type: 'Alarm ($fmt)',
        time: DateTime.now(),
        description: '$alarmData',
      ));
    }
    if (batchId.isNotEmpty) {
      try {
        await _post('/api/hpcgw/v1/mq/offset', {'batchId': batchId});
      } catch (_) {}
    }
    return out;
  }
}
