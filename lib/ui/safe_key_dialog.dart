import 'package:flutter/material.dart';

import '../services/app_state.dart';

/// Returns true if an HPNetSDK / stream error indicates a missing or wrong
/// Stream Encryption / Verification Code (`safeKey`), e.g. HPNetSDK 502012.
bool isSafeKeyError(Object error) {
  final msg = '$error'.toLowerCase();
  const codes = [
    '502011',
    '502012',
    '502013',
    '502014',
    '502015',
    '502016',
    '502017',
    '502018',
    '502019',
    '380045',
    '380046',
    '380047',
    '380048',
    '400035',
    '400036',
    'encrypt',
    'safekey',
    'safe_key',
    'verify',
    'verification',
    'decryp',
    'secret key',
    'stream password',
    'stream key',
  ];
  return codes.any(msg.contains);
}

/// Prompts the user for a device's Stream Encryption / Verification Code,
/// saves it per-device (`settings.deviceSafeKeys[deviceSerial]`), and returns
/// the entered code (or null if cancelled).
Future<String?> showDeviceSafeKeyDialog({
  required BuildContext context,
  required AppState state,
  required String deviceSerial,
  required String deviceName,
  String? errorDetail,
}) async {
  final serial = deviceSerial.trim();
  if (serial.isEmpty) return null;

  await state.hpNetSdk.hideAllSlots();
  if (!context.mounted) return null;

  final existing = state.settings.safeKeyForDevice(serial);
  final ctrl = TextEditingController(text: existing);
  var obscure = false;

  final result = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.vpn_key_outlined, color: Color(0xFFE53935)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Stream Verification Code',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Device: $deviceName ($serial)',
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
              const SizedBox(height: 6),
              const Text(
                'Stream Encryption / Verification Code မှားနေပါသည် သို့မဟုတ် မဖြည့်ရသေးပါ။ '
                'NVR/DVR ၏ 6-character Verification Code ကို ဖြည့်သွင်းပေးပါ (ဤ Device အတွက် အလိုအလျောက် မှတ်ထားပေးပါမည်)။',
                style: TextStyle(fontSize: 12.5, color: Colors.white70),
              ),
              if (errorDetail != null && errorDetail.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  errorDetail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.orangeAccent),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: ctrl,
                autofocus: true,
                obscureText: obscure,
                decoration: InputDecoration(
                  labelText: 'Stream Key / Verification Code',
                  hintText: 'e.g. ABCDEF',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    icon: Icon(obscure ? Icons.visibility : Icons.visibility_off),
                    onPressed: () => setS(() => obscure = !obscure),
                  ),
                ),
                onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.save),
            label: const Text('Save & Retry'),
            onPressed: () {
              final val = ctrl.text.trim();
              if (val.isEmpty) return;
              Navigator.pop(ctx, val);
            },
          ),
        ],
      ),
    ),
  );

  if (result != null && result.isNotEmpty) {
    await state.settings.setDeviceSafeKey(serial, result);
    return result;
  }
  return null;
}
