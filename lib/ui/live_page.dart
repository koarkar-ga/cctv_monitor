import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/hp_netsdk_service.dart';
import 'camera_thumbnail.dart';
import 'hp_native_player.dart';
import 'js_decoder_player.dart';
import 'safe_key_dialog.dart';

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
  final Map<int, Camera> _slotCameras = {};
  final Set<int> _playingSlots = {};
  StreamSubscription<Map<String, dynamic>>? _hpEventSub;
  Timer? _bwTimer;
  int _lastRxBytes = 0;
  final ValueNotifier<double> _kbpsNotifier = ValueNotifier<double>(0);

  String _query = '';
  int _channelLayout = 4; // 1 (1x1), 4 (2x2), 9 (3x3 max)
  int _selectedWnd = 0;
  int? _fullscreenSlot;
  String? _selectedDeviceKey;
  Camera? _activeCamera;
  List<Camera> _pagedCameras = [];
  String _pagedDeviceName = '';
  int _currentPage = 0;
  int _slideDirection = 1; // 1 = forward, -1 = backward

  bool _audioOn = false;
  bool _playingBatch = false;
  String _status = 'Select a device (Play All) or single camera from the tree to start live view';
  bool _isError = false;

  bool get _useHpNative =>
      widget.state.settings.mode == ConnectionMode.hikPartnerPro &&
      HpNetSdkService.isSupported;

  int get _jsSplit => switch (_channelLayout) {
        1 => 1,
        4 => 2,
        _ => 3,
      };

  int get _totalPages => _pagedCameras.isEmpty
      ? 1
      : (_pagedCameras.length / _channelLayout).ceil().clamp(1, 32);

  @override
  void initState() {
    super.initState();
    _hpEventSub = widget.state.hpNetSdk.events.listen((ev) {
      if (!mounted) return;
      final type = ev['type'];
      final slotId = (ev['slotId'] as num?)?.toInt();
      if (type == 'slotClick' && slotId != null && slotId >= 0 && slotId < 9) {
        setState(() => _selectedWnd = slotId);
        return;
      }
      if (type == 'slotDoubleClick' && slotId != null && slotId >= 0 && slotId < 9) {
        _toggleFullscreen(slotId);
        return;
      }
      if (ev['mode'] != 'live') return;
      if (type == 'error') {
        final errText = 'HPNetSDK error [${ev['code']}]: ${ev['message']}';
        setState(() {
          _status = errText;
          _isError = true;
        });
        if (isSafeKeyError(errText) &&
            _activeCamera != null &&
            _activeCamera!.deviceSerial.isNotEmpty) {
          final cam = _activeCamera!;
          showDeviceSafeKeyDialog(
            context: context,
            state: widget.state,
            deviceSerial: cam.deviceSerial,
            deviceName: cam.name,
            errorDetail: errText,
          ).then((newKey) {
            if (mounted && newKey != null) {
              _playCamera(cam, allowKeyPrompt: false);
            }
          });
        }
      }
    });
    _startBandwidthMonitor();
  }

  void _toggleFullscreen(int slot) {
    setState(() {
      if (_fullscreenSlot == slot) {
        _fullscreenSlot = null;
      } else {
        _fullscreenSlot = slot;
        _selectedWnd = slot;
      }
    });
  }

  void _startBandwidthMonitor() {
    if (!HpNetSdkService.isSupported) return;
    _bwTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final rx = await widget.state.hpNetSdk.getRxBytes();
      if (!mounted) return;
      if (_lastRxBytes > 0 && rx >= _lastRxBytes) {
        final deltaBytes = rx - _lastRxBytes;
        _kbpsNotifier.value = deltaBytes / 1024.0;
      }
      _lastRxBytes = rx;
    });
  }

  String _formatBandwidth(double kbps) {
    final mbps = (kbps * 8) / 1024.0;
    if (mbps >= 1.0) {
      return '↓ ${mbps.toStringAsFixed(2)} Mbps (${kbps.toStringAsFixed(0)} KB/s)';
    }
    return '↓ ${kbps.toStringAsFixed(1)} KB/s';
  }

  @override
  void dispose() {
    _bwTimer?.cancel();
    _kbpsNotifier.dispose();
    _hpEventSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  List<_DeviceNode> _buildTree(AppState state) {
    final map = <String, _DeviceNode>{};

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

  int _bestLayoutFor(int count) {
    if (count <= 1) return 1;
    if (count <= 4) return 4;
    return 9;
  }

  Future<void> _playCameraInSlot(Camera cam, int slot) async {
    final s = widget.state.settings;
    if (s.mode == ConnectionMode.hikPartnerPro) {
      if (!HpNetSdkService.isSupported) {
        throw Exception(
          'Hik-Partner Pro Live View requires HPNetSDK on Windows or Android '
          '(on macOS, use Hik-Connect for Teams or Hik DeviceGateway).',
        );
      }
      await widget.state.ensureHpNetSdkInitialized();
      await widget.state.hpNetSdk.startLive(
        slotId: slot,
        deviceSerial: cam.deviceSerial,
        channelNo: cam.channel,
        streamType: s.streamType == 'main' ? 0 : 1,
        safeKey: s.safeKeyForDevice(cam.deviceSerial),
      );
      _slotLabels[slot] = '${cam.name} (Ch ${cam.channel})';
      _slotCameras[slot] = cam;
      _playingSlots.add(slot);
      // Capture a thumbnail frame once the stream decodes
      Future<void>.delayed(const Duration(milliseconds: 2500), () async {
        if (!mounted) return;
        if (_slotLabels[slot] != '${cam.name} (Ch ${cam.channel})') return;
        try {
          final path = await widget.state.hpNetSdk.capture(slot);
          if (mounted && path != null && path.isNotEmpty) {
            await widget.state.saveCameraThumbnail(cam, path);
          }
        } catch (_) {}
      });
    } else if (s.mode == ConnectionMode.hikConnectTeams) {
      final hlsUrl = await widget.state.hct.getHlsUrl(cam, type: '1');
      _player.playHls(url: hlsUrl, label: cam.name, wndIndex: slot);
    } else {
      final rtspUrl = await widget.state.gateway.getLiveStreamUrl(cam);
      _player.playLive(
        accessUrl: s.wsUrl,
        rtspUrl: rtspUrl,
        auth: '${s.username}:${s.password}',
        wndIndex: slot,
      );
    }
  }

  Future<void> _playCamera(Camera cam, {bool allowKeyPrompt = true}) async {
    setState(() {
      _activeCamera = cam;
      _status = 'Requesting live stream for ${cam.name}…';
      _isError = false;
    });
    try {
      await _playCameraInSlot(cam, _selectedWnd);
      if (mounted) {
        setState(() {
          _status = 'Window #${_selectedWnd + 1}: ${cam.name}';
          _isError = false;
        });
      }
    } catch (e) {
      if (mounted && allowKeyPrompt && isSafeKeyError(e) && cam.deviceSerial.isNotEmpty) {
        final newKey = await showDeviceSafeKeyDialog(
          context: context,
          state: widget.state,
          deviceSerial: cam.deviceSerial,
          deviceName: cam.name,
          errorDetail: '$e',
        );
        if (mounted && newKey != null) {
          await _playCamera(cam, allowKeyPrompt: false);
          return;
        }
      }
      if (mounted) {
        setState(() {
          _status = 'Failed to start ${cam.name}: $e';
          _isError = true;
        });
      }
    }
  }

  Future<void> _playAllDeviceChannels(_DeviceNode dev) async {
    if (dev.cameras.isEmpty) return;
    final cams = dev.cameras.take(32).toList();
    final targetLayout = _bestLayoutFor(cams.length);

    setState(() {
      _selectedDeviceKey = dev.key;
      _activeCamera = cams.first;
      _pagedCameras = cams;
      _pagedDeviceName = dev.name;
      _channelLayout = targetLayout;
      _currentPage = 0;
      _slideDirection = 1;
      _selectedWnd = 0;
    });

    await _playCurrentPage();
  }

  Future<void> _goToPage(int nextPage) async {
    if (_playingBatch || _pagedCameras.isEmpty) return;
    final clamped = nextPage.clamp(0, _totalPages - 1);
    if (clamped == _currentPage) return;
    setState(() {
      _slideDirection = clamped > _currentPage ? 1 : -1;
      _currentPage = clamped;
      _selectedWnd = 0;
    });
    await _playCurrentPage();
  }

  Future<void> _playCurrentPage({bool allowKeyPrompt = true}) async {
    if (_pagedCameras.isEmpty) return;
    final startIdx = _currentPage * _channelLayout;
    final endIdx = math.min(startIdx + _channelLayout, _pagedCameras.length);
    final slice = _pagedCameras.sublist(startIdx, endIdx);

    setState(() {
      _playingBatch = true;
      _status =
          'Screen ${_currentPage + 1}/$_totalPages · Starting Ch ${startIdx + 1}–$endIdx on $_pagedDeviceName…';
      _isError = false;
    });

    if (_useHpNative) {
      await widget.state.hpNetSdk.stopAll();
      _slotLabels.clear();
      _slotCameras.clear();
      _playingSlots.clear();
    } else {
      _player.stopAll();
      _player.arrange(_jsSplit);
    }

    await Future<void>.delayed(const Duration(milliseconds: 220));

    var started = 0;
    String? lastErr;
    for (var i = 0; i < slice.length; i++) {
      if (!mounted) break;
      try {
        await _playCameraInSlot(slice[i], i);
        started++;
        if (mounted) {
          setState(() {
            _status =
                'Screen ${_currentPage + 1}/$_totalPages · Playing $started/${slice.length} (Ch ${startIdx + 1}–$endIdx) on $_pagedDeviceName';
          });
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));
      } catch (e) {
        lastErr = '$e';
      }
    }

    if (mounted &&
        started == 0 &&
        lastErr != null &&
        allowKeyPrompt &&
        isSafeKeyError(lastErr) &&
        slice.isNotEmpty &&
        slice.first.deviceSerial.isNotEmpty) {
      setState(() => _playingBatch = false);
      final newKey = await showDeviceSafeKeyDialog(
        context: context,
        state: widget.state,
        deviceSerial: slice.first.deviceSerial,
        deviceName: _pagedDeviceName,
        errorDetail: lastErr,
      );
      if (mounted && newKey != null) {
        await _playCurrentPage(allowKeyPrompt: false);
        return;
      }
    }

    if (mounted) {
      setState(() {
        _playingBatch = false;
        _status = lastErr != null && started == 0
            ? 'Failed to start $_pagedDeviceName: $lastErr'
            : 'Screen ${_currentPage + 1}/$_totalPages · Playing $started/${slice.length} (Ch ${startIdx + 1}–$endIdx) on $_pagedDeviceName';
        _isError = started == 0 && lastErr != null;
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
        final selectedDev = nodes.where((n) => n.key == _selectedDeviceKey).firstOrNull;
        final hasPages = _pagedCameras.isNotEmpty && _totalPages > 1;
        final pageStart = _currentPage * _channelLayout + 1;
        final pageEnd = math.min((_currentPage + 1) * _channelLayout, _pagedCameras.length);

        final isFs = _fullscreenSlot != null;

        return Column(
          children: [
            if (isFs)
              Container(
                color: const Color(0xFF121620),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const Icon(Icons.fullscreen, size: 18, color: Color(0xFFE53935)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _slotLabels[_fullscreenSlot] ?? 'Window #${_fullscreenSlot! + 1}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (HpNetSdkService.isSupported)
                      ValueListenableBuilder<double>(
                        valueListenable: _kbpsNotifier,
                        builder: (_, kbps, _) => Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: Text(
                            _formatBandwidth(kbps),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.lightGreenAccent,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    if (_slotCameras[_fullscreenSlot] != null &&
                        (state.auth.isAdmin || (state.auth.currentUser?.canPlayback ?? true))) ...[
                      FilledButton.icon(
                        icon: const Icon(Icons.history, size: 16),
                        label: const Text('Playback'),
                        onPressed: () {
                          final cam = _slotCameras[_fullscreenSlot]!;
                          setState(() => _fullscreenSlot = null);
                          state.hpNetSdk.hideAllSlots();
                          state.openCameraPlayback(cam);
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.fullscreen_exit, size: 16),
                      label: const Text('Exit Fullscreen'),
                      onPressed: () => setState(() => _fullscreenSlot = null),
                    ),
                  ],
                ),
              )
            else
              Container(
                color: const Color(0xFF121620),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Live Monitoring',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  Chip(label: Text('Win #${_selectedWnd + 1}')),
                  if (HpNetSdkService.isSupported)
                    ValueListenableBuilder<double>(
                      valueListenable: _kbpsNotifier,
                      builder: (_, kbps, _) => Chip(
                        avatar: const Icon(Icons.speed, size: 15, color: Colors.lightGreenAccent),
                        label: Text(
                          _formatBandwidth(kbps),
                          style: const TextStyle(
                              fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ),
                    ),
                  if (selectedDev != null && selectedDev.cameras.isNotEmpty)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.play_arrow, size: 16),
                      label: Text('Play All (${selectedDev.cameras.take(32).length} ch)'),
                      onPressed: _playingBatch ? null : () => _playAllDeviceChannels(selectedDev),
                    ),
                  if (_activeCamera != null &&
                      (state.auth.isAdmin || (state.auth.currentUser?.canPlayback ?? true)))
                    FilledButton.icon(
                      icon: const Icon(Icons.history, size: 16),
                      label: Text(
                        'Playback: ${_activeCamera!.name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () {
                        state.hpNetSdk.hideAllSlots();
                        state.openCameraPlayback(_activeCamera!);
                      },
                    ),
                  if (hasPages) ...[
                    OutlinedButton.icon(
                      icon: const Icon(Icons.chevron_left, size: 18),
                      label: const Text('Prev'),
                      onPressed: _playingBatch || _currentPage <= 0
                          ? null
                          : () => _goToPage(_currentPage - 1),
                    ),
                    Chip(
                      label: Text('Screen ${_currentPage + 1}/$_totalPages (Ch $pageStart–$pageEnd)'),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.chevron_right, size: 18),
                      label: const Text('Next'),
                      onPressed: _playingBatch || _currentPage >= _totalPages - 1
                          ? null
                          : () => _goToPage(_currentPage + 1),
                    ),
                  ],
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1×1')),
                      ButtonSegment(value: 4, label: Text('2×2')),
                      ButtonSegment(value: 9, label: Text('3×3')),
                    ],
                    selected: {_channelLayout},
                    onSelectionChanged: (v) {
                      final next = v.first;
                      setState(() {
                        _channelLayout = next;
                        if (_selectedWnd >= next) _selectedWnd = 0;
                        if (_currentPage >= _totalPages) _currentPage = 0;
                      });
                      if (!_useHpNative) _player.arrange(_jsSplit);
                    },
                  ),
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
                                : 'Snapshot failed on Win #${_selectedWnd + 1}';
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
                        setState(() {
                          _playingSlots.remove(_selectedWnd);
                        });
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
                        setState(() {
                          _slotLabels.clear();
                          _slotCameras.clear();
                          _playingSlots.clear();
                          _pagedCameras = [];
                          _currentPage = 0;
                        });
                      } else {
                        _player.stopAll();
                        setState(() {
                          _pagedCameras = [];
                          _currentPage = 0;
                        });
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
              child: LayoutBuilder(
                builder: (_, box) {
                  final pref = state.settings.androidLayoutMode;
                  final isMobile = pref == 'mobile' || (pref == 'auto' && box.maxWidth < 700);

                  final treeWidget = Column(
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
                                  final isDevSel = _selectedDeviceKey == dev.key;
                                  return ExpansionTile(
                                    key: PageStorageKey('dev-${dev.key}'),
                                    initiallyExpanded: i == 0,
                                    backgroundColor: isDevSel
                                        ? const Color(0xFFD32F2F).withValues(alpha: 0.08)
                                        : null,
                                    tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                                    childrenPadding: const EdgeInsets.only(left: 14),
                                    onExpansionChanged: (_) =>
                                        setState(() => _selectedDeviceKey = dev.key),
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
                                    trailing: dev.cameras.isEmpty
                                        ? null
                                        : Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                tooltip: 'Set Stream Key / Verification Code',
                                                icon: const Icon(
                                                  Icons.vpn_key_outlined,
                                                  size: 18,
                                                  color: Colors.white60,
                                                ),
                                                onPressed: () async {
                                                  final newKey = await showDeviceSafeKeyDialog(
                                                    context: context,
                                                    state: widget.state,
                                                    deviceSerial: dev.key,
                                                    deviceName: dev.name,
                                                  );
                                                  if (mounted && newKey != null) {
                                                    await _playAllDeviceChannels(dev);
                                                  }
                                                },
                                              ),
                                              IconButton(
                                                tooltip:
                                                    'Play All Channels (${dev.cameras.take(32).length})',
                                                icon: const Icon(
                                                  Icons.play_circle_fill,
                                                  color: Color(0xFFD32F2F),
                                                  size: 22,
                                                ),
                                                onPressed: _playingBatch
                                                    ? null
                                                    : () => _playAllDeviceChannels(dev),
                                              ),
                                            ],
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
                                                contentPadding: const EdgeInsets.symmetric(
                                                    horizontal: 8, vertical: 2),
                                                leading: CameraThumbnail(
                                                  camera: c,
                                                  thumbnailSource: state.thumbnailFor(c),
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
                                                onTap: () {
                                                  setState(() => _selectedDeviceKey = dev.key);
                                                  _playCamera(c);
                                                },
                                              ),
                                          ],
                                  );
                                },
                              ),
                      ),
                    ],
                  );

                  final gridWidget = AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    transitionBuilder: (child, anim) => SlideTransition(
                      position: Tween<Offset>(
                        begin: Offset(_slideDirection * 0.12, 0),
                        end: Offset.zero,
                      ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey('live-page-$_currentPage-$_channelLayout'),
                      child: _useHpNative
                          ? HpNativeVideoGrid(
                              sdk: state.hpNetSdk,
                              channelLayout: _channelLayout,
                              selectedSlot: _selectedWnd,
                              slotLabels: _slotLabels,
                              slotCameras: _slotCameras,
                              playingSlots: _playingSlots,
                              thumbnailProvider: state.thumbnailFor,
                              fullscreenSlot: _fullscreenSlot,
                              onSlotSelected: (w) => setState(() => _selectedWnd = w),
                              onSlotDoubleTap: _toggleFullscreen,
                              onPlaySlot: (w, cam) {
                                setState(() => _selectedWnd = w);
                                _playCamera(cam);
                              },
                            )
                          : JsDecoderPlayer(
                              serverBaseUrl: state.assetServer.baseUrl,
                              controller: _player,
                              initialSplit: _jsSplit,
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
                  );

                  if (isFs) {
                    return gridWidget;
                  }
                  if (isMobile) {
                    return Column(
                      children: [
                        Expanded(flex: 6, child: gridWidget),
                        const Divider(height: 1),
                        Expanded(flex: 4, child: treeWidget),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Container(
                        width: 280,
                        color: const Color(0xFF0F131B),
                        child: treeWidget,
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: gridWidget),
                    ],
                  );
                },
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: _isError ? Colors.red.shade900 : const Color(0xFF121620),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _status,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  if (_isError && _activeCamera != null && _activeCamera!.deviceSerial.isNotEmpty)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.black38,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.vpn_key_outlined, size: 14),
                      label: const Text('Enter Stream Key', style: TextStyle(fontSize: 11.5)),
                      onPressed: () async {
                        final cam = _activeCamera!;
                        final newKey = await showDeviceSafeKeyDialog(
                          context: context,
                          state: widget.state,
                          deviceSerial: cam.deviceSerial,
                          deviceName: cam.name,
                          errorDetail: _status,
                        );
                        if (mounted && newKey != null) {
                          await _playCamera(cam, allowKeyPrompt: false);
                        }
                      },
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
