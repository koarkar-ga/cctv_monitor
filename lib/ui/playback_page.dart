import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/hp_netsdk_service.dart';
import 'camera_thumbnail.dart';
import 'hp_native_player.dart';
import 'js_decoder_player.dart';
import 'playback_calendar_dialog.dart';
import 'playback_timeline.dart';
import 'safe_key_dialog.dart';

class PlaybackPage extends StatefulWidget {
  const PlaybackPage({super.key, required this.state});
  final AppState state;

  @override
  State<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends State<PlaybackPage> {
  static const _pbSlotId = 100;

  final _player = JsDecoderController();
  StreamSubscription<Map<String, dynamic>>? _hpEventSub;
  String? _selectedDeviceSerial;
  Camera? _camera;
  DateTime _day = DateTime.now();
  TimeOfDay _from = const TimeOfDay(hour: 0, minute: 0);
  TimeOfDay _to = const TimeOfDay(hour: 23, minute: 59);
  double _seekSeconds = 0; // 0..86399 seconds of _day
  List<RecordingSegment> _segments = [];
  bool _searching = false;
  bool _downloading = false;
  int _downloadPercent = 0;
  int _downloadBytes = 0;
  Timer? _dlTimer;
  Timer? _playClockTimer;
  bool _audioOn = false;
  bool _isPlaying = false;
  bool _paused = false;
  bool _isFullscreen = false;
  static const List<int> _speedSteps = [1, 2, 4, 8];
  static const List<double> _zoomSteps = [1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0];
  int _speed = 1; // 1, 2, 4, 8 (click-toggle)
  double _zoom = 1.0; // scroll zoom 1.0x..8.0x around cursor
  double _zoomCx = 0.5;
  double _zoomCy = 0.5;
  String _status = 'Select camera and time range to search or play';
  bool _isError = false;

  bool get _useHpNative =>
      widget.state.settings.mode == ConnectionMode.hikPartnerPro &&
      HpNetSdkService.isSupported;

  @override
  void initState() {
    super.initState();
    widget.state.playbackRequest.addListener(_onRequest);
    _hpEventSub = widget.state.hpNetSdk.events.listen((ev) {
      if (!mounted) return;
      final type = ev['type'];
      final slotId = (ev['slotId'] as num?)?.toInt();
      if (type == 'slotDoubleClick' && slotId == _pbSlotId) {
        setState(() => _isFullscreen = !_isFullscreen);
        return;
      }
      if (type == 'slotWheelZoom' && slotId == _pbSlotId) {
        final delta = (ev['delta'] as num?)?.toInt() ?? 0;
        final nx = (ev['nx'] as num?)?.toDouble() ?? 0.5;
        final ny = (ev['ny'] as num?)?.toDouble() ?? 0.5;
        _stepScrollZoom(delta, nx, ny);
        return;
      }
      if (ev['mode'] != 'playback') return;
      if (type == 'error') {
        setState(() {
          _status = 'HPNetSDK playback error [${ev['code']}]: ${ev['message']}';
          _isError = true;
        });
      }
    });
    _playClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_isPlaying || _paused) return;
      final step = _speed < 0 ? (1.0 / _speed.abs()) : _speed.toDouble();
      final maxSec = (_to.hour * 3600 + _to.minute * 60 + 59).toDouble().clamp(60.0, 86399.0);
      setState(() {
        _seekSeconds = (_seekSeconds + step).clamp(0.0, maxSec);
      });
    });
  }

  @override
  void dispose() {
    _playClockTimer?.cancel();
    _dlTimer?.cancel();
    _hpEventSub?.cancel();
    widget.state.playbackRequest.removeListener(_onRequest);
    super.dispose();
  }

  void _onRequest() {
    final r = widget.state.playbackRequest.value;
    if (r == null) return;
    setState(() {
      _selectedDeviceSerial = r.camera.deviceSerial.isNotEmpty
          ? r.camera.deviceSerial
          : r.camera.devIndex;
      _camera = r.camera;
      _day = r.start;
      _from = TimeOfDay.fromDateTime(r.start);
      _to = TimeOfDay.fromDateTime(r.end);
      _seekSeconds = (r.start.hour * 3600 + r.start.minute * 60 + r.start.second).toDouble();
    });
    widget.state.playbackRequest.value = null;
    _search();
    _playByTime(r.start, r.end);
  }

  void _cyclePlaybackSpeed() {
    final idx = _speedSteps.indexOf(_speed);
    final next = _speedSteps[(idx + 1) % _speedSteps.length];
    setState(() {
      _speed = next;
      _status = 'Playback speed: $next×';
    });
    if (_useHpNative) {
      widget.state.hpNetSdk.setPlaybackSpeed(_pbSlotId, next);
    } else if (next > 1) {
      _player.fast(0);
    }
  }

  void _stepScrollZoom(int delta, double cx, double cy) {
    if (!_isPlaying || !_useHpNative || delta == 0) return;
    var idx = _zoomSteps.indexWhere((z) => (z - _zoom).abs() < 0.05);
    if (idx < 0) idx = 0;
    final nextIdx = (idx + (delta > 0 ? 1 : -1)).clamp(0, _zoomSteps.length - 1);
    final nextZoom = _zoomSteps[nextIdx];
    setState(() {
      _zoom = nextZoom;
      _zoomCx = nextZoom <= 1.0 ? 0.5 : cx.clamp(0.0, 1.0);
      _zoomCy = nextZoom <= 1.0 ? 0.5 : cy.clamp(0.0, 1.0);
      _status = nextZoom <= 1.0
          ? 'Zoom reset (1.0×)'
          : 'Zoom ${nextZoom.toStringAsFixed(1)}× (Scroll mouse wheel to Zoom In / Out)';
    });
    widget.state.hpNetSdk.zoomPlayback(_pbSlotId, nextZoom, cx: _zoomCx, cy: _zoomCy);
  }

  DateTime _at(TimeOfDay t) => DateTime(_day.year, _day.month, _day.day, t.hour, t.minute);

  DateTime _fromSec(double sec) {
    final s = sec.round().clamp(0, 86399);
    return DateTime(_day.year, _day.month, _day.day, s ~/ 3600, (s % 3600) ~/ 60, s % 60);
  }

  String _fmtSec(double sec) => DateFormat('HH:mm:ss').format(_fromSec(sec));

  Future<void> _search() async {
    final cam = _camera;
    if (cam == null) return;
    setState(() {
      _searching = true;
      _status = 'Searching recordings…';
      _isError = false;
    });
    try {
      final list = await widget.state.searchRecordings(cam, _at(_from), _at(_to));
      setState(() {
        _segments = list;
        _status = 'Found ${list.length} recording segment(s)';
      });
    } catch (e) {
      setState(() {
        _status = 'Search error: $e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _playByTime(
    DateTime start,
    DateTime end, {
    int targetType = 0,
    bool allowKeyPrompt = true,
  }) async {
    final cam = _camera;
    if (cam == null) return;
    final s = widget.state.settings;
    setState(() {
      _seekSeconds = (start.hour * 3600 + start.minute * 60 + start.second).toDouble();
      _status = 'Requesting playback stream (${DateFormat('HH:mm:ss').format(start)})…';
      _isError = false;
    });
    try {
      if (s.mode == ConnectionMode.hikPartnerPro) {
        if (!HpNetSdkService.isSupported) {
          throw Exception(
            'Hik-Partner Pro Playback requires HPNetSDK on Windows or Android '
            '(on macOS, use Hik-Connect for Teams or Hik DeviceGateway).',
          );
        }
        await widget.state.ensureHpNetSdkInitialized();
        await widget.state.hpNetSdk.startPlayback(
          slotId: _pbSlotId,
          deviceSerial: cam.deviceSerial,
          channelNo: cam.channel,
          start: start,
          end: end,
          safeKey: s.safeKeyForDevice(cam.deviceSerial),
        );
        _isPlaying = true;
        _paused = false;
        _speed = 1;
        _zoom = 1.0;
        // Capture a thumbnail frame once playback decodes
        Future<void>.delayed(const Duration(milliseconds: 2500), () async {
          if (!mounted || !_isPlaying || _camera?.id != cam.id) return;
          try {
            final path = await widget.state.hpNetSdk.capture(_pbSlotId);
            if (mounted && path != null && path.isNotEmpty) {
              await widget.state.saveCameraThumbnail(cam, path);
            }
          } catch (_) {}
        });
      } else if (s.mode == ConnectionMode.hikConnectTeams) {
        final hlsUrl = await widget.state.hct.getHlsUrl(
          cam,
          type: targetType == 1 ? '3' : '2',
          startTime: start,
          stopTime: end,
        );
        _player.playHls(url: hlsUrl, label: '${cam.name} (Playback)', wndIndex: 0);
        _isPlaying = true;
        _paused = false;
      } else {
        final url = await widget.state.gateway.getPlaybackStreamUrl(cam, start, end);
        _player.playBack(
          accessUrl: s.wsUrl,
          rtspUrl: url,
          auth: '${s.username}:${s.password}',
        );
        _isPlaying = true;
        _paused = false;
      }
      setState(() => _status = 'Playing ${cam.name} from ${DateFormat('HH:mm:ss').format(start)}');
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
          await _playByTime(start, end, targetType: targetType, allowKeyPrompt: false);
          return;
        }
      }
      setState(() {
        _isPlaying = false;
        _paused = false;
        _status = 'Playback error: $e';
        _isError = true;
      });
    }
  }

  Future<void> _playSegment(RecordingSegment seg) async {
    final s = widget.state.settings;
    if (s.mode == ConnectionMode.hikConnectTeams || s.mode == ConnectionMode.hikPartnerPro) {
      await _playByTime(seg.startTime, seg.endTime, targetType: seg.targetType);
      return;
    }
    _player.playBack(
      accessUrl: s.wsUrl,
      rtspUrl: seg.playbackUri,
      auth: '${s.username}:${s.password}',
    );
    setState(() {
      _status =
          'Playing segment ${DateFormat('HH:mm:ss').format(seg.startTime)} - ${DateFormat('HH:mm:ss').format(seg.endTime)}';
      _isError = false;
    });
  }

  Future<void> _showCutDownloadDialog() async {
    final cam = _camera;
    if (cam == null) return;
    if (!_useHpNative) {
      setState(() {
        _status = 'Cut & Download MP4 is supported via native HPNetSDK on Windows & Android';
        _isError = true;
      });
      return;
    }
    final defaultStart = _fromSec(_seekSeconds);
    final defaultEnd = defaultStart.add(const Duration(minutes: 2));
    final startCtrl = TextEditingController(text: DateFormat('HH:mm:ss').format(defaultStart));
    final endCtrl = TextEditingController(text: DateFormat('HH:mm:ss').format(defaultEnd));

    await widget.state.hpNetSdk.hideAllSlots();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cut & Download Clip (${cam.name})'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Date: ${DateFormat('yyyy-MM-dd').format(_day)}',
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
              const SizedBox(height: 12),
              TextField(
                controller: startCtrl,
                decoration: const InputDecoration(
                  labelText: 'Cut Start Time (HH:mm:ss)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: endCtrl,
                decoration: const InputDecoration(
                  labelText: 'Cut End Time (HH:mm:ss)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.download),
            label: const Text('Download MP4'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (ok != true) return;

    DateTime? parseTime(String text) {
      final parts = text.trim().split(':').map((e) => int.tryParse(e)).toList();
      if (parts.length < 2 || parts[0] == null || parts[1] == null) return null;
      return DateTime(
        _day.year,
        _day.month,
        _day.day,
        parts[0]!.clamp(0, 23),
        parts[1]!.clamp(0, 59),
        (parts.length > 2 ? (parts[2] ?? 0) : 0).clamp(0, 59),
      );
    }

    final cutStart = parseTime(startCtrl.text);
    final cutEnd = parseTime(endCtrl.text);
    if (cutStart == null || cutEnd == null || !cutEnd.isAfter(cutStart)) {
      setState(() {
        _status = 'Invalid Cut time range (End Time must be after Start Time)';
        _isError = true;
      });
      return;
    }

    final durationSec = cutEnd.difference(cutStart).inSeconds.clamp(5, 3600);
    final expectedBytes = durationSec * 160 * 1024; // ~1.3 Mbps H.264/H.265 estimate

    setState(() {
      _downloading = true;
      _downloadPercent = 1;
      _downloadBytes = 0;
      _status =
          'Downloading clip ${DateFormat('HH:mm:ss').format(cutStart)} – ${DateFormat('HH:mm:ss').format(cutEnd)} (1%)…';
      _isError = false;
    });

    _dlTimer?.cancel();
    _dlTimer = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (!mounted || !_downloading) return;
      final prog = await widget.state.hpNetSdk.getDownloadProgress();
      if (!mounted || !_downloading) return;
      final bytes = prog.bytes;
      int pct = _downloadPercent;
      if (bytes > 0) {
        pct = ((bytes / expectedBytes) * 100).round().clamp(1, 96);
      } else if (pct < 15) {
        pct += 1;
      }
      final mb = (bytes / (1024 * 1024)).toStringAsFixed(2);
      setState(() {
        _downloadBytes = bytes;
        _downloadPercent = pct;
        _status = 'Downloading clip… $pct% ($mb MB)';
      });
    });

    try {
      await widget.state.ensureHpNetSdkInitialized();
      final savedPath = await widget.state.hpNetSdk.downloadClip(
        deviceSerial: cam.deviceSerial,
        channelNo: cam.channel,
        start: cutStart,
        end: cutEnd,
        safeKey: widget.state.settings.safeKeyForDevice(cam.deviceSerial),
      );
      _dlTimer?.cancel();
      if (mounted) {
        setState(() {
          _downloadPercent = savedPath != null ? 100 : 0;
          _status = savedPath != null
              ? 'Clip downloaded (100%): $savedPath'
              : 'Clip download returned no file';
          _isError = savedPath == null;
        });
      }
    } catch (e) {
      _dlTimer?.cancel();
      if (mounted) {
        setState(() {
          _status = 'Download failed: $e';
          _isError = true;
        });
      }
    } finally {
      _dlTimer?.cancel();
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (_, _) {
        final allCams = widget.state.cameras;
        final devices = widget.state.devices;
        // Build device list (either from state.devices or inferred from cameras)
        final devMap = <String, String>{};
        for (final d in devices) {
          final k = d.serialNo.isNotEmpty ? d.serialNo : d.id;
          devMap[k] = d.name.isNotEmpty ? d.name : k;
        }
        for (final c in allCams) {
          final k = c.deviceSerial.isNotEmpty ? c.deviceSerial : c.devIndex;
          devMap.putIfAbsent(k, () => k);
        }
        final activeDevKey =
            (_selectedDeviceSerial != null && devMap.containsKey(_selectedDeviceSerial))
                ? _selectedDeviceSerial
                : (_camera != null
                    ? (_camera!.deviceSerial.isNotEmpty ? _camera!.deviceSerial : _camera!.devIndex)
                    : null);
        final cams = activeDevKey == null
            ? allCams
            : allCams
                .where((c) =>
                    c.deviceSerial == activeDevKey || c.devIndex == activeDevKey)
                .toList()
          ..sort((a, b) => a.channel.compareTo(b.channel));
        final minSec = (_from.hour * 3600 + _from.minute * 60).toDouble();
        final maxSec = (_to.hour * 3600 + _to.minute * 60 + 59).toDouble().clamp(minSec + 60, 86399.0);
        final sliderVal = _seekSeconds.clamp(minSec, maxSec);

        return Column(
          children: [
            if (_isFullscreen)
              Container(
                color: const Color(0xFF121620),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const Icon(Icons.history, size: 18, color: Color(0xFFE53935)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_camera?.name ?? 'Playback'} · ${_fmtSec(sliderVal)}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.fullscreen_exit, size: 16),
                      label: const Text('Exit Fullscreen'),
                      onPressed: () => setState(() => _isFullscreen = false),
                    ),
                  ],
                ),
              )
            else
              Container(
                color: const Color(0xFF121620),
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Device Selector (renamed M2S Device Names)
                  DropdownButton<String>(
                    value: devMap.containsKey(activeDevKey) ? activeDevKey : null,
                    hint: const Text('Select device'),
                    items: [
                      for (final e in devMap.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.router_outlined, size: 15, color: Colors.white60),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 180),
                                child: Text(e.value, overflow: TextOverflow.ellipsis),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: (devKey) {
                      if (devKey == null) return;
                      final devCams = allCams
                          .where((c) => c.deviceSerial == devKey || c.devIndex == devKey)
                          .toList()
                        ..sort((a, b) => a.channel.compareTo(b.channel));
                      setState(() {
                        _selectedDeviceSerial = devKey;
                        _camera = devCams.isNotEmpty ? devCams.first : null;
                        _segments = [];
                      });
                      if (_camera != null) _search();
                    },
                  ),
                  DropdownButton<String>(
                    value: cams.any((c) => c.id == _camera?.id) ? _camera!.id : null,
                    hint: const Text('Select channel'),
                    itemHeight: 48,
                    items: [
                      for (final c in cams)
                        DropdownMenuItem(
                          value: c.id,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CameraThumbnail(
                                camera: c,
                                thumbnailSource: widget.state.thumbnailFor(c),
                                width: 42,
                                height: 26,
                              ),
                              const SizedBox(width: 8),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 150),
                                child: Text(
                                  c.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: (id) {
                      setState(() {
                        _camera = cams.firstWhere((c) => c.id == id);
                        _segments = [];
                      });
                      _search();
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_month, size: 16, color: Color(0xFF22C55E)),
                    label: Text(DateFormat('yyyy-MM-dd').format(_day)),
                    onPressed: () async {
                      final d = await showPlaybackCalendarDialog(
                        context: context,
                        state: widget.state,
                        camera: _camera,
                        initialDate: _day,
                      );
                      if (d != null) {
                        setState(() {
                          _day = d;
                          _segments = [];
                        });
                        if (_camera != null) _search();
                      }
                    },
                  ),
                  OutlinedButton(
                    child: Text('From ${_from.format(context)}'),
                    onPressed: () async {
                      final t = await showTimePicker(context: context, initialTime: _from);
                      if (t != null) setState(() => _from = t);
                    },
                  ),
                  OutlinedButton(
                    child: Text('To ${_to.format(context)}'),
                    onPressed: () async {
                      final t = await showTimePicker(context: context, initialTime: _to);
                      if (t != null) setState(() => _to = t);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: _searching
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 18),
                    label: const Text('Search'),
                    onPressed: _camera == null || _searching ? null : _search,
                  ),
                  // Single unified Play / Pause / Resume toggle button
                  if (_isPlaying && !_paused)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.amber.shade700,
                        foregroundColor: Colors.black,
                      ),
                      icon: const Icon(Icons.pause),
                      label: const Text('Pause'),
                      onPressed: () {
                        setState(() {
                          _paused = true;
                          _status = 'Paused ${_camera?.name ?? ''}';
                        });
                        if (_useHpNative) {
                          widget.state.hpNetSdk.pausePlayback(_pbSlotId);
                        } else {
                          _player.pause(0);
                        }
                      },
                    )
                  else
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow),
                      label: Text(_isPlaying && _paused ? 'Resume' : 'Play'),
                      onPressed: _camera == null
                          ? null
                          : () {
                              if (_isPlaying && _paused) {
                                setState(() {
                                  _paused = false;
                                  _status = 'Playing ${_camera?.name ?? ''}';
                                });
                                if (_useHpNative) {
                                  widget.state.hpNetSdk.resumePlayback(_pbSlotId);
                                } else {
                                  _player.resume(0);
                                }
                              } else {
                                _playByTime(_fromSec(sliderVal), _at(_to));
                              }
                            },
                    ),
                  IconButton(
                    tooltip: 'Stop',
                    icon: const Icon(Icons.stop),
                    onPressed: () {
                      if (_useHpNative) {
                        widget.state.hpNetSdk.stopPlayback(_pbSlotId);
                      } else {
                        _player.stop(0);
                      }
                      setState(() {
                        _isPlaying = false;
                        _paused = false;
                        _status = 'Stopped';
                      });
                    },
                  ),
                  // Forward Speed click-toggle (1x -> 2x -> 4x -> 8x -> 1x)
                  FilledButton.tonalIcon(
                    style: _speed > 1
                        ? FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF1E88E5).withValues(alpha: 0.28),
                            foregroundColor: Colors.lightBlueAccent,
                          )
                        : null,
                    icon: const Icon(Icons.fast_forward, size: 17),
                    label: Text('$_speed×'),
                    onPressed: _isPlaying ? _cyclePlaybackSpeed : null,
                  ),
                  // Cursor Scroll Zoom indicator (scroll wheel on video to zoom in/out; click to reset)
                  if (_useHpNative)
                    Tooltip(
                      message: 'Scroll mouse wheel over video to Zoom In / Out at cursor (click to reset)',
                      child: OutlinedButton.icon(
                        icon: Icon(
                          _zoom > 1.0 ? Icons.zoom_in : Icons.search,
                          size: 16,
                          color: _zoom > 1.0 ? Colors.lightGreenAccent : null,
                        ),
                        label: Text(
                          _zoom > 1.0 ? 'Zoom ${_zoom.toStringAsFixed(1)}×' : 'Scroll Zoom 1×',
                        ),
                        onPressed: _zoom > 1.0
                            ? () {
                                setState(() {
                                  _zoom = 1.0;
                                  _zoomCx = 0.5;
                                  _zoomCy = 0.5;
                                  _status = 'Zoom reset (1.0×)';
                                });
                                widget.state.hpNetSdk.zoomPlayback(_pbSlotId, 1.0);
                              }
                            : null,
                      ),
                    ),
                  // Cut & Download button with live percentage
                  FilledButton.tonalIcon(
                    icon: _downloading
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              value: _downloadPercent / 100.0,
                              strokeWidth: 2.2,
                            ),
                          )
                        : const Icon(Icons.content_cut, size: 16),
                    label: Text(_downloading ? 'Downloading $_downloadPercent%' : 'Cut & Download'),
                    onPressed: _camera == null || _downloading ? null : _showCutDownloadDialog,
                  ),
                  IconButton(
                    tooltip: _audioOn ? 'Mute' : 'Enable audio',
                    icon: Icon(_audioOn ? Icons.volume_up : Icons.volume_off),
                    onPressed: () {
                      setState(() => _audioOn = !_audioOn);
                      if (_useHpNative) {
                        if (_audioOn) {
                          widget.state.hpNetSdk.openSound(_pbSlotId);
                        } else {
                          widget.state.hpNetSdk.closeSound(_pbSlotId);
                        }
                      } else {
                        if (_audioOn) {
                          _player.openSound(0);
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
                        final path = await widget.state.hpNetSdk.capture(_pbSlotId);
                        if (mounted) {
                          setState(() {
                            _status = path != null
                                ? 'Snapshot saved: $path'
                                : 'Snapshot failed';
                            _isError = path == null;
                          });
                        }
                      } else {
                        _player.capture(0);
                      }
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  if (!_isFullscreen && _segments.isNotEmpty) ...[
                    SizedBox(
                      width: 220,
                      child: ListView.separated(
                        itemCount: _segments.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final seg = _segments[i];
                          final fmt = DateFormat('HH:mm:ss');
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.movie_outlined, size: 18),
                            title: Text('${fmt.format(seg.startTime)} – ${fmt.format(seg.endTime)}'),
                            subtitle: Text(
                              seg.codecType.isEmpty ? 'Track ${seg.trackId}' : seg.codecType,
                            ),
                            onTap: () => _playSegment(seg),
                          );
                        },
                      ),
                    ),
                    const VerticalDivider(width: 1),
                  ],
                  Expanded(
                    child: _useHpNative
                        ? HpNativeVideoGrid(
                            sdk: widget.state.hpNetSdk,
                            channelLayout: 1,
                            selectedSlot: 0,
                            slotOffset: _pbSlotId,
                            slotCameras: {
                              _pbSlotId: ?_camera,
                            },
                            playingSlots: {
                              if (_isPlaying) _pbSlotId,
                            },
                            thumbnailProvider: widget.state.thumbnailFor,
                            fullscreenSlot: _isFullscreen ? 0 : null,
                            onSlotDoubleTap: (_) =>
                                setState(() => _isFullscreen = !_isFullscreen),
                            onPlaySlot: (_, _) {
                              if (_camera != null) {
                                _playByTime(_fromSec(sliderVal), _at(_to));
                              }
                            },
                            slotLabels: {
                              if (_camera != null)
                                _pbSlotId: _isPlaying
                                    ? '${_camera!.name} (${_paused ? '⏸ PAUSED' : '● PLAYING'} · ${_fmtSec(sliderVal)})'
                                    : '${_camera!.name} (Playback)',
                            },
                          )
                        : JsDecoderPlayer(
                            serverBaseUrl: widget.state.assetServer.baseUrl,
                            controller: _player,
                            initialSplit: 1,
                            maxSplit: 1,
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
            // Horizontal Scrollable Time Ruler (Green = Recorded, No Color = Empty, Icons = Human/Vehicle/Motion)
            if (!_isFullscreen)
              PlaybackTimelineRuler(
                day: _day,
                currentSeconds: sliderVal,
                minSeconds: minSec,
                maxSeconds: maxSec,
                segments: _segments,
                events: _camera == null
                    ? const []
                    : widget.state.alerts.events
                        .where((e) =>
                            e.cameraId == _camera!.id ||
                            (e.deviceSerial.isNotEmpty &&
                                e.deviceSerial == _camera!.deviceSerial &&
                                e.channelId == _camera!.channel))
                        .toList(),
                isPlaying: _isPlaying,
                isPaused: _paused,
                onChanged: (v) => setState(() => _seekSeconds = v),
                onSeekEnd: (v) {
                  if (_camera != null) {
                    _playByTime(_fromSec(v), _at(_to));
                  }
                },
                onSkipSeconds: (delta) {
                  final next = (_seekSeconds + delta).clamp(minSec, maxSec);
                  setState(() => _seekSeconds = next);
                  if (_camera != null) {
                    _playByTime(_fromSec(next), _at(_to));
                  }
                },
              ),
            if (_downloading)
              Container(
                color: const Color(0xFF1A202C),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const Icon(Icons.downloading, size: 16, color: Colors.lightGreenAccent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Cutting & Downloading MP4 (${(_downloadBytes / (1024 * 1024)).toStringAsFixed(2)} MB)',
                                style: const TextStyle(fontSize: 11.5, color: Colors.white),
                              ),
                              Text(
                                '$_downloadPercent%',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.lightGreenAccent,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: _downloadPercent / 100.0,
                              minHeight: 5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Cancel download',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _dlTimer?.cancel();
                        widget.state.hpNetSdk.stopDownload();
                        setState(() {
                          _downloading = false;
                          _status = 'Download cancelled';
                        });
                      },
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
