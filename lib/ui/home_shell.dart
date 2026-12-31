import 'package:flutter/material.dart';

import '../services/app_state.dart';
import 'alerts_page.dart';
import 'devices_page.dart';
import 'live_page.dart';
import 'playback_page.dart';
import 'settings_page.dart';
import 'update_dialog.dart';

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
    return Scaffold(
      body: Row(
        children: [
          ListenableBuilder(
            listenable: s.alerts,
            builder: (_, _) => NavigationRail(
              selectedIndex: _index,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: (i) {
                s.hpNetSdk.hideAllSlots();
                setState(() => _index = i);
              },
              destinations: [
                const NavigationRailDestination(
                  icon: Icon(Icons.videocam_outlined),
                  selectedIcon: Icon(Icons.videocam),
                  label: Text('Live'),
                ),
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
                const NavigationRailDestination(
                  icon: Icon(Icons.devices_outlined),
                  selectedIcon: Icon(Icons.devices),
                  label: Text('Devices'),
                ),
                const NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: Text('Settings'),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: [
                LivePage(state: s),
                PlaybackPage(state: s),
                AlertsPage(state: s),
                DevicesPage(state: s),
                SettingsPage(state: s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
