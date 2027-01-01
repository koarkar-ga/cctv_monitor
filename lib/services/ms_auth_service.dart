import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class CctvUser {
  const CctvUser({
    required this.id,
    required this.username,
    required this.fullName,
    required this.role,
    required this.allowedDevices,
    required this.canPlayback,
    required this.isActive,
    this.isHoAdmin = false,
    this.subscriptionPlan = 'pro',
    this.subscriptionStatus = 'active',
    this.subscriptionExpiresAt,
    this.maxChannels = 32,
  });

  final int id;
  final String username;
  final String fullName;
  final String role; // 'admin' | 'viewer'
  final List<String> allowedDevices; // empty => all devices
  final bool canPlayback;
  final bool isActive;
  final bool isHoAdmin;
  final String subscriptionPlan; // trial | basic | pro | enterprise
  final String subscriptionStatus; // active | expired | suspended
  final DateTime? subscriptionExpiresAt;
  final int maxChannels;

  bool get isAdmin => role == 'admin' || isHoAdmin;

  bool get isSubscriptionValid {
    if (isHoAdmin) return true;
    if (subscriptionStatus.toLowerCase() != 'active') return false;
    if (subscriptionExpiresAt != null && DateTime.now().isAfter(subscriptionExpiresAt!)) {
      return false;
    }
    return true;
  }

  bool canAccessDevice(String serialNo) {
    if (isAdmin || allowedDevices.isEmpty) return true;
    return allowedDevices.contains(serialNo);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'full_name': fullName,
        'role': role,
        'allowed_devices': allowedDevices,
        'can_playback': canPlayback,
        'is_active': isActive,
        'is_ho_admin': isHoAdmin,
        'subscription_plan': subscriptionPlan,
        'subscription_status': subscriptionStatus,
        'subscription_expires_at': subscriptionExpiresAt?.toIso8601String(),
        'max_channels': maxChannels,
      };

  factory CctvUser.fromJson(Map<String, dynamic> j) => CctvUser(
        id: int.tryParse('${j['id'] ?? 0}') ?? 0,
        username: '${j['username'] ?? ''}',
        fullName: '${j['full_name'] ?? j['username'] ?? ''}',
        role: '${j['role'] ?? 'viewer'}',
        allowedDevices: ((j['allowed_devices'] as List?) ?? const [])
            .map((e) => '$e')
            .where((e) => e.isNotEmpty)
            .toList(),
        canPlayback: j['can_playback'] != false,
        isActive: j['is_active'] != false,
        isHoAdmin: j['is_ho_admin'] == true,
        subscriptionPlan: '${j['subscription_plan'] ?? 'pro'}',
        subscriptionStatus: '${j['subscription_status'] ?? 'active'}',
        subscriptionExpiresAt: j['subscription_expires_at'] != null
            ? DateTime.tryParse('${j['subscription_expires_at']}')
            : null,
        maxChannels: int.tryParse('${j['max_channels'] ?? 32}') ?? 32,
      );
}

/// Connects to MS Dashboard Supabase (`ho_auth` + `cctv_users`) for CCTV authentication
/// and per-user device/camera access control.
class MsAuthService extends ChangeNotifier {
  static const String supabaseUrl = 'https://zellqsyvjfgnlwredhtt.supabase.co';
  static const String anonKey =
      'sb_publishable_-AUTIjFF1f7h2X71pwgqGw_C7fXkQO3';
  static const String _sessionKey = 'ms_cctv_user_session';

  CctvUser? currentUser;

  bool get isLoggedIn => currentUser != null;
  bool get isAdmin => currentUser?.isAdmin ?? false;

  Map<String, String> get _headers => const {
        'apikey': anonKey,
        'Authorization': 'Bearer $anonKey',
        'Content-Type': 'application/json',
        'Prefer': 'return=representation',
      };

  Future<void> loadSession() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_sessionKey);
      if (raw != null && raw.isNotEmpty) {
        currentUser = CctvUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      }
    } catch (_) {
      currentUser = null;
    }
    notifyListeners();
  }

  Future<void> _saveSession(CctvUser? user) async {
    currentUser = user;
    try {
      final p = await SharedPreferences.getInstance();
      if (user == null) {
        await p.remove(_sessionKey);
      } else {
        await p.setString(_sessionKey, jsonEncode(user.toJson()));
      }
    } catch (_) {
      // Continue in-memory if local preferences plugin is unavailable
    }
    notifyListeners();
  }

  Future<void> logout() => _saveSession(null);

  /// Authenticates against `cctv_users` first, then falls back to MS Dashboard `ho_auth`.
  Future<({bool ok, String message})> login(String username, String password) async {
    final u = username.trim();
    final pw = password.trim();
    if (u.isEmpty || pw.isEmpty) {
      return (ok: false, message: 'Username and password are required');
    }

    try {
      // 1. Check cctv_users table
      final cctvUri = Uri.parse(
        '$supabaseUrl/rest/v1/cctv_users?username=eq.${Uri.encodeQueryComponent(u)}&limit=1',
      );
      final cctvRes = await http.get(cctvUri, headers: _headers).timeout(const Duration(seconds: 12));
      if (cctvRes.statusCode == 200) {
        final rows = jsonDecode(utf8.decode(cctvRes.bodyBytes)) as List;
        if (rows.isNotEmpty) {
          final row = rows.first as Map<String, dynamic>;
          if (row['is_active'] == false) {
            return (ok: false, message: 'This CCMS account is disabled');
          }
          if ('${row['password'] ?? ''}' != pw) {
            return (ok: false, message: 'Incorrect password');
          }
          final user = CctvUser.fromJson(row);
          if (!user.isSubscriptionValid) {
            return (
              ok: false,
              message:
                  'Subscription ${user.subscriptionStatus} (${user.subscriptionPlan.toUpperCase()}). Please renew via M2S Admin Dashboard.',
            );
          }
          await _saveSession(user);
          return (ok: true, message: 'Logged in as $u');
        }
      }

      // 2. Fallback to MS Dashboard HO Admins (`ho_auth`)
      final hoUri = Uri.parse(
        '$supabaseUrl/rest/v1/ho_auth?username=eq.${Uri.encodeQueryComponent(u)}&limit=1',
      );
      final hoRes = await http.get(hoUri, headers: _headers).timeout(const Duration(seconds: 12));
      if (hoRes.statusCode == 200) {
        final rows = jsonDecode(utf8.decode(hoRes.bodyBytes)) as List;
        if (rows.isNotEmpty) {
          final row = rows.first as Map<String, dynamic>;
          if ('${row['password'] ?? ''}' != pw) {
            return (ok: false, message: 'Incorrect password');
          }
          final user = CctvUser(
            id: int.tryParse('${row['id'] ?? 0}') ?? 0,
            username: '${row['username'] ?? u}',
            fullName: '${row['name'] ?? row['username'] ?? u} (MS Dashboard Admin)',
            role: 'admin',
            allowedDevices: const [],
            canPlayback: true,
            isActive: true,
            isHoAdmin: true,
          );
          await _saveSession(user);
          return (ok: true, message: 'Logged in via MS Dashboard Admin');
        }
      }

      return (ok: false, message: 'Username not found in MS Dashboard or CCTV Users');
    } catch (e) {
      return (ok: false, message: 'Login error: $e');
    }
  }

  /// Fetches Hik-Partner Pro API credentials & download links managed in M2S Admin Dashboard (`cctv_config`).
  Future<Map<String, dynamic>?> fetchCloudConfig() async {
    try {
      final uri = Uri.parse('$supabaseUrl/rest/v1/cctv_config?id=eq.1&limit=1');
      final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final rows = jsonDecode(utf8.decode(res.bodyBytes)) as List;
        if (rows.isNotEmpty) return rows.first as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Future<List<CctvUser>> listUsers() async {
    final uri = Uri.parse('$supabaseUrl/rest/v1/cctv_users?order=id.desc');
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('Failed to load CCTV users (HTTP ${res.statusCode}): ${res.body}');
    }
    final list = jsonDecode(utf8.decode(res.bodyBytes)) as List;
    return list.map((e) => CctvUser.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> createUser({
    required String username,
    required String password,
    required String fullName,
    required String role,
    required List<String> allowedDevices,
    required bool canPlayback,
  }) async {
    final uri = Uri.parse('$supabaseUrl/rest/v1/cctv_users');
    final res = await http
        .post(
          uri,
          headers: _headers,
          body: jsonEncode({
            'username': username.trim(),
            'password': password.trim(),
            'full_name': fullName.trim(),
            'role': role,
            'allowed_devices': allowedDevices,
            'can_playback': canPlayback,
            'is_active': true,
          }),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Create user failed (HTTP ${res.statusCode}): ${res.body}');
    }
  }

  Future<void> updateUser({
    required int id,
    String? password,
    required String fullName,
    required String role,
    required List<String> allowedDevices,
    required bool canPlayback,
    required bool isActive,
  }) async {
    final uri = Uri.parse('$supabaseUrl/rest/v1/cctv_users?id=eq.$id');
    final payload = <String, dynamic>{
      'full_name': fullName.trim(),
      'role': role,
      'allowed_devices': allowedDevices,
      'can_playback': canPlayback,
      'is_active': isActive,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (password != null && password.trim().isNotEmpty) {
      payload['password'] = password.trim();
    }
    final res = await http
        .patch(uri, headers: _headers, body: jsonEncode(payload))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Update user failed (HTTP ${res.statusCode}): ${res.body}');
    }
  }
}
