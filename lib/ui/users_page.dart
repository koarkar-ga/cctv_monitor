import 'package:flutter/material.dart';

import '../services/app_state.dart';
import '../services/ms_auth_service.dart';

class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.state});
  final AppState state;

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  List<CctvUser> _users = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.state.auth.listUsers();
      if (mounted) setState(() => _users = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openEditor([CctvUser? existing]) async {
    final userCtrl = TextEditingController(text: existing?.username ?? '');
    final passCtrl = TextEditingController();
    final nameCtrl = TextEditingController(text: existing?.fullName ?? '');
    String role = existing?.role ?? 'viewer';
    bool canPlayback = existing?.canPlayback ?? true;
    bool isActive = existing?.isActive ?? true;
    final selectedDevices = <String>{...(existing?.allowedDevices ?? const [])};
    final allDevices = widget.state.allDevices;

    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Create CCTV User Account' : 'Edit User: ${existing.username}'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: userCtrl,
                    enabled: existing == null,
                    decoration: const InputDecoration(
                      labelText: 'Username *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: existing == null ? 'Password *' : 'New Password (leave blank to keep)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Full Name / Station Label',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: const InputDecoration(
                      labelText: 'Role',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'viewer', child: Text('Viewer (Live / Playback / Alerts)')),
                      DropdownMenuItem(value: 'admin', child: Text('Admin (Full Access + User Management)')),
                    ],
                    onChanged: (v) => setDlg(() => role = v ?? 'viewer'),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Allow Playback'),
                    value: canPlayback,
                    onChanged: (v) => setDlg(() => canPlayback = v),
                  ),
                  if (existing != null)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Account Active'),
                      value: isActive,
                      onChanged: (v) => setDlg(() => isActive = v),
                    ),
                  if (role == 'viewer') ...[
                    const Divider(),
                    const Text(
                      'Allowed Devices (leave unchecked for ALL devices):',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    if (allDevices.isEmpty)
                      const Text('No devices loaded yet', style: TextStyle(fontSize: 12, color: Colors.white54))
                    else
                      for (final d in allDevices)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(d.name, style: const TextStyle(fontSize: 13)),
                          subtitle: Text(d.serialNo, style: const TextStyle(fontSize: 11)),
                          value: selectedDevices.contains(d.serialNo),
                          onChanged: (checked) => setDlg(() {
                            if (checked == true) {
                              selectedDevices.add(d.serialNo);
                            } else {
                              selectedDevices.remove(d.serialNo);
                            }
                          }),
                        ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(existing == null ? 'Create User' : 'Save Changes'),
            ),
          ],
        ),
      ),
    );

    if (saved != true) return;
    try {
      if (existing == null) {
        if (userCtrl.text.trim().isEmpty || passCtrl.text.trim().isEmpty) return;
        await widget.state.auth.createUser(
          username: userCtrl.text,
          password: passCtrl.text,
          fullName: nameCtrl.text,
          role: role,
          allowedDevices: role == 'admin' ? const [] : selectedDevices.toList(),
          canPlayback: canPlayback,
        );
      } else {
        await widget.state.auth.updateUser(
          id: existing.id,
          password: passCtrl.text,
          fullName: nameCtrl.text,
          role: role,
          allowedDevices: role == 'admin' ? const [] : selectedDevices.toList(),
          canPlayback: canPlayback,
          isActive: isActive,
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(existing == null ? 'CCTV user created' : 'CCTV user updated')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red.shade800),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              const Text('CCTV User Accounts (MS Dashboard)',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Create User'),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (_error != null)
          Container(
            width: double.infinity,
            color: Colors.red.shade900.withValues(alpha: 0.8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(_error!, style: const TextStyle(fontSize: 12)),
          ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _users.isEmpty
                  ? const Center(
                      child: Text(
                        'No CCTV user accounts yet.\nClick "Create User" to add accounts for CCTV viewing.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      itemCount: _users.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final u = _users[i];
                        final devScope = u.isAdmin || u.allowedDevices.isEmpty
                            ? 'All Devices'
                            : '${u.allowedDevices.length} device(s)';
                        return ListTile(
                          leading: Icon(
                            u.isAdmin ? Icons.admin_panel_settings : Icons.person,
                            color: u.isActive ? Colors.greenAccent : Colors.grey,
                          ),
                          title: Text('${u.username}${u.fullName.isEmpty ? '' : '  (${u.fullName})'}'),
                          subtitle: Text(
                            'Role: ${u.role.toUpperCase()}  ·  Access: $devScope  ·  '
                            'Playback: ${u.canPlayback ? 'Yes' : 'No'}  ·  '
                            '${u.isActive ? 'Active' : 'Disabled'}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Edit user',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _openEditor(u),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}
