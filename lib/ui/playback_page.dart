import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../services/hp_netsdk_service.dart';
import 'hp_native_player.dart';
import 'js_decoder_player.dart';

class PlaybackPage extends StatefulWidget {
  const PlaybackPage({super.key, required this.state});
  final AppState state;

  @override
  State<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends State<PlaybackPage> {
  static const _pbSlotId = 10;

  final _player = JsDecoderController();
  StreamSubscription<Map<String, dynamic>>? _hpEventSub;
  Camera? _camera;
  DateTime _day = DateTime.now();
  TimeOfDay _from = const TimeOfDay(hour: 0, minute: 0);
  TimeOfDay _to = const TimeOfDay(hour: 23, minute: 59);
  List<RecordingSegment> _segments = [];
  bool _searching = false;
  bool _audioOn = false;
  bool _paused = false;
  int _speed = 1;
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
      if (!mounted || ev['mode'] != 'playback') return;
      if (ev['type'] == 'error') {
        setState(() {
          _status = 'HPNetSDK playback error [${ev['code']}]: ${ev['message']}';
          _isError = true;
        });
      }
    });
  }

  @override
  void dispose() {
    _hpEventSub?.cancel();
    widget.state.playbackRequest.removeListener(_onRequest);
    super.dispose();
  }

  void _onRequest() {
    final r = widget.state.playbackRequest.value;
    if (r == null) return;
    setState(() {
      _camera = r.camera;
      _day = r.start;
      _from = TimeOfDay.fromDateTime(r.start);
      _to = TimeOfDay.fromDateTime(r.end);
    });
    widget.state.playbackRequest.value = null;
    _playByTime(r.start, r.end);
  }

  DateTime _at(TimeOfDay t) => DateTime(_day.year, _day.month, _day.day, t.hour, t.minute);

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

  Future<void> _playByTime(DateTime start, DateTime end, {int targetType = 0}) async {
    final cam = _camera;
    if (cam == null) return;
    final s = widget.state.settings;
    if (s.demoMode) {
      setState(() {
        _status = 'Demo Mode: Playback ${cam.name} '
            '(${DateFormat('HH:mm:ss').format(start)} - ${DateFormat('HH:mm:ss').format(end)}). '
            'Disable Demo Mode in Settings to stream real recordings.';
        _isError = false;
      });
      return;
    }
    setState(() {
      _status = 'Requesting playback stream…';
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
          safeKey: s.hppSafeKey,
        );
        _paused = false;
        _speed = 1;
      } else if (s.mode == ConnectionMode.hikConnectTeams) {
        final hlsUrl = await widget.state.hct.getHlsUrl(
          cam,
          type: targetType == 1 ? '3' : '2', // 2=local, 3=cloud
          startTime: start,
          stopTime: end,
        );
        _player.playHls(url: hlsUrl, label: '${cam.name} (Playback)', wndIndex: 0);
      } else {
        final url = await widget.state.gateway.getPlaybackStreamUrl(cam, start, end);
        _player.playBack(
          accessUrl: s.wsUrl,
          rtspUrl: url,
          auth: '${s.username}:${s.password}',
        );
      }
      setState(() => _status = 'Playing ${cam.name}');
    } catch (e) {
      setState(() {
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
    if (s.demoMode) {
      setState(() {
        _status = 'Demo Mode: Segment ${DateFormat('HH:mm:ss').format(seg.startTime)}';
        _isError = false;
      });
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (_, _) {
        final cams = widget.state.cameras;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<String>(
                    value: cams.any((c) => c.id == _camera?.id) ? _camera!.id : null,
                    hint: const Text('Select camera'),
                    items: [
                      for (final c in cams) DropdownMenuItem(value: c.id, child: Text(c.name)),
                    ],
                    onChanged: (id) =>
                        setState(() => _camera = cams.firstWhere((c) => c.id == id)),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today, size: 16),
                    label: Text(DateFormat('yyyy-MM-dd').format(_day)),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _day,
                        firstDate: DateTime(2015),
                        lastDate: DateTime.now(),
                      );
                      if (d != null) setState(() => _day = d);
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
                  FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play by Time'),
                    onPressed: _camera == null ? null : () => _playByTime(_at(_from), _at(_to)),
                  ),
                  if (_useHpNative)
                    IconButton(
                      tooltip: _paused ? 'Resume' : 'Pause',
                      icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                      onPressed: () {
                        setState(() => _paused = !_paused);
                        if (_paused) {
                          widget.state.hpNetSdk.pausePlayback(_pbSlotId);
                        } else {
                          widget.state.hpNetSdk.resumePlayback(_pbSlotId);
                        }
                      },
                    ),
                  IconButton(
                    tooltip: 'Slow forward',
                    icon: const Icon(Icons.fast_rewind),
                    onPressed: () {
                      if (_useHpNative) {
                        _speed = _speed == -2 ? -4 : -2;
                        widget.state.hpNetSdk.setPlaybackSpeed(_pbSlotId, _speed);
                      } else {
                        _player.slow(0);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: 'Fast forward',
                    icon: const Icon(Icons.fast_forward),
                    onPressed: () {
                      if (_useHpNative) {
                        _speed = _speed == 2 ? 4 : 2;
                        widget.state.hpNetSdk.setPlaybackSpeed(_pbSlotId, _speed);
                      } else {
                        _player.fast(0);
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
                    },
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
                  if (_segments.isNotEmpty) ...[
                    SizedBox(
                      width: 240,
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
                            split: 1,
                            selectedSlot: 0,
                            slotOffset: _pbSlotId,
                            slotLabels: {
                              if (_camera != null)
                                _pbSlotId: '${_camera!.name} (HPNetSDK Playback)',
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
