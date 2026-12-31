import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/hp_netsdk_service.dart';
import 'hp_native_player.dart';
import 'js_decoder_player.dart';

class _DeviceNode {
  _DeviceNode({
    required this.key,
    required this.name,
    required this.subtitle,
    required this.online,
    required this.cameras,
  });

  final String key;
  final String name;
  final String subtitle;
  final bool online;
  final List<Camera> cameras;
}

class LivePage extends StatefulWidget {
  const LivePage({super.key, required this.state});
  final AppState state;

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage> {
  final _player = JsDecoderController();
  final _searchCtrl = TextEditingController();
  final Map<int, String> _slotLabels = {};
  StreamSubscription<Map<String, dynamic>>? _hpEventSub;
  String _query = '';
  int _split = 2; // 1 => 1x1, 2 => 2x2, 3 => 3x3
  int _selectedWnd = 0;
  bool _audioOn = false;
  String _status = 'Select a camera from the device tree to start live view';
  bool _isError = false;

  bool get _useHpNative =>
      widget.state.settings.mode == ConnectionMode.hikPartnerPro &&
      HpNetSdkService.isSupported;

  @override
  void initState() {
    super.initState();
    _hpEventSub = widget.state.hpNetSdk.events.listen((ev) {
      if (!mounted || ev['mode'] != 'live') return;
      if (ev['type'] == 'error') {
        setState(() {
          _status = 'HPNetSDK error [${ev['code']}]: ${ev['message']}';
          _isError = true;
        });
      }
    });
  }

  @override
  void dispose() {
    _hpEventSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  List<_DeviceNode> _buildTree(AppState state) {
    final map = <String, _DeviceNode>{};

    // 1. Seed with known devices (so devices with 0 channels still appear)
    for (final d in state.devices) {
      final k = d.serialNo.isNotEmpty ? d.serialNo : d.id;
      map[k] = _DeviceNode(
        key: k,
        name: d.name.isEmpty ? k : d.name,
        subtitle: [
          if (d.serialNo.isNotEmpty) d.serialNo,
          if (d.model.isNotEmpty) d.model,
        ].join(' · '),
        online: d.online,
        cameras: [],
      );
    }

    // 2. Attach cameras to their parent device
    for (final c in state.cameras) {
      final k = c.deviceSerial.isNotEmpty
          ? c.deviceSerial
          : (c.devIndex.isNotEmpty ? c.devIndex : c.id);
      final node = map.putIfAbsent(
        k,
        () => _DeviceNode(
          key: k,
          name: c.name.contains(' - Ch ') ? c.name.split(' - Ch ').first : c.name,
          subtitle: c.model.isNotEmpty ? c.model : k,
          online: c.online,
          cameras: [],
        ),
      );
      node.cameras.add(c);
    }

    // Sort cameras by channel number inside each device
    for (final node in map.values) {
      node.cameras.sort((a, b) => a.channel.compareTo(b.channel));
    }

    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return map.values.toList();

    final filtered = <_DeviceNode>[];
    for (final node in map.values) {
      final devMatches =
          node.name.toLowerCase().contains(q) || node.subtitle.toLowerCase().contains(q);
      final matchingCams = devMatches
          ? node.cameras
          : node.cameras
              .where((c) =>
                  c.name.toLowerCase().contains(q) ||
                  c.deviceSerial.toLowerCase().contains(q) ||
                  'ch ${c.channel}'.contains(q))
              .toList();
      if (devMatches || matchingCams.isNotEmpty) {
        filtered.add(_DeviceNode(
          key: node.key,
          name: node.name,
          subtitle: node.subtitle,
          online: node.online,
          cameras: matchingCams,
        ));
      }
    }
    return filtered;
  }

  Future<void> _playCamera(Camera cam) async {
    final s = widget.state.settings;
    if (s.demoMode) {
      setState(() {
        _status = 'Demo Mode: "${cam.name}" selected for Window #${_selectedWnd + 1}. '
            'Disable Demo Mode in Settings to stream real video.';
        _isError = false;
      });
      return;
    }

    setState(() {
      _status = 'Requesting live stream for ${cam.name}…';
      _isError = false;
    });
    try {
      if (s.mode == ConnectionMode.hikPartnerPro) {
        if (!HpNetSdkService.isSupported) {
          throw Exception(
            'Hik-Partner Pro Live View requires HPNetSDK on Windows or Android '
            '(on macOS, use Hik-Connect for Teams or Hik DeviceGateway).',
          );
        }
        await widget.state.ensureHpNetSdkInitialized();
        await widget.state.hpNetSdk.startLive(
          slotId: _selectedWnd,
          deviceSerial: cam.deviceSerial,
          channelNo: cam.channel,
          streamType: s.streamType == 'main' ? 0 : 1,
          safeKey: s.hppSafeKey,
        );
        _slotLabels[_selectedWnd] = '${cam.name} (Ch ${cam.channel})';
      } else if (s.mode == ConnectionMode.hikConnectTeams) {
        final hlsUrl = await widget.state.hct.getHlsUrl(cam, type: '1');
        _player.playHls(url: hlsUrl, label: cam.name, wndIndex: _selectedWnd);
      } else {
        final rtspUrl = await widget.state.gateway.getLiveStreamUrl(cam);
        _player.playLive(
          accessUrl: s.wsUrl,
          rtspUrl: rtspUrl,
          auth: '${s.username}:${s.password}',
          wndIndex: _selectedWnd,
        );
      }
      setState(() {
        _status = 'Window #${_selectedWnd + 1}: ${cam.name}';
        _isError = false;
      });
    } catch (e) {
      setState(() {
        _status = 'Failed to start ${cam.name}: $e';
        _isError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return ListenableBuilder(
      listenable: state,
      builder: (_, _) {
        final nodes = _buildTree(state);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Text('Live Monitoring',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  Chip(label: Text('Window #${_selectedWnd + 1}')),
                  const Spacer(),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1×1')),
                      ButtonSegment(value: 2, label: Text('2×2')),
                      ButtonSegment(value: 3, label: Text('3×3')),
                    ],
                    selected: {_split},
                    onSelectionChanged: (v) {
                      setState(() => _split = v.first);
                      if (!_useHpNative) _player.arrange(_split);
                    },
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _audioOn ? 'Mute' : 'Enable audio',
                    icon: Icon(_audioOn ? Icons.volume_up : Icons.volume_off),
                    onPressed: () {
                      setState(() => _audioOn = !_audioOn);
                      if (_useHpNative) {
                        if (_audioOn) {
                          widget.state.hpNetSdk.openSound(_selectedWnd);
                        } else {
                          widget.state.hpNetSdk.closeSound(_selectedWnd);
                        }
                      } else {
                        if (_audioOn) {
                          _player.openSound(_selectedWnd);
                        } else {
                          _player.closeSound();
                        }
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Snapshot',
                    icon: const Icon(Icons.camera_alt_outlined),
                    onPressed: () async {
                      if (_useHpNative) {
                        final path = await widget.state.hpNetSdk.capture(_selectedWnd);
                        if (mounted) {
                          setState(() {
                            _status = path != null
                                ? 'Snapshot saved: $path'
                                : 'Snapshot failed on Window #${_selectedWnd + 1}';
                            _isError = path == null;
                          });
                        }
                      } else {
                        _player.capture(_selectedWnd);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Stop selected window',
                    icon: const Icon(Icons.stop_circle_outlined),
                    onPressed: () {
                      if (_useHpNative) {
                        widget.state.hpNetSdk.stopLive(_selectedWnd);
                        setState(() => _slotLabels.remove(_selectedWnd));
                      } else {
                        _player.stop(_selectedWnd);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Stop all windows',
                    icon: const Icon(Icons.cancel_presentation_outlined),
                    onPressed: () {
                      if (_useHpNative) {
                        widget.state.hpNetSdk.stopAll();
                        setState(() => _slotLabels.clear());
                      } else {
                        _player.stopAll();
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Reload devices & cameras',
                    icon: const Icon(Icons.refresh),
                    onPressed: state.refreshAll,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  SizedBox(
                    width: 270,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (v) => setState(() => _query = v),
                            decoration: InputDecoration(
                              hintText: 'Search device or camera…',
                              prefixIcon: const Icon(Icons.search, size: 18),
                              suffixIcon: _query.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 16),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() => _query = '');
                                      },
                                    )
                                  : null,
                              isDense: true,
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        if (state.cameraError != null)
                          Container(
                            color: Colors.red.shade900.withValues(alpha: 0.7),
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              state.cameraError!,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        Expanded(
                          child: nodes.isEmpty
                              ? const Center(child: Text('No devices or cameras found'))
                              : ListView.builder(
                                  itemCount: nodes.length,
                                  itemBuilder: (_, i) {
                                    final dev = nodes[i];
                                    return ExpansionTile(
                                      key: PageStorageKey('dev-${dev.key}'),
                                      initiallyExpanded: true,
                                      tilePadding: const EdgeInsets.symmetric(horizontal: 10),
                                      childrenPadding: const EdgeInsets.only(left: 16),
                                      leading: Icon(
                                        Icons.router_outlined,
                                        size: 18,
                                        color: dev.online ? Colors.greenAccent : Colors.grey,
                                      ),
                                      title: Text(
                                        dev.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${dev.subtitle}${dev.subtitle.isEmpty ? '' : ' · '}${dev.cameras.length} ch',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      children: dev.cameras.isEmpty
                                          ? const [
                                              Padding(
                                                padding: EdgeInsets.symmetric(
                                                    horizontal: 12, vertical: 8),
                                                child: Align(
                                                  alignment: Alignment.centerLeft,
                                                  child: Text(
                                                    'No channels',
                                                    style: TextStyle(
                                                        fontSize: 12, color: Colors.white54),
                                                  ),
                                                ),
                                              ),
                                            ]
                                          : [
                                              for (final c in dev.cameras)
                                                ListTile(
                                                  dense: true,
                                                  visualDensity: VisualDensity.compact,
                                                  leading: Icon(
                                                    Icons.videocam,
                                                    size: 16,
                                                    color: c.online
                                                        ? Colors.lightGreenAccent
                                                        : Colors.grey,
                                                  ),
                                                  title: Text(
                                                    c.name,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 12.5),
                                                  ),
                                                  subtitle: Text(
                                                    'Ch ${c.channel}',
                                                    style: const TextStyle(fontSize: 11),
                                                  ),
                                                  onTap: () => _playCamera(c),
                                                ),
                                            ],
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: _useHpNative
                        ? HpNativeVideoGrid(
                            sdk: state.hpNetSdk,
                            split: _split,
                            selectedSlot: _selectedWnd,
                            slotLabels: _slotLabels,
                            onSlotSelected: (w) => setState(() => _selectedWnd = w),
                          )
                        : JsDecoderPlayer(
                            serverBaseUrl: state.assetServer.baseUrl,
                            controller: _player,
                            initialSplit: _split,
                            maxSplit: 3,
                            onWindowSelected: (w) => setState(() => _selectedWnd = w),
                            onStatus: (m) => setState(() {
                              _status = m;
                              _isError = false;
                            }),
                            onError: (m) => setState(() {
                              _status = m;
                              _isError = true;
                            }),
                          ),
                  ),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: _isError ? Colors.red.shade900 : Colors.grey.shade900,
              child: Text(_status, style: const TextStyle(fontSize: 12)),
            ),
          ],
        );
      },
    );
  }
}
