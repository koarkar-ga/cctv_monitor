import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import 'home_shell.dart';

class _BootStep {
  _BootStep(this.label);
  final String label;
  String status = 'pending'; // pending | running | ok | warn
  String detail = '';
}

/// Startup splash screen that checks:
/// 1. Local settings & asset server
/// 2. User account login session (MS Dashboard / CCTV Users)
/// 3. Hik-Partner Pro / Cloud API connection
/// 4. Devices & Cameras inventory
/// Then routes directly to Live Screen (if logged in) or Login Page (if not).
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

    // Step 0: Asset server & settings
    _setStep(0, 'running', 'Loading configuration…');
    try {
      await s.assetServer.start();
      await s.settings.load();
      _setStep(0, 'ok', 'Configuration loaded');
    } catch (e) {
      _setStep(0, 'warn', '$e');
    }

    // Step 1: User account login check
    _setStep(1, 'running', 'Checking MS Dashboard session…');
    await s.auth.loadSession();
    s.attachAuthListener();
    final loggedIn = s.auth.isLoggedIn;
    _setStep(
      1,
      loggedIn ? 'ok' : 'warn',
      loggedIn
          ? 'Signed in as ${s.auth.currentUser!.username}'
          : 'Not signed in — will open Login Page',
    );

    // Step 2: Hik-Partner Pro / Backend API check
    _setStep(2, 'running', 'Verifying API credentials…');
    try {
      if (s.settings.mode == ConnectionMode.hikPartnerPro) {
        if (s.settings.hppAppKey.isEmpty || s.settings.hppSecretKey.isEmpty) {
          _setStep(2, 'warn', 'Hik-Partner Pro API Key not configured yet');
        } else {
          final creds = await s.hpp.getSdkCredentials();
          _setStep(2, 'ok', 'Connected (${creds.areaDomain})');
        }
      } else if (s.settings.mode == ConnectionMode.hikConnectTeams) {
        await s.hct.fetchAreas();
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
      await s.refreshAll();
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
    await Future<void>.delayed(const Duration(milliseconds: 450));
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
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            margin: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Colors.white12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.videocam_rounded, color: Color(0xFFD32F2F), size: 36),
                      SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hik TPP Monitor',
                            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'MS Dashboard · Hik-Partner Pro CCTV',
                            style: TextStyle(fontSize: 12, color: Colors.white60),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  const LinearProgressIndicator(minHeight: 3),
                  const SizedBox(height: 20),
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
