import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'alert_service.dart';
import 'gateway_client.dart';
import 'hik_connect_client.dart';
import 'hik_partner_pro_client.dart';
import 'hp_netsdk_service.dart';
import 'local_asset_server.dart';
import 'settings.dart';
import 'update_service.dart';

class PlaybackRequest {
  PlaybackRequest(this.camera, this.start, this.end);
  final Camera camera;
  final DateTime start;
  final DateTime end;
}

class AppState extends ChangeNotifier {
  final settings = AppSettings();
  final assetServer = LocalAssetServer();
  late final gateway = GatewayClient(settings);
  late final hct = HikConnectClient(settings);
  late final hpp = HikPartnerProClient(settings);
  final hpNetSdk = HpNetSdkService();
  late final updater = UpdateService(settings);
  late final alerts = AlertService(settings, gateway, hct, hpp);

  List<Camera> cameras = [];
  List<HikDevice> devices = [];
  List<HikArea> areas = [];
  String? cameraError;
  final playbackRequest = ValueNotifier<PlaybackRequest?>(null);

  Future<void> init() async {
    await assetServer.start();
    await settings.load();
    await refreshAll();
    alerts.start();
  }

  Future<void> refreshAll() async {
    await refreshCameras();
    if (settings.mode != ConnectionMode.deviceGateway) {
      await refreshDevicesAndAreas();
    }
  }

  Future<void> refreshCameras() async {
    try {
      cameras = switch (settings.mode) {
        ConnectionMode.hikPartnerPro => await hpp.fetchCameras(),
        ConnectionMode.hikConnectTeams => await hct.fetchCameras(),
        ConnectionMode.deviceGateway => await gateway.fetchCameras(),
      };
      cameraError = null;
    } catch (e) {
      cameraError = '$e';
    }
    notifyListeners();
  }

  Future<void> refreshDevicesAndAreas() async {
    try {
      if (settings.mode == ConnectionMode.hikPartnerPro) {
        devices = await hpp.fetchDevices();
        areas = await hpp.fetchSites();
      } else if (settings.mode == ConnectionMode.hikConnectTeams) {
        devices = await hct.fetchDevices();
        areas = await hct.fetchAreas();
      }
      cameraError = null;
    } catch (e) {
      cameraError = '$e';
    }
    notifyListeners();
  }

  Future<void> applySettings() async {
    hct.clearToken();
    hpp.clearToken();
    hpNetSdk.resetInit();
    await settings.save();
    await refreshAll();
    alerts.start();
  }

  /// Initializes native HPNetSDK on Windows or Android using live Hik-Partner Pro credentials.
  Future<String> ensureHpNetSdkInitialized() async {
    final creds = await hpp.getSdkCredentials();
    return hpNetSdk.init(
      areaDomain: creds.areaDomain,
      accessToken: creds.accessToken,
      appKey: settings.hppAppKey,
      secretKey: settings.hppSecretKey,
    );
  }

  Future<List<RecordingSegment>> searchRecordings(
    Camera cam,
    DateTime start,
    DateTime end, {
    int targetType = 0,
  }) async {
    if (settings.mode == ConnectionMode.hikPartnerPro) {
      if (HpNetSdkService.isSupported) {
        await ensureHpNetSdkInitialized();
        return hpNetSdk.searchRecordings(
          slotId: 10,
          camera: cam,
          start: start,
          end: end,
        );
      }
      throw Exception(
        'Hik-Partner Pro Live/Playback requires HPNetSDK on Windows or Android '
        '(not available on macOS — switch to Hik-Connect for Teams or DeviceGateway on macOS).',
      );
    }
    if (settings.mode == ConnectionMode.hikConnectTeams) {
      return hct.searchRecordings(cam, start, end, targetType: targetType);
    }
    return gateway.searchRecordings(cam, start, end);
  }

  void openPlayback(AlarmEvent e) {
    final cam = cameras.where((c) => c.id == e.cameraId).firstOrNull ??
        cameras
            .where((c) =>
                (e.deviceSerial.isNotEmpty && c.deviceSerial == e.deviceSerial) ||
                (e.devIndex.isNotEmpty && c.devIndex == e.devIndex))
            .firstOrNull ??
        (cameras.isNotEmpty ? cameras.first : null);
    if (cam == null) return;
    playbackRequest.value = PlaybackRequest(
      cam,
      e.time.subtract(const Duration(seconds: 30)),
      e.time.add(const Duration(seconds: 60)),
    );
  }

  @override
  void dispose() {
    alerts.dispose();
    hpNetSdk.dispose();
    assetServer.stop();
    playbackRequest.dispose();
    super.dispose();
  }
}
