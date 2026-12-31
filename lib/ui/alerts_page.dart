import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/app_state.dart';

class AlertsPage extends StatelessWidget {
  const AlertsPage({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final a = state.alerts;
    return ListenableBuilder(
      listenable: a,
      builder: (_, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Text('Real-Time Alerts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                const SizedBox(width: 12),
                Chip(
                  avatar: Icon(
                    Icons.circle,
                    size: 10,
                    color: a.connected ? Colors.greenAccent : Colors.orange,
                  ),
                  label: Text(
                    state.settings.demoMode
                        ? 'Demo Mode'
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
                ? const Center(child: Text('No alerts received yet'))
                : ListView.separated(
                    itemCount: a.events.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final e = a.events[i];
                      return ListTile(
                        leading: Icon(
                          Icons.warning_amber_rounded,
                          color: e.read ? Colors.grey : Colors.orangeAccent,
                        ),
                        title: Text('${e.type} — ${e.cameraName} (Ch ${e.channelId})'),
                        subtitle: Text(
                          '${DateFormat('yyyy-MM-dd HH:mm:ss').format(e.time)}'
                          '${e.description.isEmpty ? '' : '  ·  ${e.description}'}',
                        ),
                        trailing: TextButton.icon(
                          icon: const Icon(Icons.play_circle_outline),
                          label: const Text('Playback'),
                          onPressed: () {
                            e.read = true;
                            state.openPlayback(e);
                          },
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
