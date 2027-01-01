import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'alert_service.dart';
import 'gateway_client.dart';
import 'hik_connect_client.dart';
import 'hik_partner_pro_client.dart';
import 'hp_netsdk_service.dart';
import 'local_asset_server.dart';
import 'ms_auth_service.dart';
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
  final auth = MsAuthService();
  late final updater = UpdateService(settings);
  late final alerts = AlertService(settings, gateway, hct, hpp);

  List<Camera> _allCameras = [];
  List<HikDevice> _allDevices = [];
  List<HikArea> areas = [];
  String? cameraError;
  final playbackRequest = ValueNotifier<PlaybackRequest?>(null);

  List<HikDevice> get allDevices => _allDevices;

  List<HikDevice> get devices {
    final u = auth.currentUser;
    if (u == null) return _allDevices;
    return _allDevices.where((d) => u.canAccessDevice(d.serialNo)).toList();
  }

  List<Camera> get cameras {
    final u = auth.currentUser;
    if (u == null) return _allCameras;
    return _allCameras.where((c) => u.canAccessDevice(c.deviceSerial)).toList();
  }

  /// Returns the best available thumbnail source (local cached snapshot path,
  /// camera cloud URL, or latest alarm picture URL for this camera).
  String? thumbnailFor(Camera cam) {
    final cached = settings.cameraThumbnails[cam.id];
    if (cached != null && cached.isNotEmpty) return cached;
    if (cam.thumbnailUrl.isNotEmpty) return cam.thumbnailUrl;
    for (final ev in alerts.events) {
      if (ev.pictureUrl.isNotEmpty &&
          ((ev.cameraId == cam.id) ||
              (ev.deviceSerial.isNotEmpty &&
                  ev.deviceSerial == cam.deviceSerial &&
                  ev.channelId == cam.channel))) {
        return ev.pictureUrl;
      }
    }
    return null;
  }

  Future<void> saveCameraThumbnail(Camera cam, String path) async {
    if (path.isEmpty) return;
    if (settings.cameraThumbnails[cam.id] == path) return;
    settings.cameraThumbnails[cam.id] = path;
    notifyListeners();
    try {
      await settings.save();
    } catch (_) {}
  }

  bool _authAttached = false;

  void attachAuthListener() {
    if (_authAttached) return;
    _authAttached = true;
    auth.addListener(notifyListeners);
  }

  Future<void> init() async {
    await assetServer.start();
    await settings.load();
    await auth.loadSession();
    attachAuthListener();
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
      _allCameras = switch (settings.mode) {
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
      // Sync renamed device names from M2S Admin Dashboard
      final cloudAliases = await auth.fetchDeviceAliases();
      if (cloudAliases.isNotEmpty) {
        settings.deviceAliases.addAll(cloudAliases);
      }
      if (settings.mode == ConnectionMode.hikPartnerPro) {
        final raw = await hpp.fetchDevices();
        _allDevices = raw.map(_applyAlias).toList();
        areas = await hpp.fetchSites();
      } else if (settings.mode == ConnectionMode.hikConnectTeams) {
        final raw = await hct.fetchDevices();
        _allDevices = raw.map(_applyAlias).toList();
        areas = await hct.fetchAreas();
      }
      cameraError = null;
    } catch (e) {
      cameraError = '$e';
    }
    notifyListeners();
  }

  HikDevice _applyAlias(HikDevice d) {
    final alias = settings.deviceAliases[d.serialNo] ?? settings.deviceAliases[d.id];
    if (alias == null || alias.trim().isEmpty) return d;
    return HikDevice(
      id: d.id,
      name: alias,
      serialNo: d.serialNo,
      category: d.category,
      model: d.model,
      online: d.online,
      addTime: d.addTime,
    );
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
          slotId: 100,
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

  void openCameraPlayback(Camera cam, {DateTime? start, DateTime? end}) {
    final now = DateTime.now();
    playbackRequest.value = PlaybackRequest(
      cam,
      start ?? DateTime(now.year, now.month, now.day, 0, 0),
      end ?? now,
    );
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
    auth.removeListener(notifyListeners);
    alerts.dispose();
    hpNetSdk.dispose();
    assetServer.stop();
    playbackRequest.dispose();
    super.dispose();
  }
}
