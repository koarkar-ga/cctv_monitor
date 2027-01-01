import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

class AppSettings extends ChangeNotifier {
  ConnectionMode mode = ConnectionMode.hikPartnerPro;

  // Hik-Partner Pro OpenAPI + HPNetSDK
  String hppAppKey = '';
  String hppSecretKey = '';
  String hppSafeKey = '';

  // Hik-Connect for Teams (HCT) OpenAPI
  String hctRegionUrl = 'https://isgp-team.hikcentralconnect.com';
  String hctAppKey = '';
  String hctSecretKey = '';
  String hctStreamCode = '';

  // Hik DeviceGateway V1.8.2
  String gatewayUrl = 'http://127.0.0.1:80';
  String wsUrl = 'ws://127.0.0.1:7681';
  String username = 'admin';
  String password = '';

  String streamType = 'sub'; // main | sub
  bool notificationsEnabled = false; // Default OFF
  String androidLayoutMode = 'auto'; // auto | mobile | tablet
  String updateManifestUrl =
      'https://itstorage.sgp1.digitaloceanspaces.com/hik-tpp-monitor/latest.json';
  bool autoCheckUpdates = true;
  Map<String, String> deviceAliases = {};
  Map<String, String> deviceSafeKeys = {};
  Map<String, String> cameraThumbnails = {};
  List<Camera> manualCameras = [];

  /// Returns the saved Stream Key / Verification Code for a specific device serial,
  /// falling back to the global `hppSafeKey` if not set per-device.
  String safeKeyForDevice(String deviceSerial) {
    final serial = deviceSerial.trim();
    if (serial.isNotEmpty) {
      final perDev = deviceSafeKeys[serial];
      if (perDev != null && perDev.trim().isNotEmpty) {
        return perDev.trim();
      }
    }
    return hppSafeKey.trim();
  }

  Future<void> setDeviceSafeKey(String deviceSerial, String key) async {
    final serial = deviceSerial.trim();
    if (serial.isEmpty) return;
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      deviceSafeKeys.remove(serial);
    } else {
      deviceSafeKeys[serial] = trimmed;
    }
    notifyListeners();
    await save();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final m = p.getString('connectionMode') ?? 'hikPartnerPro';
    mode = switch (m) {
      'deviceGateway' => ConnectionMode.deviceGateway,
      'hikConnectTeams' => ConnectionMode.hikConnectTeams,
      _ => ConnectionMode.hikPartnerPro,
    };

    hppAppKey = p.getString('hppAppKey') ?? '';
    hppSecretKey = p.getString('hppSecretKey') ?? '';
    hppSafeKey = p.getString('hppSafeKey') ?? '';

    hctRegionUrl = p.getString('hctRegionUrl') ?? hctRegionUrl;
    hctAppKey = p.getString('hctAppKey') ?? '';
    hctSecretKey = p.getString('hctSecretKey') ?? '';
    hctStreamCode = p.getString('hctStreamCode') ?? '';

    gatewayUrl = p.getString('gatewayUrl') ?? gatewayUrl;
    wsUrl = p.getString('wsUrl') ?? wsUrl;
    username = p.getString('username') ?? username;
    password = p.getString('password') ?? password;
    streamType = p.getString('streamType') ?? streamType;
    notificationsEnabled = p.getBool('notificationsEnabled') ?? false;
    androidLayoutMode = p.getString('androidLayoutMode') ?? 'auto';
    updateManifestUrl = p.getString('updateManifestUrl') ?? updateManifestUrl;
    autoCheckUpdates = p.getBool('autoCheckUpdates') ?? autoCheckUpdates;

    final rawAliases = p.getString('deviceAliases');
    if (rawAliases != null) {
      deviceAliases = (jsonDecode(rawAliases) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, '$v'));
    }

    final rawSafeKeys = p.getString('deviceSafeKeys');
    if (rawSafeKeys != null) {
      try {
        deviceSafeKeys = (jsonDecode(rawSafeKeys) as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, '$v'));
      } catch (_) {}
    }

    final rawThumbs = p.getString('cameraThumbnails');
    if (rawThumbs != null) {
      try {
        cameraThumbnails = (jsonDecode(rawThumbs) as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, '$v'));
      } catch (_) {}
    }

    final raw = p.getString('manualCameras');
    if (raw != null) {
      manualCameras = (jsonDecode(raw) as List)
          .map((e) => Camera.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    notifyListeners();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    final m = switch (mode) {
      ConnectionMode.deviceGateway => 'deviceGateway',
      ConnectionMode.hikConnectTeams => 'hikConnectTeams',
      ConnectionMode.hikPartnerPro => 'hikPartnerPro',
    };
    await p.setString('connectionMode', m);
    await p.setString('hppAppKey', hppAppKey);
    await p.setString('hppSecretKey', hppSecretKey);
    await p.setString('hppSafeKey', hppSafeKey);

    await p.setString('hctRegionUrl', hctRegionUrl);
    await p.setString('hctAppKey', hctAppKey);
    await p.setString('hctSecretKey', hctSecretKey);
    await p.setString('hctStreamCode', hctStreamCode);

    await p.setString('gatewayUrl', gatewayUrl);
    await p.setString('wsUrl', wsUrl);
    await p.setString('username', username);
    await p.setString('password', password);
    await p.setString('streamType', streamType);
    await p.setBool('notificationsEnabled', notificationsEnabled);
    await p.setString('androidLayoutMode', androidLayoutMode);
    await p.setString('updateManifestUrl', updateManifestUrl);
    await p.setBool('autoCheckUpdates', autoCheckUpdates);
    await p.setString('deviceAliases', jsonEncode(deviceAliases));
    await p.setString('deviceSafeKeys', jsonEncode(deviceSafeKeys));
    await p.setString('cameraThumbnails', jsonEncode(cameraThumbnails));
    await p.setString(
      'manualCameras',
      jsonEncode(manualCameras.map((c) => c.toJson()).toList()),
    );
    notifyListeners();
  }
}
