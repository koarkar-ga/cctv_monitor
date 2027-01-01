import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';

class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.state});
  final AppState state;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  bool _busy = false;

  Future<void> _showAddDialog() async {
    final name = TextEditingController();
    final serial = TextEditingController();
    final verifyCode = TextEditingController();
    String selectedAreaId = widget.state.areas.isNotEmpty ? widget.state.areas.first.id : '';

    final isHpp = widget.state.settings.mode == ConnectionMode.hikPartnerPro;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(isHpp ? 'Add Device to Site (Hik-Partner Pro)' : 'Add Device by Serial No.'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: serial,
                  decoration: const InputDecoration(
                    labelText: 'Device Serial No. *',
                    hintText: 'e.g. G81652987 (9 characters)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: verifyCode,
                  decoration: const InputDecoration(
                    labelText: 'Verification Code *',
                    hintText: '6-digit code on device label',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (!isHpp) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: name,
                    decoration: const InputDecoration(
                      labelText: 'Device Name (optional)',
                      hintText: 'e.g. Main Office NVR',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                if (widget.state.areas.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: selectedAreaId,
                    decoration: InputDecoration(
                      labelText: isHpp ? 'Site *' : 'Import to Area',
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      if (!isHpp) const DropdownMenuItem(value: '', child: Text('None')),
                      for (final a in widget.state.areas)
                        DropdownMenuItem(value: a.id, child: Text(a.name)),
                    ],
                    onChanged: (v) => setDlgState(() => selectedAreaId = v ?? ''),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add Device'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );

    if (ok != true || serial.text.trim().isEmpty || verifyCode.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final ({bool ok, String message}) res;
      if (isHpp) {
        res = await widget.state.hpp.addDevice(
          serialNo: serial.text.trim(),
          verifyCode: verifyCode.text.trim(),
          siteId: selectedAreaId,
        );
      } else {
        final r = await widget.state.hct.addDevice(
          name: name.text.trim(),
          serialNo: serial.text.trim(),
          verifyCode: verifyCode.text.trim(),
          areaId: selectedAreaId,
        );
        res = (ok: r.ok, message: r.message);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.message),
            backgroundColor: res.ok ? Colors.green.shade800 : Colors.red.shade800,
          ),
        );
      }
      if (res.ok) {
        await widget.state.settings.setDeviceSafeKey(
          serial.text.trim(),
          verifyCode.text.trim(),
        );
        await widget.state.refreshAll();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red.shade800),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editDevice(HikDevice d) async {
    final nameCtrl = TextEditingController(text: d.name);
    final safeKeyCtrl = TextEditingController(
      text: widget.state.settings.deviceSafeKeys[d.serialNo] ?? '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Device'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Serial No: ${d.serialNo}',
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Device Name *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: safeKeyCtrl,
                decoration: const InputDecoration(
                  labelText: 'Stream Key / Verification Code (per-device)',
                  hintText: '6-char verification code (optional)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.vpn_key_outlined, size: 18),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || nameCtrl.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.state.settings.setDeviceSafeKey(d.serialNo, safeKeyCtrl.text.trim());
      if (widget.state.settings.mode == ConnectionMode.hikPartnerPro) {
        await widget.state.hpp.editDevice(
          deviceId: d.id,
          serialNo: d.serialNo,
          newName: nameCtrl.text.trim(),
        );
      } else {
        await widget.state.hct.editDevice(
          deviceId: d.id,
          serialNo: d.serialNo,
          newName: nameCtrl.text.trim(),
        );
      }
      await widget.state.refreshAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Device updated')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Edit error: $e'), backgroundColor: Colors.red.shade800),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final isCloud = s.settings.mode != ConnectionMode.deviceGateway;
    final modeLabel = switch (s.settings.mode) {
      ConnectionMode.hikPartnerPro => 'Hik-Partner Pro',
      ConnectionMode.hikConnectTeams => 'Hik-Connect for Teams',
      ConnectionMode.deviceGateway => 'Hik DeviceGateway',
    };

    return ListenableBuilder(
      listenable: s,
      builder: (_, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Text('Devices', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                const SizedBox(width: 12),
                Chip(label: Text(modeLabel)),
                const Spacer(),
                if (isCloud)
                  FilledButton.icon(
                    onPressed: _busy ? null : _showAddDialog,
                    icon: const Icon(Icons.add),
                    label: const Text('Add by Serial No.'),
                  ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: _busy ? null : s.refreshAll,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          if (s.cameraError != null)
            Container(
              width: double.infinity,
              color: Colors.red.shade900.withValues(alpha: 0.8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(s.cameraError!, style: const TextStyle(fontSize: 12)),
            ),
          const Divider(height: 1),
          Expanded(
            child: !isCloud
                ? const Center(
                    child: Text(
                      'Switch to "Hik-Partner Pro" or "Hik-Connect for Teams" in Settings to add/manage devices by Serial No.',
                    ),
                  )
                : s.devices.isEmpty
                    ? const Center(child: Text('No devices found. Click "Add by Serial No." to register a device.'))
                    : ListView.separated(
                        itemCount: s.devices.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final d = s.devices[i];
                          return ListTile(
                            leading: Icon(
                              Icons.router,
                              color: d.online ? Colors.greenAccent : Colors.grey,
                            ),
                            title: Text(d.name),
                            subtitle: Text(
                              'Serial: ${d.serialNo}'
                              '${d.model.isEmpty ? '' : '  ·  ${d.model}'}'
                              '  ·  ${d.online ? 'Online' : 'Offline'}',
                            ),
                            trailing: IconButton(
                              tooltip: 'Edit device',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: _busy ? null : () => _editDevice(d),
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
