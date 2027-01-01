import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/app_state.dart';

class AlertsPage extends StatefulWidget {
  const AlertsPage({super.key, required this.state});
  final AppState state;

  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  final Set<String> _fadingOut = {};

  Future<void> _dismissEvent(AlarmEvent e) async {
    setState(() => _fadingOut.add(e.id));
    await Future<void>.delayed(const Duration(milliseconds: 280));
    widget.state.alerts.events.removeWhere((item) => item.id == e.id);
    if (mounted) {
      setState(() => _fadingOut.remove(e.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final a = state.alerts;
    return ListenableBuilder(
      listenable: a,
      builder: (_, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Text('Real-Time Alerts',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                const SizedBox(width: 12),
                Chip(
                  avatar: Icon(
                    Icons.circle,
                    size: 10,
                    color: a.connected ? Colors.greenAccent : Colors.orange,
                  ),
                  label: Text(
                    !state.settings.notificationsEnabled
                        ? 'Disabled (Enable in Settings)'
                        : a.connected
                            ? 'Subscribed${a.subscriptionId != null ? ' #${a.subscriptionId}' : ''}'
                            : 'Disconnected',
                  ),
                ),
                if (a.lastHeartbeat != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    'HB ${DateFormat('HH:mm:ss').format(a.lastHeartbeat!)}',
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
                const Spacer(),
                IconButton(
                  tooltip: 'Reconnect alarm subscription',
                  icon: const Icon(Icons.refresh),
                  onPressed: a.start,
                ),
                TextButton(onPressed: a.markAllRead, child: const Text('Mark all read')),
              ],
            ),
          ),
          if (a.lastError != null)
            Container(
              width: double.infinity,
              color: Colors.red.shade900.withValues(alpha: 0.8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(a.lastError!, style: const TextStyle(fontSize: 12)),
            ),
          const Divider(height: 1),
          Expanded(
            child: a.events.isEmpty
                ? Center(
                    child: Text(
                      state.settings.notificationsEnabled
                          ? 'No alerts received yet'
                          : 'Alert notifications are disabled by default.\nTurn on "Enable Alert Notifications" in Settings to receive alerts.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white60),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: a.events.length,
                    itemBuilder: (_, i) {
                      final e = a.events[i];
                      return _AnimatedAlertCard(
                        key: ValueKey(e.id),
                        event: e,
                        fadingOut: _fadingOut.contains(e.id),
                        onPlayback: () {
                          e.read = true;
                          state.openPlayback(e);
                        },
                        onDismiss: () => _dismissEvent(e),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _AnimatedAlertCard extends StatefulWidget {
  const _AnimatedAlertCard({
    super.key,
    required this.event,
    required this.fadingOut,
    required this.onPlayback,
    required this.onDismiss,
  });

  final AlarmEvent event;
  final bool fadingOut;
  final VoidCallback onPlayback;
  final VoidCallback onDismiss;

  @override
  State<_AnimatedAlertCard> createState() => _AnimatedAlertCardState();
}

class _AnimatedAlertCardState extends State<_AnimatedAlertCard> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    final show = _visible && !widget.fadingOut;
    final accent = e.read ? Colors.grey : Colors.orangeAccent;

    return AnimatedOpacity(
      opacity: show ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOut,
      child: AnimatedSlide(
        offset: show ? Offset.zero : const Offset(0.03, 0),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        child: Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: e.read ? Colors.white12 : Colors.orangeAccent.withValues(alpha: 0.45),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.notifications_active_rounded, color: accent, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            e.friendlyType,
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD32F2F).withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Ch ${e.channelId}',
                              style: const TextStyle(fontSize: 11, color: Colors.redAccent),
                            ),
                          ),
                          if (e.deviceSerial.isNotEmpty)
                            Text(
                              e.deviceSerial,
                              style: const TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${DateFormat('yyyy-MM-dd HH:mm:ss').format(e.time)}'
                        '${e.description.isEmpty ? '' : '  ·  ${e.description}'}',
                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.play_circle_outline, size: 18),
                  label: const Text('Playback'),
                  onPressed: widget.onPlayback,
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: widget.onDismiss,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
