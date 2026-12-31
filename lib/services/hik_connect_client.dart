import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'settings.dart';

/// Hik-Connect for Teams (HCT) OpenAPI V2.15 client.
/// Supports AppKey/SecretKey auth, Add/Delete Device by Serial + Verification Code,
/// Area/Camera listing, HLS Live/Playback URLs, Recording search, and MQ Alarms.
class HikConnectClient {
  HikConnectClient(this.s);
  final AppSettings s;

  String? _accessToken;
  String? _areaDomain;
  DateTime? _tokenExpiry;

  void clearToken() {
    _accessToken = null;
    _areaDomain = null;
    _tokenExpiry = null;
  }

  String _cleanBase(String url) => url.trim().replaceAll(RegExp(r'/+$'), '');

  /// `POST https://{regionDomain}/api/hccgw/platform/v1/token/get`
  Future<void> _ensureToken() async {
    if (_accessToken != null &&
        _areaDomain != null &&
        _tokenExpiry != null &&
        DateTime.now().isBefore(_tokenExpiry!.subtract(const Duration(minutes: 5)))) {
      return;
    }
    if (s.hctAppKey.isEmpty || s.hctSecretKey.isEmpty) {
      throw Exception('Hik-Connect AppKey and SecretKey are required in Settings');
    }
    final uri = Uri.parse('${_cleanBase(s.hctRegionUrl)}/api/hccgw/platform/v1/token/get');
    final res = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'appKey': s.hctAppKey, 'secretKey': s.hctSecretKey}),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('Token request failed (HTTP ${res.statusCode}): ${res.body}');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    if ('${body['errorCode']}' != '0') {
      throw Exception('Token error (${body['errorCode']}): ${body['message'] ?? res.body}');
    }
    final data = body['data'] as Map<String, dynamic>? ?? const {};
    _accessToken = '${data['accessToken'] ?? ''}';
    _areaDomain = _cleanBase('${data['areaDomain'] ?? s.hctRegionUrl}');
    final exp = int.tryParse('${data['expireTime'] ?? 0}') ?? 0;
    // expireTime may be seconds or milliseconds
    final expMs = exp > 9999999999 ? exp : exp * 1000;
    _tokenExpiry = expMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(expMs)
        : DateTime.now().add(const Duration(days: 6));
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> payload) async {
    await _ensureToken();
    final uri = Uri.parse('$_areaDomain$path');
    final res = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Token': _accessToken!,
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('HCT HTTP ${res.statusCode}: ${res.body}');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final code = '${body['errorCode'] ?? '0'}';
    if (code != '0') {
      if (code.contains('TOKEN') || code == 'OPENAPI000007' || code == 'LAP500004') {
        clearToken();
      }
      throw Exception('HCT Error $code: ${body['message'] ?? body['data'] ?? ''}');
    }
    return body;
  }

  /// `POST /api/hccgw/resource/v1/areas/get`
  Future<List<HikArea>> fetchAreas() async {
    if (s.demoMode) {
      return const [
        HikArea(id: 'demo-area-1', name: 'Headquarters (Demo)'),
        HikArea(id: 'demo-area-2', name: 'Warehouse (Demo)'),
      ];
    }
    final body = await _post('/api/hccgw/resource/v1/areas/get', {
      'pageIndex': 1,
      'pageSize': 200,
      'filter': {'parentAreaID': '-1', 'includeSubArea': 1},
    });
    final list = (body['data']?['area'] as List?) ?? const [];
    return list
        .map((e) => HikArea(
              id: '${(e as Map)['id'] ?? ''}',
              name: '${e['name'] ?? ''}',
            ))
        .where((a) => a.id.isNotEmpty)
        .toList();
  }

  /// `POST /api/hccgw/resource/v1/devices/get`
  Future<List<HikDevice>> fetchDevices() async {
    if (s.demoMode) {
      return const [
        HikDevice(
          id: 'demo-dev-1',
          name: 'Office NVR (Demo)',
          serialNo: 'J88106219',
          model: 'DS-7608NI-I2',
          online: true,
        ),
        HikDevice(
          id: 'demo-dev-2',
          name: 'Front Gate IPC (Demo)',
          serialNo: 'G81652987',
          model: 'DS-2CD2125FWD-IS',
          online: true,
        ),
      ];
    }
    final body = await _post('/api/hccgw/resource/v1/devices/get', {
      'pageIndex': 1,
      'pageSize': 200,
      'deviceCategory': 'encodingDevice',
    });
    final list = (body['data']?['device'] as List?) ?? const [];
    return list.map((raw) {
      final d = raw as Map<String, dynamic>;
      return HikDevice(
        id: '${d['id'] ?? ''}',
        name: '${d['name'] ?? d['serialNo'] ?? ''}',
        serialNo: '${d['serialNo'] ?? ''}',
        category: '${d['category'] ?? 'encodingDevice'}',
        model: '${d['type'] ?? ''}',
        online: '${d['onlineStatus'] ?? 0}' == '1',
        addTime: '${d['addTime'] ?? ''}',
      );
    }).toList();
  }

  /// `POST /api/hccgw/resource/v1/devices/add` — Add device by Serial No. + Verification Code.
  Future<({bool ok, String message, String deviceId})> addDevice({
    required String name,
    required String serialNo,
    required String verifyCode,
    String areaId = '',
    String streamSecretKey = '',
    String timeZoneId = '26',
  }) async {
    if (s.demoMode) {
      return (
        ok: true,
        message: 'Demo Mode: Device $serialNo added (simulated)',
        deviceId: 'demo-$serialNo',
      );
    }
    final body = await _post('/api/hccgw/resource/v1/devices/add', {
      'deviceCategory': 'encodingDevice',
      'deviceInfo': {
        'name': name.isEmpty ? serialNo : name,
        'ezvizSerialNo': serialNo,
        'ezvizVerifyCode': verifyCode,
        'userName': '',
        'password': '',
        'streamSecretKey': streamSecretKey.isEmpty ? verifyCode : streamSecretKey,
      },
      'importToArea': {
        'areaID': areaId,
        'enable': areaId.isNotEmpty ? '1' : '0',
      },
      'timeZone': {
        'id': timeZoneId,
        'applyToDevice': '0',
      },
    });

    final resp = body['data']?['addDeviceResponse'] as Map<String, dynamic>? ?? const {};
    final succeeded = int.tryParse('${resp['succeeded'] ?? 0}') ?? 0;
    final list = (resp['deviceList'] as List?) ?? const [];
    final first = list.isNotEmpty ? list.first as Map<String, dynamic> : const <String, dynamic>{};
    if (succeeded > 0) {
      return (
        ok: true,
        message: 'Added ${first['deviceSerial'] ?? serialNo} successfully',
        deviceId: '${first['deviceId'] ?? ''}',
      );
    }
    return (
      ok: false,
      message: 'Add failed (${first['errorCode'] ?? 'unknown'})',
      deviceId: '',
    );
  }

  /// `POST /api/hccgw/resource/v1/devices/delete`
  Future<void> deleteDevice(String deviceId, {String category = 'encodingDevice'}) async {
    if (s.demoMode) return;
    await _post('/api/hccgw/resource/v1/devices/delete', {
      'deviceID': [deviceId],
      'deviceCategory': category,
    });
  }

  /// `POST /api/hccgw/resource/v1/areas/cameras/get`
  Future<List<Camera>> fetchCameras() async {
    if (s.demoMode) {
      return [..._demoHctCameras, ...s.manualCameras];
    }
    final body = await _post('/api/hccgw/resource/v1/areas/cameras/get', {
      'pageIndex': 1,
      'pageSize': 200,
      'filter': {'areaID': '-1', 'includeSubArea': '1'},
    });
    final list = (body['data']?['camera'] as List?) ?? const [];
    final cams = <Camera>[];
    for (final raw in list) {
      final c = raw as Map<String, dynamic>;
      final dev = c['device'] as Map<String, dynamic>? ?? const {};
      final devInfo = dev['devInfo'] as Map<String, dynamic>? ?? const {};
      final chInfo = dev['channelInfo'] as Map<String, dynamic>? ?? const {};
      final serial = '${devInfo['serialNo'] ?? c['deviceSerial'] ?? ''}';
      final chNo = int.tryParse('${chInfo['no'] ?? c['channelNo'] ?? 1}') ?? 1;
      final resId = '${c['id'] ?? ''}';
      cams.add(Camera(
        id: resId.isNotEmpty ? resId : '$serial-$chNo',
        resourceId: resId,
        devIndex: '${devInfo['id'] ?? ''}',
        deviceSerial: serial,
        name: '${c['name'] ?? '$serial Ch $chNo'}',
        model: serial,
        protocolType: 'hct',
        channel: chNo,
        online: '${c['online'] ?? '1'}' == '1',
      ));
    }
    return [...cams, ...s.manualCameras];
  }

  String _fmtSpaceTime(DateTime d) {
    String t(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${t(d.month)}-${t(d.day)} ${t(d.hour)}:${t(d.minute)}:${t(d.second)}';
  }

  String _fmtIsoOffset(DateTime d) {
    String t(int n) => n.toString().padLeft(2, '0');
    final off = d.timeZoneOffset;
    final sign = off.isNegative ? '-' : '+';
    final hh = off.inHours.abs().toString().padLeft(2, '0');
    final mm = (off.inMinutes.abs() % 60).toString().padLeft(2, '0');
    return '${d.year}-${t(d.month)}-${t(d.day)}T${t(d.hour)}:${t(d.minute)}:${t(d.second)}$sign$hh:$mm';
  }

  /// `POST /api/hccgw/video/v1/live/address/get` (protocol=2 => HLS .m3u8)
  Future<String> getHlsUrl(
    Camera cam, {
    required String type, // '1'=live, '2'=local playback, '3'=cloud playback
    DateTime? startTime,
    DateTime? stopTime,
  }) async {
    if (s.demoMode) {
      return 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';
    }
    final payload = <String, dynamic>{
      'deviceSerial': cam.deviceSerial,
      'resourceId': cam.resourceId,
      'type': type,
      'protocol': 2, // HLS (.m3u8)
      'quality': s.streamType == 'main' ? '1' : '2',
      'expireTime': 3600,
      if (s.hctStreamCode.isNotEmpty) 'code': s.hctStreamCode,
      if (startTime != null) 'startTime': _fmtSpaceTime(startTime),
      if (stopTime != null) 'stopTime': _fmtSpaceTime(stopTime),
    };
    final body = await _post('/api/hccgw/video/v1/live/address/get', payload);
    final data = body['data'] as Map<String, dynamic>? ?? const {};
    final url = '${data['url'] ?? data['playUrl'] ?? ''}';
    if (url.isEmpty) {
      throw Exception('Empty HLS playUrl returned (check if stream encryption is enabled on device)');
    }
    return url;
  }

  /// `POST /api/hccgw/video/v1/record/element/search`
  Future<List<RecordingSegment>> searchRecordings(
    Camera cam,
    DateTime start,
    DateTime end, {
    int targetType = 0, // 0=local device, 1=cloud
  }) async {
    if (s.demoMode) {
      return [
        RecordingSegment(
          startTime: start,
          endTime: start.add(const Duration(minutes: 20)),
          codecType: 'H.264 (HCT Demo)',
          targetType: targetType,
        ),
      ];
    }
    final body = await _post('/api/hccgw/video/v1/record/element/search', {
      'pageSize': 50,
      'pageIndex': 1,
      'cameraId': cam.resourceId,
      'filter': {
        'timeType': 1,
        'beginTime': _fmtIsoOffset(start),
        'endTime': _fmtIsoOffset(end),
        'targetType': targetType,
      },
    });
    final list = (body['data']?['recordList'] as List?) ?? const [];
    return list.map((raw) {
      final r = raw as Map<String, dynamic>;
      return RecordingSegment(
        startTime: DateTime.tryParse('${r['beginTime'] ?? r['startTime'] ?? ''}')?.toLocal() ?? start,
        endTime: DateTime.tryParse('${r['endTime'] ?? ''}')?.toLocal() ?? end,
        codecType: '${r['targetType'] ?? targetType}' == '1' ? 'Cloud' : 'Local SD/NVR',
        targetType: int.tryParse('${r['targetType'] ?? targetType}') ?? targetType,
      );
    }).toList();
  }

  /// `POST /api/hccgw/alarm/v1/mq/subscribe`
  Future<void> subscribeAlarms() async {
    if (s.demoMode) return;
    await _post('/api/hccgw/alarm/v1/mq/subscribe', {
      'subscribeType': 1,
      'subscribeMode': 0, // all alarm types
    });
  }

  /// `POST /api/hccgw/alarm/v1/mq/messages` + `complete`
  Future<List<AlarmEvent>> pullAlarmMessages() async {
    if (s.demoMode) return const [];
    final body = await _post('/api/hccgw/alarm/v1/mq/messages', {
      'maxNumberPerTime': 100,
    });
    final data = body['data'];
    if (data is! Map<String, dynamic>) return const [];
    final batchId = '${data['batchId'] ?? ''}';
    final rawList = (data['messages'] ?? data['list'] ?? const []) as List;
    final out = <AlarmEvent>[];
    for (final item in rawList) {
      if (item is Map<String, dynamic>) {
        out.add(AlarmEvent.fromAlertJson(item));
      }
    }
    if (batchId.isNotEmpty) {
      try {
        await _post('/api/hccgw/alarm/v1/mq/messages/complete', {'batchId': batchId});
      } catch (_) {}
    }
    return out;
  }
}

const _demoHctCameras = [
  Camera(
    id: 'hct-demo-1',
    resourceId: 'hct-demo-1',
    devIndex: 'demo-dev-1',
    deviceSerial: 'J88106219',
    name: 'Front Door (Hik-Connect Demo)',
    model: 'J88106219',
    protocolType: 'hct',
    channel: 1,
  ),
  Camera(
    id: 'hct-demo-2',
    resourceId: 'hct-demo-2',
    devIndex: 'demo-dev-1',
    deviceSerial: 'J88106219',
    name: 'Parking Lot (Hik-Connect Demo)',
    model: 'J88106219',
    protocolType: 'hct',
    channel: 2,
  ),
  Camera(
    id: 'hct-demo-3',
    resourceId: 'hct-demo-3',
    devIndex: 'demo-dev-2',
    deviceSerial: 'G81652987',
    name: 'Warehouse (Hik-Connect Demo)',
    model: 'G81652987',
    protocolType: 'hct',
    channel: 1,
  ),
];
