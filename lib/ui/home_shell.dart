import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import 'alerts_page.dart';
import 'devices_page.dart';
import 'live_page.dart';
import 'login_page.dart';
import 'playback_page.dart';
import 'reports_page.dart';
import 'settings_page.dart';
import 'update_dialog.dart';
import 'users_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});
  final AppState state;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  AlarmEvent? _toastEvent;
  bool _toastVisible = false;
  String? _lastToastId;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    widget.state.playbackRequest.addListener(() {
      if (widget.state.playbackRequest.value != null) {
        setState(() => _index = 1);
      }
    });
    widget.state.alerts.addListener(_onAlertsUpdated);
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoCheckUpdate());
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    widget.state.alerts.removeListener(_onAlertsUpdated);
    super.dispose();
  }

  void _onAlertsUpdated() {
    if (!mounted || !widget.state.settings.notificationsEnabled) return;
    final list = widget.state.alerts.events;
    if (list.isEmpty) return;
    final newest = list.first;
    if (newest.id == _lastToastId) return;
    _lastToastId = newest.id;
    _toastTimer?.cancel();
    setState(() {
      _toastEvent = newest;
      _toastVisible = true;
    });
    _toastTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _toastVisible = false);
    });
  }

  Future<void> _autoCheckUpdate() async {
    final s = widget.state.settings;
    if (!s.autoCheckUpdates || s.updateManifestUrl.trim().isEmpty) return;
    try {
      final info = await widget.state.updater.checkForUpdate();
      if (!mounted || info == null || !info.hasUpdate) return;
      await widget.state.hpNetSdk.hideAllSlots();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => UpdateDialog(service: widget.state.updater, info: info),
      );
    } catch (_) {
      // Silent on background startup check
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return ListenableBuilder(
      listenable: Listenable.merge([s.auth, s.settings]),
      builder: (_, _) {
        if (!s.auth.isLoggedIn) {
          return LoginPage(state: s);
        }
        final user = s.auth.currentUser!;
        final isAdmin = user.isAdmin;
        final canPlayback = isAdmin || user.canPlayback;
        final canReports = isAdmin || user.canViewReports;
        final layoutPref = s.settings.androidLayoutMode;
        final isMobileLayout = layoutPref == 'mobile' ||
            (layoutPref == 'auto' && MediaQuery.sizeOf(context).width < 700);

        final destinations = <NavigationRailDestination>[
          const NavigationRailDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam),
            label: Text('Live'),
          ),
          if (canPlayback)
            const NavigationRailDestination(
              icon: Icon(Icons.history),
              label: Text('Playback'),
            ),
          if (canReports)
            const NavigationRailDestination(
              icon: Icon(Icons.assessment_outlined),
              selectedIcon: Icon(Icons.assessment),
              label: Text('Reports'),
            ),
          NavigationRailDestination(
            icon: Badge(
              isLabelVisible: s.alerts.unread > 0,
              label: Text('${s.alerts.unread}'),
              child: const Icon(Icons.notifications_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: s.alerts.unread > 0,
              label: Text('${s.alerts.unread}'),
              child: const Icon(Icons.notifications),
            ),
            label: const Text('Alerts'),
          ),
          if (isAdmin) ...[
            const NavigationRailDestination(
              icon: Icon(Icons.devices_outlined),
              selectedIcon: Icon(Icons.devices),
              label: Text('Devices'),
            ),
            const NavigationRailDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: Text('Users'),
            ),
          ],
          const NavigationRailDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: Text('Settings'),
          ),
        ];

        final pages = <Widget>[
          LivePage(state: s),
          if (canPlayback) PlaybackPage(state: s),
          if (canReports) ReportsPage(state: s),
          AlertsPage(state: s),
          if (isAdmin) ...[
            DevicesPage(state: s),
            UsersPage(state: s),
          ],
          SettingsPage(state: s),
        ];

        final safeIndex = _index >= pages.length ? 0 : _index;

        final bodyContent = isMobileLayout
            ? SafeArea(
                child: IndexedStack(index: safeIndex, children: pages),
              )
            : Row(
                children: [
                  ListenableBuilder(
                    listenable: s.alerts,
                    builder: (_, _) => NavigationRail(
                      selectedIndex: safeIndex,
                      labelType: NavigationRailLabelType.all,
                      leading: Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 12),
                        child: Column(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.asset(
                                'assets/ccms_icon.png',
                                width: 34,
                                height: 34,
                                errorBuilder: (_, _, _) => const Icon(
                                  Icons.videocam,
                                  color: Color(0xFFE53935),
                                  size: 28,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'CCMS',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      onDestinationSelected: (i) {
                        s.hpNetSdk.hideAllSlots();
                        setState(() => _index = i);
                      },
                      trailing: Expanded(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  message: '${user.username} (${user.role})',
                                  child: CircleAvatar(
                                    radius: 14,
                                    backgroundColor: const Color(0xFFD32F2F),
                                    child: Text(
                                      user.username.isNotEmpty
                                          ? user.username[0].toUpperCase()
                                          : 'U',
                                      style: const TextStyle(fontSize: 12, color: Colors.white),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                IconButton(
                                  tooltip: 'Sign out (${user.username})',
                                  icon: const Icon(Icons.logout, size: 20),
                                  onPressed: () {
                                    s.hpNetSdk.hideAllSlots();
                                    s.hpNetSdk.stopAll();
                                    s.auth.logout();
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      destinations: destinations,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: IndexedStack(
                      index: safeIndex,
                      children: pages,
                    ),
                  ),
                ],
              );

        return Scaffold(
          bottomNavigationBar: isMobileLayout
              ? ListenableBuilder(
                  listenable: s.alerts,
                  builder: (_, _) => NavigationBar(
                    selectedIndex: safeIndex,
                    onDestinationSelected: (i) {
                      s.hpNetSdk.hideAllSlots();
                      setState(() => _index = i);
                    },
                    destinations: [
                      for (final d in destinations)
                        NavigationDestination(
                          icon: d.icon,
                          selectedIcon: d.selectedIcon,
                          label: (d.label as Text).data ?? '',
                        ),
                    ],
                  ),
                )
              : null,
          body: Stack(
            children: [
              bodyContent,
              if (_toastEvent != null)
                Positioned(
                  top: 14,
                  right: 14,
                  child: IgnorePointer(
                    ignoring: !_toastVisible,
                    child: AnimatedOpacity(
                      opacity: _toastVisible ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeInOut,
                      child: AnimatedSlide(
                        offset: _toastVisible ? Offset.zero : const Offset(0.08, 0),
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOutCubic,
                        child: SizedBox(
                          width: 340,
                          child: Card(
                            elevation: 10,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: Colors.orangeAccent.withValues(alpha: 0.7),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  const Icon(Icons.notifications_active,
                                      color: Colors.orangeAccent, size: 24),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${_toastEvent!.friendlyType} · Ch ${_toastEvent!.channelId}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600, fontSize: 13.5),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${_toastEvent!.deviceSerial} · ${DateFormat('HH:mm:ss').format(_toastEvent!.time)}',
                                          style: const TextStyle(
                                              fontSize: 11.5, color: Colors.white70),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () => setState(() => _toastVisible = false),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
