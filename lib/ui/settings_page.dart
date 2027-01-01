import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/update_service.dart';
import 'update_dialog.dart';

const _hctRegions = {
  'Singapore / Asia-Pacific': 'https://isgp-team.hikcentralconnect.com',
  'Europe': 'https://ieu-team.hikcentralconnect.com',
  'North America': 'https://ius-team.hikcentralconnect.com',
  'South America': 'https://isa-team.hikcentralconnect.com',
  'India': 'https://iind-team.hikcentralconnect.com',
  'Russia': 'https://team.hikcentralconnectru.com',
};

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.state});
  final AppState state;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late ConnectionMode _mode = widget.state.settings.mode;
  late String _streamType = widget.state.settings.streamType;
  late bool _notificationsEnabled = widget.state.settings.notificationsEnabled;
  late String _androidLayout = widget.state.settings.androidLayoutMode;

  // Hik-Partner Pro
  late final _hppAppKey = TextEditingController(text: widget.state.settings.hppAppKey);
  late final _hppSecretKey = TextEditingController(text: widget.state.settings.hppSecretKey);
  late final _hppSafeKey = TextEditingController(text: widget.state.settings.hppSafeKey);

  // Hik-Connect for Teams
  late String _hctRegion = _hctRegions.values.contains(widget.state.settings.hctRegionUrl)
      ? widget.state.settings.hctRegionUrl
      : _hctRegions.values.first;
  late final _hctAppKey = TextEditingController(text: widget.state.settings.hctAppKey);
  late final _hctSecretKey = TextEditingController(text: widget.state.settings.hctSecretKey);
  late final _hctStreamCode = TextEditingController(text: widget.state.settings.hctStreamCode);

  // Hik DeviceGateway
  late final _url = TextEditingController(text: widget.state.settings.gatewayUrl);
  late final _wsUrl = TextEditingController(text: widget.state.settings.wsUrl);
  late final _user = TextEditingController(text: widget.state.settings.username);
  late final _pass = TextEditingController(text: widget.state.settings.password);

  // In-App Auto Update
  late final _updateUrl = TextEditingController(text: widget.state.settings.updateManifestUrl);
  late bool _autoUpdate = widget.state.settings.autoCheckUpdates;
  bool _checkingUpdate = false;

  Future<void> _checkUpdateNow() async {
    widget.state.settings.updateManifestUrl = _updateUrl.text.trim();
    widget.state.settings.autoCheckUpdates = _autoUpdate;
    await widget.state.settings.save();
    if (_updateUrl.text.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter the DigitalOcean latest.json URL first')),
        );
      }
      return;
    }
    setState(() => _checkingUpdate = true);
    try {
      final info = await widget.state.updater.checkForUpdate();
      if (!mounted) return;
      if (info != null && info.hasUpdate) {
        await widget.state.hpNetSdk.hideAllSlots();
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (_) => UpdateDialog(service: widget.state.updater, info: info),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'You are on the latest version '
              '(v${UpdateService.currentVersion}+${UpdateService.currentBuildNumber})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Update check failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Widget _f(String label, TextEditingController c, {bool obscure = false, String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          obscureText: obscure,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.state.settings;
    final user = widget.state.auth.currentUser;
    final isAdmin = widget.state.auth.isAdmin;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (user != null) ...[
          Card(
            margin: const EdgeInsets.only(bottom: 16),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFFD32F2F),
                child: Text(
                  user.username.isNotEmpty ? user.username[0].toUpperCase() : 'U',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ),
              title: Text('${user.username}${user.fullName.isEmpty ? '' : ' (${user.fullName})'}'),
              subtitle: Text('Role: ${user.role.toUpperCase()} · MS Dashboard Session'),
              trailing: FilledButton.tonalIcon(
                icon: const Icon(Icons.logout, size: 18),
                label: const Text('Logout'),
                onPressed: () async {
                  await widget.state.hpNetSdk.hideAllSlots();
                  await widget.state.hpNetSdk.stopAll();
                  await widget.state.auth.logout();
                },
              ),
            ),
          ),
        ],
        if (isAdmin) ...[
          const Text('Connection Settings',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
        SegmentedButton<ConnectionMode>(
          segments: const [
            ButtonSegment(
              value: ConnectionMode.hikPartnerPro,
              icon: Icon(Icons.business_outlined),
              label: Text('Hik-Partner Pro'),
            ),
            ButtonSegment(
              value: ConnectionMode.hikConnectTeams,
              icon: Icon(Icons.cloud_outlined),
              label: Text('Hik-Connect Teams'),
            ),
            ButtonSegment(
              value: ConnectionMode.deviceGateway,
              icon: Icon(Icons.dns_outlined),
              label: Text('DeviceGateway'),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (v) => setState(() => _mode = v.first),
        ),
        const SizedBox(height: 12),
        if (_mode == ConnectionMode.hikPartnerPro) ...[
          _f('Hik-Partner Pro Account (API Key)', _hppAppKey,
              hint: 'From hik-partner.com → My Service → API Integration'),
          _f('Password (API Secret)', _hppSecretKey, obscure: true),
          _f('Stream Encryption / Verification Code (optional)', _hppSafeKey,
              obscure: true, hint: 'Required for HPNetSDK Live/Playback if video encryption is enabled'),
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'Hik-Partner Pro Live View & Playback uses native HPNetSDK on Windows & Android. '
              'On macOS, Device Add/List & Cloud Alerts work via OpenAPI (use Hik-Connect for Teams or DeviceGateway for video on macOS).',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ),
        ] else if (_mode == ConnectionMode.hikConnectTeams) ...[
          DropdownButtonFormField<String>(
            initialValue: _hctRegion,
            decoration: const InputDecoration(
              labelText: 'Hik-Connect for Teams Region',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final e in _hctRegions.entries)
                DropdownMenuItem(value: e.value, child: Text('${e.key} (${e.value})')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _hctRegion = v);
            },
          ),
          const SizedBox(height: 10),
          _f('AppKey (AK)', _hctAppKey, hint: 'Issued by Hikvision Technical Support'),
          _f('SecretKey (SK)', _hctSecretKey, obscure: true),
          _f('Default Stream Encryption / Verification Code (optional)', _hctStreamCode,
              obscure: true),
        ] else ...[
          _f('DeviceGateway HTTP/HTTPS URL', _url, hint: 'http://192.168.1.100:80'),
          _f('WebSocket Access URL (JS Decoder)', _wsUrl,
              hint: 'ws://192.168.1.100:7681 or wss://192.168.1.100:443'),
          _f('Username (HTTP Digest)', _user, hint: 'admin'),
          _f('Password', _pass, obscure: true),
        ],
        Row(
          children: [
            const Text('Default stream quality:  '),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'sub', label: Text('Sub-stream / Fluent')),
                ButtonSegment(value: 'main', label: Text('Main stream / HD')),
              ],
              selected: {_streamType},
              onSelectionChanged: (v) => setState(() => _streamType = v.first),
            ),
          ],
        ),
        ],
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable Alert Notifications'),
          subtitle: const Text('Disabled by default — turn on to subscribe to real-time alerts & popups'),
          value: _notificationsEnabled,
          onChanged: (v) async {
            setState(() => _notificationsEnabled = v);
            s.notificationsEnabled = v;
            await s.save();
            if (v) {
              widget.state.alerts.start();
            } else {
              widget.state.alerts.stop();
            }
          },
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Display Mode (Android / Layout):'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'auto', label: Text('Auto')),
                ButtonSegment(value: 'mobile', icon: Icon(Icons.smartphone, size: 16), label: Text('Mobile Mode')),
                ButtonSegment(value: 'tablet', icon: Icon(Icons.tablet_mac, size: 16), label: Text('Tablet Mode')),
              ],
              selected: {_androidLayout},
              onSelectionChanged: (v) async {
                setState(() => _androidLayout = v.first);
                s.androidLayoutMode = v.first;
                await s.save();
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Divider(),
        const SizedBox(height: 8),
        const Text(
          'In-App Auto Update (v${UpdateService.currentVersion}+${UpdateService.currentBuildNumber})',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        _f('DigitalOcean / Release Manifest URL (latest.json)', _updateUrl,
            hint: 'https://<bucket>.<region>.digitaloceanspaces.com/hik-tpp-monitor/latest.json'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Automatically check for updates on startup'),
          value: _autoUpdate,
          onChanged: (v) => setState(() => _autoUpdate = v),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.save),
              label: const Text('Save & Reconnect'),
              onPressed: () async {
                s.mode = _mode;
                s.hppAppKey = _hppAppKey.text.trim();
                s.hppSecretKey = _hppSecretKey.text.trim();
                s.hppSafeKey = _hppSafeKey.text.trim();
                s.hctRegionUrl = _hctRegion;
                s.hctAppKey = _hctAppKey.text.trim();
                s.hctSecretKey = _hctSecretKey.text.trim();
                s.hctStreamCode = _hctStreamCode.text.trim();
                s.gatewayUrl = _url.text.trim();
                s.wsUrl = _wsUrl.text.trim();
                s.username = _user.text.trim();
                s.password = _pass.text;
                s.streamType = _streamType;
                s.notificationsEnabled = _notificationsEnabled;
                s.androidLayoutMode = _androidLayout;
                s.updateManifestUrl = _updateUrl.text.trim();
                s.autoCheckUpdates = _autoUpdate;
                await widget.state.applySettings();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Settings saved & reconnecting…')),
                  );
                }
              },
            ),
            OutlinedButton.icon(
              icon: _checkingUpdate
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.system_update_alt),
              label: const Text('Check for Updates'),
              onPressed: _checkingUpdate ? null : _checkUpdateNow,
            ),
          ],
        ),
        const SizedBox(height: 18),
        const Divider(),
        const SizedBox(height: 10),
        Card(
          color: const Color(0xFF141822),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset(
                        'assets/ccms_icon.png',
                        width: 48,
                        height: 48,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.videocam,
                          color: Color(0xFFD32F2F),
                          size: 40,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'About CCMS',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Cloud CCTV Monitoring System · MOONSUN IT Team',
                            style: TextStyle(fontSize: 12, color: Colors.white60),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 10),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Application Version', style: TextStyle(color: Colors.white70)),
                    Text(
                      'v${UpdateService.currentVersion} (Build ${UpdateService.currentBuildNumber})',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Developed By', style: TextStyle(color: Colors.white70)),
                    Text('Arkar Phyo', style: TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
                if (user != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Subscription Plan', style: TextStyle(color: Colors.white70)),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${user.subscriptionPlan.toUpperCase()} · ${user.subscriptionStatus.toUpperCase()}'
                          '${user.subscriptionExpiresAt != null ? ' (Exp: ${user.subscriptionExpiresAt!.toLocal().toString().split(' ').first})' : ' (Unlimited)'}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
