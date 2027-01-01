import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';

/// Native bridge for Hik-Partner Pro HPNetSDK on Windows (Win64 DLL) and Android (AAR).
class HpNetSdkService {
  static const _channel = MethodChannel('hik_tpp/hp_netsdk');
  static const _events = EventChannel('hik_tpp/hp_netsdk_events');

  static bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  bool _initialized = false;
  bool _handlerAttached = false;
  String? _lastInitKey;
  StreamSubscription<dynamic>? _eventSub;

  final _eventController = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get events {
    _ensureMethodHandler();
    return _eventController.stream;
  }

  void _ensureMethodHandler() {
    if (_handlerAttached || kIsWeb || !Platform.isWindows) return;
    _handlerAttached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNativeEvent' && call.arguments is Map) {
        final raw = call.arguments as Map;
        _eventController.add(raw.map((k, v) => MapEntry('$k', v)));
      }
    });
  }

  void _ensureEventStream() {
    if (_eventSub != null || kIsWeb || !Platform.isAndroid) return;
    _eventSub = _events.receiveBroadcastStream().listen(
      (event) {
        if (event is Map) {
          _eventController.add(
            event.map((k, v) => MapEntry('$k', v)),
          );
        }
      },
      onError: (_) {},
    );
  }

  Future<String> init({
    required String areaDomain,
    required String accessToken,
    required String appKey,
    required String secretKey,
  }) async {
    if (!isSupported) {
      throw UnsupportedError('HPNetSDK is only supported on Windows and Android');
    }
    final key = '$areaDomain|$appKey|$accessToken';
    if (_initialized && _lastInitKey == key) {
      return (await _channel.invokeMethod<String>('getVersion')) ?? 'HPNetSDK';
    }
    _ensureEventStream();
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('init', {
      'areaDomain': areaDomain,
      'accessToken': accessToken,
      'appKey': appKey,
      'secretKey': secretKey,
    });
    _initialized = true;
    _lastInitKey = key;
    return '${res?['version'] ?? 'HPNetSDK'}';
  }

  void resetInit() {
    _initialized = false;
    _lastInitKey = null;
  }

  Future<void> updateSlotRect({
    required int slotId,
    required double x,
    required double y,
    required double width,
    required double height,
    required bool visible,
  }) async {
    if (kIsWeb || !Platform.isWindows) return;
    await _channel.invokeMethod('updateSlotRect', {
      'slotId': slotId,
      'x': x,
      'y': y,
      'width': width,
      'height': height,
      'visible': visible,
    });
  }

  Future<void> hideAllSlots() async {
    if (kIsWeb || !Platform.isWindows) return;
    await _channel.invokeMethod('hideAllSlots');
  }

  Future<void> startLive({
    required int slotId,
    required String deviceSerial,
    required int channelNo,
    required int streamType, // 0 = main/HD, 1 = sub/fluent
    String safeKey = '',
  }) async {
    await _channel.invokeMethod('startLive', {
      'slotId': slotId,
      'deviceSerial': deviceSerial,
      'channelNo': channelNo,
      'streamType': streamType,
      'safeKey': safeKey,
    });
  }

  Future<void> stopLive(int slotId) async {
    if (!isSupported) return;
    await _channel.invokeMethod('stopLive', {'slotId': slotId});
  }

  Future<List<RecordingSegment>> searchRecordings({
    required int slotId,
    required Camera camera,
    required DateTime start,
    required DateTime end,
  }) async {
    final fmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    final raw = await _channel.invokeMethod<dynamic>('searchRecordings', {
      'slotId': slotId,
      'deviceSerial': camera.deviceSerial,
      'channelNo': camera.channel,
      'startMs': start.millisecondsSinceEpoch,
      'endMs': end.millisecondsSinceEpoch,
      'startTimeStr': fmt.format(start),
      'stopTimeStr': fmt.format(end),
    });

    final out = <RecordingSegment>[];
    if (raw is List) {
      // Android returns List<Map<startMs, endMs, type>>
      for (final item in raw) {
        if (item is! Map) continue;
        final sMs = (item['startMs'] as num?)?.toInt() ?? 0;
        final eMs = (item['endMs'] as num?)?.toInt() ?? 0;
        if (sMs <= 0 || eMs <= 0) continue;
        out.add(RecordingSegment(
          trackId: camera.channel,
          startTime: DateTime.fromMillisecondsSinceEpoch(sMs),
          endTime: DateTime.fromMillisecondsSinceEpoch(eMs),
          playbackUri: '',
          codecType: 'HPNetSDK (type ${item['type'] ?? 0})',
        ));
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      // Windows returns JSON string: {"FileSize": N, "FileList": [{"StartTime": "...", "EndTime": "..."}]}
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final list = (decoded['FileList'] as List?) ?? const [];
        for (final item in list) {
          if (item is! Map<String, dynamic>) continue;
          final s = DateTime.tryParse('${item['StartTime'] ?? ''}'.replaceFirst(' ', 'T'));
          final e = DateTime.tryParse('${item['EndTime'] ?? ''}'.replaceFirst(' ', 'T'));
          if (s == null || e == null) continue;
          out.add(RecordingSegment(
            trackId: camera.channel,
            startTime: s,
            endTime: e,
            playbackUri: '',
            codecType: 'HPNetSDK',
          ));
        }
      }
    }
    return out;
  }

  Future<void> startPlayback({
    required int slotId,
    required String deviceSerial,
    required int channelNo,
    required DateTime start,
    required DateTime end,
    String safeKey = '',
  }) async {
    final fmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    await _channel.invokeMethod('startPlayback', {
      'slotId': slotId,
      'deviceSerial': deviceSerial,
      'channelNo': channelNo,
      'startMs': start.millisecondsSinceEpoch,
      'endMs': end.millisecondsSinceEpoch,
      'startTimeStr': fmt.format(start),
      'stopTimeStr': fmt.format(end),
      'safeKey': safeKey,
    });
  }

  Future<void> stopPlayback(int slotId) async {
    if (!isSupported) return;
    await _channel.invokeMethod('stopPlayback', {'slotId': slotId});
  }

  Future<void> pausePlayback(int slotId) async {
    if (!isSupported) return;
    await _channel.invokeMethod('pausePlayback', {'slotId': slotId});
  }

  Future<void> resumePlayback(int slotId) async {
    if (!isSupported) return;
    await _channel.invokeMethod('resumePlayback', {'slotId': slotId});
  }

  Future<void> setPlaybackSpeed(int slotId, int speed) async {
    if (!isSupported) return;
    await _channel.invokeMethod('setPlaybackSpeed', {'slotId': slotId, 'speed': speed});
  }

  Future<bool> openSound(int slotId) async {
    if (!isSupported) return false;
    return (await _channel.invokeMethod<bool>('openSound', {'slotId': slotId})) ?? false;
  }

  Future<bool> closeSound(int slotId) async {
    if (!isSupported) return false;
    return (await _channel.invokeMethod<bool>('closeSound', {'slotId': slotId})) ?? false;
  }

  Future<String?> capture(int slotId) async {
    if (!isSupported) return null;
    return _channel.invokeMethod<String>('capture', {'slotId': slotId});
  }

  Future<bool> zoomPlayback(
    int slotId,
    double factor, {
    double cx = 0.5,
    double cy = 0.5,
  }) async {
    if (!isSupported) return false;
    return (await _channel.invokeMethod<bool>('zoomPlayback', {
          'slotId': slotId,
          'factor': factor,
          'cx': cx,
          'cy': cy,
        })) ??
        false;
  }

  Future<String?> downloadClip({
    required String deviceSerial,
    required int channelNo,
    required DateTime start,
    required DateTime end,
    String safeKey = '',
  }) async {
    if (!isSupported) return null;
    final fmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    return _channel.invokeMethod<String>('downloadClip', {
      'deviceSerial': deviceSerial,
      'channelNo': channelNo,
      'startMs': start.millisecondsSinceEpoch,
      'endMs': end.millisecondsSinceEpoch,
      'startTimeStr': fmt.format(start),
      'stopTimeStr': fmt.format(end),
      'safeKey': safeKey,
    });
  }

  Future<({int bytes, bool active})> getDownloadProgress() async {
    if (!isSupported) return (bytes: 0, active: false);
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('getDownloadProgress');
      final bytes = (res?['bytes'] as num?)?.toInt() ?? 0;
      final active = res?['active'] == true;
      return (bytes: bytes, active: active);
    } catch (_) {
      return (bytes: 0, active: false);
    }
  }

  Future<void> stopDownload() async {
    if (!isSupported) return;
    await _channel.invokeMethod('stopDownload');
  }

  Future<void> stopAll() async {
    if (!isSupported) return;
    await _channel.invokeMethod('stopAll');
  }

  /// Returns cumulative received bytes for live bandwidth speed calculation.
  Future<int> getRxBytes() async {
    if (!isSupported) return 0;
    try {
      final v = await _channel.invokeMethod<dynamic>('getRxBytes');
      if (v is int) return v;
      if (v is num) return v.toInt();
    } catch (_) {}
    return 0;
  }

  void dispose() {
    _eventSub?.cancel();
    _eventController.close();
  }
}
