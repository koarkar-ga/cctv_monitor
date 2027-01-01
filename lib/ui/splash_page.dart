import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/update_service.dart';
import 'home_shell.dart';

class _BootStep {
  _BootStep(this.label);
  final String label;
  String status = 'pending'; // pending | running | ok | warn
  String detail = '';
}

/// Startup splash screen displaying branding (MOONSUN IT Team, Developed By Arkar Phyo,
/// current version) and running startup checks before routing to Live Screen or Login Page.
class SplashPage extends StatefulWidget {
  const SplashPage({super.key, required this.state});
  final AppState state;

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  final List<_BootStep> _steps = [
    _BootStep('Initializing system & settings'),
    _BootStep('Checking user account login session'),
    _BootStep('Checking Hik-Partner Pro API connection'),
    _BootStep('Checking devices & camera channels'),
  ];

  @override
  void initState() {
    super.initState();
    _runChecks();
  }

  Future<void> _runChecks() async {
    final s = widget.state;

    // Step 0: Asset server (desktop only) & settings
    _setStep(0, 'running', 'Loading configuration…');
    try {
      if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
        await s.assetServer.start().timeout(const Duration(seconds: 4));
      }
      await s.settings.load().timeout(const Duration(seconds: 4));
      _setStep(0, 'ok', 'Configuration loaded');
    } catch (e) {
      _setStep(0, 'warn', '$e');
    }

    // Step 1: User account login check
    _setStep(1, 'running', 'Checking MS Dashboard session…');
    try {
      await s.auth.loadSession().timeout(const Duration(seconds: 4));
      s.attachAuthListener();
      final loggedIn = s.auth.isLoggedIn;
      _setStep(
        1,
        loggedIn ? 'ok' : 'warn',
        loggedIn
            ? 'Signed in as ${s.auth.currentUser!.username}'
            : 'Not signed in — will open Login Page',
      );
    } catch (e) {
      _setStep(1, 'warn', '$e');
    }

    // Step 2: Hik-Partner Pro / Backend API check (auto-sync from M2S Dashboard if empty)
    _setStep(2, 'running', 'Verifying API credentials…');
    try {
      if (s.settings.mode == ConnectionMode.hikPartnerPro) {
        if (s.settings.hppAppKey.isEmpty || s.settings.hppSecretKey.isEmpty) {
          final cfg = await s.auth.fetchCloudConfig().timeout(const Duration(seconds: 6));
          if (cfg != null) {
            final ak = '${cfg['hpp_app_key'] ?? ''}'.trim();
            final sk = '${cfg['hpp_secret_key'] ?? ''}'.trim();
            final safe = '${cfg['hpp_safe_key'] ?? ''}'.trim();
            if (ak.isNotEmpty && sk.isNotEmpty) {
              s.settings.hppAppKey = ak;
              s.settings.hppSecretKey = sk;
              if (safe.isNotEmpty) s.settings.hppSafeKey = safe;
              await s.settings.save();
            }
          }
        }
        if (s.settings.hppAppKey.isEmpty || s.settings.hppSecretKey.isEmpty) {
          _setStep(2, 'warn', 'Hik-Partner Pro API Key not configured yet');
        } else {
          final creds = await s.hpp.getSdkCredentials().timeout(const Duration(seconds: 8));
          _setStep(2, 'ok', 'Connected (${creds.areaDomain})');
        }
      } else if (s.settings.mode == ConnectionMode.hikConnectTeams) {
        await s.hct.fetchAreas().timeout(const Duration(seconds: 8));
        _setStep(2, 'ok', 'Hik-Connect for Teams API connected');
      } else {
        _setStep(2, 'ok', 'DeviceGateway ready (${s.settings.gatewayUrl})');
      }
    } catch (e) {
      _setStep(2, 'warn', 'API check: $e');
    }

    // Step 3: Devices & cameras check
    _setStep(3, 'running', 'Fetching devices & cameras…');
    try {
      await s.refreshAll().timeout(const Duration(seconds: 10));
      final devCount = s.allDevices.length;
      final camCount = s.cameras.length;
      if (s.cameraError != null) {
        _setStep(3, 'warn', s.cameraError!);
      } else {
        _setStep(3, 'ok', 'Found $devCount device(s), $camCount camera(s)');
      }
    } catch (e) {
      _setStep(3, 'warn', '$e');
    }

    s.alerts.start();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => HomeShell(state: s),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  void _setStep(int index, String status, String detail) {
    if (!mounted) return;
    setState(() {
      _steps[index].status = status;
      _steps[index].detail = detail;
    });
  }

  Widget _iconFor(String status) {
    return switch (status) {
      'running' => const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFD32F2F)),
        ),
      'ok' => const Icon(Icons.check_circle, size: 18, color: Colors.greenAccent),
      'warn' => const Icon(Icons.info_outline, size: 18, color: Colors.orangeAccent),
      _ => const Icon(Icons.radio_button_unchecked, size: 18, color: Colors.white24),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                margin: const EdgeInsets.all(20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Colors.white12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.asset(
                              'assets/ccms_icon.png',
                              width: 46,
                              height: 46,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.videocam_rounded,
                                color: Color(0xFFD32F2F),
                                size: 38,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'CCMS',
                                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  'Cloud CCTV Monitoring System · MOONSUN IT Team',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFFFF8A80),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      const LinearProgressIndicator(minHeight: 3),
                      const SizedBox(height: 18),
                      for (final step in _steps)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: _iconFor(step.status),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      step.label,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (step.detail.isNotEmpty)
                                      Text(
                                        step.detail,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.white60,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 18),
                      const Divider(),
                      const SizedBox(height: 8),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Developed By Arkar Phyo',
                            style: TextStyle(fontSize: 12, color: Colors.white70),
                          ),
                          Text(
                            'v${UpdateService.currentVersion} (Build ${UpdateService.currentBuildNumber})',
                            style: TextStyle(fontSize: 12, color: Colors.white54),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
