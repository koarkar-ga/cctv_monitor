import 'package:flutter/material.dart';

import '../services/app_state.dart';
import 'alerts_page.dart';
import 'devices_page.dart';
import 'live_page.dart';
import 'login_page.dart';
import 'playback_page.dart';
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

  @override
  void initState() {
    super.initState();
    widget.state.playbackRequest.addListener(() {
      if (widget.state.playbackRequest.value != null) {
        setState(() => _index = 1);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoCheckUpdate());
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
      listenable: s.auth,
      builder: (_, _) {
        if (!s.auth.isLoggedIn) {
          return LoginPage(state: s);
        }
        final user = s.auth.currentUser!;
        final isAdmin = user.isAdmin;
        final canPlayback = isAdmin || user.canPlayback;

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
            const NavigationRailDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: Text('Settings'),
            ),
          ],
        ];

        final pages = <Widget>[
          LivePage(state: s),
          if (canPlayback) PlaybackPage(state: s),
          AlertsPage(state: s),
          if (isAdmin) ...[
            DevicesPage(state: s),
            UsersPage(state: s),
            SettingsPage(state: s),
          ],
        ];

        final safeIndex = _index >= pages.length ? 0 : _index;

        return Scaffold(
          body: Row(
            children: [
              ListenableBuilder(
                listenable: s.alerts,
                builder: (_, _) => NavigationRail(
                  selectedIndex: safeIndex,
                  labelType: NavigationRailLabelType.all,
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
          ),
        );
      },
    );
  }
}
