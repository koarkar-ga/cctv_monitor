import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/ms_auth_service.dart';

class _ReportRow {
  const _ReportRow(this.cells);
  final List<String> cells;
}

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key, required this.state});
  final AppState state;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  String _reportType = 'summary'; // summary | online | offline | hdd_error | channel_error
  bool _loading = false;
  String? _statusMsg;

  int _totalDevices = 0;
  int _onlineDevices = 0;
  int _offlineDevices = 0;
  int _totalChannels = 0;
  int _errorChannels = 0;
  int _hddErrors = 0;

  List<String> _columns = const [];
  List<_ReportRow> _rows = const [];

  @override
  void initState() {
    super.initState();
    _generate();
  }

  String get _reportTitle => switch (_reportType) {
        'online' => 'Device Online Report',
        'offline' => 'Device Offline Report',
        'hdd_error' => 'HDD Error Report',
        'channel_error' => 'Camera Channel Error Report',
        _ => 'CCTV Overall Report',
      };

  Future<void> _generate() async {
    setState(() {
      _loading = true;
      _statusMsg = 'Refreshing live devices & camera status…';
    });
    try {
      await widget.state.refreshAll();
    } catch (_) {}

    // Fetch last offline / channel error timestamps from M2S Dashboard
    final healthMap = <String, String>{};
    try {
      final hRes = await http
          .get(Uri.parse('${MsAuthService.m2sApiBase}/ccms/health-timestamps'))
          .timeout(const Duration(seconds: 6));
      if (hRes.statusCode == 200) {
        final body = jsonDecode(utf8.decode(hRes.bodyBytes)) as Map<String, dynamic>;
        if (body['health'] is Map) {
          (body['health'] as Map).forEach((k, v) {
            if (v is Map && v['lastOfflineAt'] != null) {
              final dt = DateTime.tryParse('${v['lastOfflineAt']}')?.toLocal();
              if (dt != null) {
                healthMap['$k'] = DateFormat('yyyy-MM-dd HH:mm:ss').format(dt);
              }
            }
          });
        }
      }
    } catch (_) {}
    final nowFmt = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());

    final devs = widget.state.devices;
    final cams = widget.state.cameras;
    final alerts = widget.state.alerts.events;

    final camsBySerial = <String, List<Camera>>{};
    for (final c in cams) {
      final k = c.deviceSerial.isNotEmpty ? c.deviceSerial : c.devIndex;
      camsBySerial.putIfAbsent(k, () => []).add(c);
    }

    // Detect HDD-related alerts per device serial
    final hddAlertsBySerial = <String, List<AlarmEvent>>{};
    for (final a in alerts) {
      final t = '${a.type} ${a.description}'.toLowerCase();
      if (t.contains('disk') || t.contains('hdd') || t.contains('storage')) {
        hddAlertsBySerial.putIfAbsent(a.deviceSerial, () => []).add(a);
      }
    }

    var totalCh = 0;
    var errCh = 0;
    var hddErrCount = 0;
    for (final d in devs) {
      final list = camsBySerial[d.serialNo] ?? const [];
      totalCh += list.length;
      errCh += list.where((c) => !c.online).length;
      if ((hddAlertsBySerial[d.serialNo] ?? const []).isNotEmpty) hddErrCount++;
    }

    List<String> cols;
    final out = <_ReportRow>[];

    if (_reportType == 'online') {
      cols = ['Device Name', 'Serial No', 'Model', 'Channels (OK/Total)', 'Status'];
      for (final d in devs.where((x) => x.online)) {
        final list = camsBySerial[d.serialNo] ?? const [];
        final okCh = list.where((c) => c.online).length;
        out.add(_ReportRow([d.name, d.serialNo, d.model.isEmpty ? '-' : d.model, '$okCh / ${list.length}', 'ONLINE']));
      }
    } else if (_reportType == 'offline') {
      cols = ['Device Name', 'Serial No', 'Model', 'Channels', 'Last Offline Date & Time', 'Status'];
      for (final d in devs.where((x) => !x.online)) {
        final list = camsBySerial[d.serialNo] ?? const [];
        final lastOff = healthMap['dev:${d.serialNo}'] ?? nowFmt;
        out.add(_ReportRow([
          d.name,
          d.serialNo,
          d.model.isEmpty ? '-' : d.model,
          '${list.length}',
          lastOff,
          'OFFLINE',
        ]));
      }
    } else if (_reportType == 'hdd_error') {
      cols = ['Device Name', 'Serial No', 'Model', 'HDD Event', 'Time', 'Status'];
      for (final d in devs) {
        final list = hddAlertsBySerial[d.serialNo] ?? const [];
        for (final ev in list) {
          out.add(_ReportRow([
            d.name,
            d.serialNo,
            d.model.isEmpty ? '-' : d.model,
            ev.friendlyType,
            DateFormat('yyyy-MM-dd HH:mm:ss').format(ev.time),
            'HDD ERROR',
          ]));
        }
      }
    } else if (_reportType == 'channel_error') {
      cols = ['Device Name', 'Serial No', 'Channel', 'Camera Name', 'Last Error Date & Time', 'Status'];
      for (final d in devs) {
        final list = (camsBySerial[d.serialNo] ?? const []).where((c) => !c.online);
        for (final c in list) {
          final lastErr = healthMap['ch:${d.serialNo}:${c.channel}'] ?? nowFmt;
          out.add(_ReportRow([
            d.name,
            d.serialNo,
            'Ch ${c.channel}',
            c.name,
            lastErr,
            'OFFLINE / ERROR',
          ]));
        }
      }
    } else {
      cols = ['Device Name', 'Serial No', 'Model', 'Device Status', 'Channels (OK/Total)', 'Channel Errors', 'HDD Status'];
      for (final d in devs) {
        final list = camsBySerial[d.serialNo] ?? const [];
        final okCh = list.where((c) => c.online).length;
        final badCh = list.length - okCh;
        final hddBad = (hddAlertsBySerial[d.serialNo] ?? const []).length;
        out.add(_ReportRow([
          d.name,
          d.serialNo,
          d.model.isEmpty ? '-' : d.model,
          d.online ? 'ONLINE' : 'OFFLINE',
          '$okCh / ${list.length}',
          '$badCh',
          !d.online ? 'Device Offline' : (hddBad > 0 ? '$hddBad Error(s)' : 'OK'),
        ]));
      }
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _totalDevices = devs.length;
      _onlineDevices = devs.where((d) => d.online).length;
      _offlineDevices = devs.where((d) => !d.online).length;
      _totalChannels = totalCh;
      _errorChannels = errCh;
      _hddErrors = hddErrCount;
      _columns = cols;
      _rows = out;
      _statusMsg = 'Generated ${out.length} row(s) · ${DateFormat('HH:mm:ss').format(DateTime.now())}';
    });
  }

  String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  Future<void> _exportFile({required bool asPrintablePdf}) async {
    if (kIsWeb) return;
    final dirPath = Platform.isWindows
        ? '${Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path}\\Downloads'
        : Directory.systemTemp.path;
    final dir = Directory(dirPath);
    if (!await dir.exists()) await dir.create(recursive: true);

    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final ext = asPrintablePdf ? 'html' : 'xls';
    final filePath = '$dirPath${Platform.pathSeparator}ccms_${_reportType}_$stamp.$ext';

    final headRow = _columns.map((c) => '<th>${_esc(c)}</th>').join();
    final bodyRows = _rows
        .map((r) => '<tr>${r.cells.map((c) => '<td>${_esc(c)}</td>').join()}</tr>')
        .join('\n');

    final content = asPrintablePdf
        ? '''<!doctype html>
<html><head><meta charset="utf-8"><title>CCMS - ${_esc(_reportTitle)}</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;padding:24px;color:#0f172a}
h2{margin:0 0 4px;color:#b71c1c}
p{margin:0 0 14px;color:#475569;font-size:13px}
table{width:100%;border-collapse:collapse;font-size:12.5px}
th{background:#1e293b;color:#fff;padding:8px;text-align:left}
td{border:1px solid #cbd5e1;padding:7px 8px}
tr:nth-child(even) td{background:#f8fafc}
</style>
<script>window.onload=function(){window.print();};</script>
</head><body>
<h2>CCMS — ${_esc(_reportTitle)}</h2>
<p>Cloud CCTV Monitoring System · MOONSUN IT Team · Generated: ${DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now())}</p>
<table><thead><tr>$headRow</tr></thead><tbody>$bodyRows</tbody></table>
</body></html>'''
        : '\uFEFF<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel"><head><meta charset="utf-8"></head><body><h3>CCMS — ${_esc(_reportTitle)}</h3><table border="1"><thead><tr>$headRow</tr></thead><tbody>$bodyRows</tbody></table></body></html>';

    await File(filePath).writeAsString(content);
    if (Platform.isWindows) {
      try {
        await Process.start('cmd.exe', ['/c', 'start', '""', filePath],
            mode: ProcessStartMode.detached);
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            asPrintablePdf
                ? 'Printable PDF report opened: $filePath'
                : 'Excel report saved: $filePath',
          ),
        ),
      );
    }
  }

  Widget _kpiCard(String label, int value, Color accent) {
    return Container(
      width: 145,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF131823),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.white60)),
          const SizedBox(height: 4),
          Text(
            '$value',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: accent),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: const Color(0xFF121620),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.assessment_outlined, color: Color(0xFFE53935), size: 22),
                  SizedBox(width: 8),
                  Text('CCMS Reports', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                ],
              ),
              DropdownButton<String>(
                value: _reportType,
                items: const [
                  DropdownMenuItem(value: 'summary', child: Text('CCTV Overall Report')),
                  DropdownMenuItem(value: 'online', child: Text('Device Online Report')),
                  DropdownMenuItem(value: 'offline', child: Text('Device Offline Report')),
                  DropdownMenuItem(value: 'hdd_error', child: Text('HDD Error Report')),
                  DropdownMenuItem(value: 'channel_error', child: Text('Camera Channel Error Report')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _reportType = v);
                  _generate();
                },
              ),
              FilledButton.icon(
                icon: _loading
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 16),
                label: const Text('Generate'),
                onPressed: _loading ? null : _generate,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.table_chart_outlined, size: 16),
                label: const Text('Export Excel'),
                onPressed: _rows.isEmpty ? null : () => _exportFile(asPrintablePdf: false),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                label: const Text('Export PDF'),
                onPressed: _rows.isEmpty ? null : () => _exportFile(asPrintablePdf: true),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _kpiCard('Total Devices', _totalDevices, Colors.white),
                  _kpiCard('Online Devices', _onlineDevices, const Color(0xFF22C55E)),
                  _kpiCard('Offline Devices', _offlineDevices, const Color(0xFFEF4444)),
                  _kpiCard('Total Channels', _totalChannels, const Color(0xFF38BDF8)),
                  _kpiCard('Channel Errors', _errorChannels, const Color(0xFFFB7185)),
                  _kpiCard('HDD Errors', _hddErrors, const Color(0xFFF59E0B)),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF131823),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: _rows.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            _loading
                                ? 'Loading report data…'
                                : 'No records or errors found for $_reportTitle.',
                            style: const TextStyle(color: Colors.white60),
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          headingRowColor: WidgetStateProperty.all(const Color(0xFF1A2233)),
                          columns: [
                            for (final c in _columns)
                              DataColumn(
                                label: Text(
                                  c,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                          rows: [
                            for (final r in _rows)
                              DataRow(
                                cells: [
                                  for (final cell in r.cells)
                                    DataCell(_buildCell(cell)),
                                ],
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
        if (_statusMsg != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: const Color(0xFF121620),
            child: Text(_statusMsg!, style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ),
      ],
    );
  }

  Widget _buildCell(String cell) {
    final up = cell.toUpperCase();
    if (up == 'ONLINE' || up == 'OK') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF22C55E).withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(cell,
            style: const TextStyle(
                color: Color(0xFF4ADE80), fontWeight: FontWeight.w600, fontSize: 12)),
      );
    }
    if (up.contains('OFFLINE') || up.contains('ERROR')) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFFEF4444).withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(cell,
            style: const TextStyle(
                color: Color(0xFFF87171), fontWeight: FontWeight.w600, fontSize: 12)),
      );
    }
    return Text(cell, style: const TextStyle(fontSize: 12.5));
  }
}
