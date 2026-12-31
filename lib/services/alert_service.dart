import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:local_notifier/local_notifier.dart';

import '../models/models.dart';
import 'gateway_client.dart';
import 'hik_connect_client.dart';
import 'hik_partner_pro_client.dart';
import 'settings.dart';

/// Unified real-time alert service for:
/// - Hik-Connect for Teams OpenAPI (mq/subscribe + mq/messages + mq/messages/complete)
/// - Hik DeviceGateway V1.8.2 (multipart/mixed long-lived stream)
class AlertService extends ChangeNotifier {
  AlertService(this.settings, this.gateway, this.hct, this.hpp);
  final AppSettings settings;
  final GatewayClient gateway;
  final HikConnectClient hct;
  final HikPartnerProClient hpp;

  final List<AlarmEvent> events = [];
  final Set<String> _seen = {};

  bool connected = false;
  int? subscriptionId;
  DateTime? lastHeartbeat;
  String? lastError;

  HttpClient? _activeClient;
  StreamSubscription<String>? _streamSub;
  Timer? _watchdog;
  Timer? _reconnectTimer;
  Timer? _pollTimer;
  Timer? _demoTimer;
  bool _running = false;
  bool _pollingHct = false;
  bool _disposed = false;

  int get unread => events.where((e) => !e.read).length;

  void start() {
    stop();
    _running = true;
    if (settings.demoMode) {
      _startDemo();
    } else if (settings.mode == ConnectionMode.hikPartnerPro) {
      _startHppAlerts();
    } else if (settings.mode == ConnectionMode.hikConnectTeams) {
      _startHctAlerts();
    } else {
      _connectGateway();
    }
  }

  void stop() {
    _running = false;
    _demoTimer?.cancel();
    _demoTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _watchdog?.cancel();
    _watchdog = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _streamSub?.cancel();
    _streamSub = null;
    _activeClient?.close(force: true);
    _activeClient = null;
    final subId = subscriptionId;
    subscriptionId = null;
    connected = false;
    if (subId != null) {
      gateway.unsubscribeAlarms(subId);
    }
    if (!_disposed) notifyListeners();
  }

  void _startDemo() {
    connected = true;
    lastError = null;
    lastHeartbeat = DateTime.now();
    _pushEvent(
      AlarmEvent(
        id: 'demo-init-${DateTime.now().millisecondsSinceEpoch}',
        devIndex: 'demo-dev-1',
        deviceSerial: 'J88106219',
        channelId: 1,
        cameraId: 'hct-demo-1',
        cameraName: 'Front Door (Demo)',
        type: 'VMD',
        time: DateTime.now(),
        description: 'Motion detection alarm (Demo)',
      ),
      notifyDesktop: false,
    );
    _demoTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      lastHeartbeat = DateTime.now();
      _pushEvent(
        AlarmEvent(
          id: 'demo-${DateTime.now().millisecondsSinceEpoch}',
          devIndex: 'demo-dev-1',
          deviceSerial: 'J88106219',
          channelId: 1,
          cameraId: 'hct-demo-1',
          cameraName: 'Front Door (Demo)',
          type: 'linedetection',
          time: DateTime.now(),
          description: 'Line crossing alarm (Demo)',
        ),
        notifyDesktop: true,
      );
    });
  }

  Future<void> _startHppAlerts() async {
    if (!_running || _disposed) return;
    lastError = null;
    notifyListeners();
    try {
      await hpp.subscribeAlarms();
      connected = true;
      lastHeartbeat = DateTime.now();
      notifyListeners();
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollHppOnce());
      _pollHppOnce();
    } catch (e) {
      connected = false;
      lastError = 'Hik-Partner Pro subscribe error: $e';
      notifyListeners();
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(const Duration(seconds: 10), _startHppAlerts);
    }
  }

  Future<void> _pollHppOnce() async {
    if (!_running || _disposed || _pollingHct) return;
    _pollingHct = true;
    try {
      final list = await hpp.pullAlarmMessages();
      lastHeartbeat = DateTime.now();
      lastError = null;
      connected = true;
      for (final ev in list) {
        _pushEvent(ev, notifyDesktop: true);
      }
      if (!_disposed) notifyListeners();
    } catch (e) {
      lastError = 'HPP alarm poll error: $e';
      if (!_disposed) notifyListeners();
    } finally {
      _pollingHct = false;
    }
  }

  Future<void> _startHctAlerts() async {
    if (!_running || _disposed) return;
    lastError = null;
    notifyListeners();
    try {
      await hct.subscribeAlarms();
      connected = true;
      lastHeartbeat = DateTime.now();
      notifyListeners();
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollHctOnce());
      _pollHctOnce();
    } catch (e) {
      connected = false;
      lastError = 'Hik-Connect subscribe error: $e';
      notifyListeners();
      _reconnectTimer?.cancel();
      _reconnectTimer = Timer(const Duration(seconds: 10), _startHctAlerts);
    }
  }

  Future<void> _pollHctOnce() async {
    if (!_running || _disposed || _pollingHct) return;
    _pollingHct = true;
    try {
      final list = await hct.pullAlarmMessages();
      lastHeartbeat = DateTime.now();
      lastError = null;
      connected = true;
      for (final ev in list) {
        _pushEvent(ev, notifyDesktop: true);
      }
      if (!_disposed) notifyListeners();
    } catch (e) {
      lastError = 'Alarm poll error: $e';
      if (!_disposed) notifyListeners();
    } finally {
      _pollingHct = false;
    }
  }

  Future<void> _connectGateway() async {
    if (!_running || _disposed) return;
    _cleanupGateway();
    lastError = null;
    notifyListeners();

    try {
      final conn = await gateway.openAlarmStream();
      final httpClient = conn.client as HttpClient;
      final resp = conn.response as HttpClientResponse;
      _activeClient = httpClient;

      if (resp.statusCode != 200) {
        final body = await utf8.decoder.bind(resp).join();
        throw Exception('Subscribe failed (HTTP ${resp.statusCode}): $body');
      }

      connected = true;
      lastHeartbeat = DateTime.now();
      _resetWatchdog();
      notifyListeners();

      final buffer = StringBuffer();
      _streamSub = utf8.decoder.bind(resp).listen(
        (chunk) {
          _resetWatchdog();
          buffer.write(chunk);
          _drainJsonObjects(buffer);
        },
        onError: (Object e) {
          lastError = 'Alarm stream error: $e';
          _scheduleGatewayReconnect();
        },
        onDone: () {
          if (_running) {
            lastError = 'Alarm stream closed by gateway';
            _scheduleGatewayReconnect();
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      lastError = '$e';
      _scheduleGatewayReconnect();
    }
  }

  void _drainJsonObjects(StringBuffer buffer) {
    final text = buffer.toString();
    var depth = 0;
    var inString = false;
    var escaped = false;
    int? start;
    var lastConsumed = 0;

    for (var i = 0; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 92) {
          escaped = true;
        } else if (ch == 34) {
          inString = false;
        }
        continue;
      }
      if (ch == 34) {
        inString = true;
      } else if (ch == 123) {
        if (depth == 0) start = i;
        depth++;
      } else if (ch == 125) {
        if (depth > 0) {
          depth--;
          if (depth == 0 && start != null) {
            final jsonStr = text.substring(start, i + 1);
            lastConsumed = i + 1;
            start = null;
            _handleGatewayJson(jsonStr);
          }
        }
      }
    }

    if (lastConsumed > 0) {
      final rem = text.substring(lastConsumed);
      buffer
        ..clear()
        ..write(rem);
    } else if (text.length > 65536 && start == null) {
      buffer.clear();
    }
  }

  void _handleGatewayJson(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return;

      if (map['SubscribeDeviceMgmtRsp'] is Map) {
        final rsp = map['SubscribeDeviceMgmtRsp'] as Map;
        subscriptionId = int.tryParse('${rsp['id'] ?? ''}');
        notifyListeners();
        return;
      }

      if (map['EventNotificationAlert'] is Map<String, dynamic>) {
        final alert = map['EventNotificationAlert'] as Map<String, dynamic>;
        if ('${alert['eventType'] ?? ''}' == 'heartBeat') {
          lastHeartbeat = DateTime.now();
          notifyListeners();
          return;
        }
        _pushEvent(AlarmEvent.fromAlertJson(alert), notifyDesktop: true);
      }
    } catch (_) {}
  }

  void _pushEvent(AlarmEvent e, {required bool notifyDesktop}) {
    if (!_seen.add(e.id)) return;
    events.insert(0, e);
    if (events.length > 500) events.removeRange(500, events.length);
    if (notifyDesktop &&
        !kIsWeb &&
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      LocalNotification(
        title: '${e.type} - ${e.cameraName}',
        body: '${DateFormat('yyyy-MM-dd HH:mm:ss').format(e.time)}'
            '${e.description.isEmpty ? '' : '\n${e.description}'}',
      ).show();
    }
    if (!_disposed) notifyListeners();
  }

  void _resetWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 35), () {
      if (_running) {
        lastError = 'Heartbeat timeout (35s) — reconnecting…';
        _scheduleGatewayReconnect();
      }
    });
  }

  void _cleanupGateway() {
    _watchdog?.cancel();
    _watchdog = null;
    _streamSub?.cancel();
    _streamSub = null;
    _activeClient?.close(force: true);
    _activeClient = null;
    connected = false;
  }

  void _scheduleGatewayReconnect() {
    _cleanupGateway();
    if (!_disposed) notifyListeners();
    if (!_running) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 5), _connectGateway);
  }

  void markAllRead() {
    for (final e in events) {
      e.read = true;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
