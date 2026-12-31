import 'package:flutter/material.dart';

import '../services/update_service.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.service,
    required this.info,
  });

  final UpdateService service;
  final UpdateInfo info;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _downloading = false;
  double _progress = 0;
  String _status = '';
  String? _error;

  Future<void> _startUpdate() async {
    setState(() {
      _downloading = true;
      _error = null;
      _progress = 0;
      _status = 'Starting download…';
    });
    try {
      final msg = await widget.service.downloadAndInstall(
        widget.info,
        onProgress: (p, s) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _status = s;
          });
        },
      );
      if (mounted) {
        setState(() {
          _downloading = false;
          _status = msg;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    return AlertDialog(
      title: Text('Update Available: v${info.version}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Current: v${UpdateService.currentVersion}+${UpdateService.currentBuildNumber}  →  '
              'New: v${info.version}+${info.buildNumber}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            if (info.notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(info.notes, style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
            ],
            if (_downloading || _status.isNotEmpty) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 6),
              Text(_status, style: const TextStyle(fontSize: 12)),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(fontSize: 12, color: Colors.redAccent)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _downloading ? null : () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.system_update_alt),
          label: const Text('Download & Install'),
          onPressed: _downloading ? null : _startUpdate,
        ),
      ],
    );
  }
}
