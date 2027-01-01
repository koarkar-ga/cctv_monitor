import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../models/models.dart';

/// Hik-Connect / NVR style horizontal scrollable Time Ruler for Playback.
/// Displays:
/// - Center Current Playing Date & Time pill (`yyyy/MM/dd HH:mm:ss`)
/// - `-10s` and `+10s` quick skip buttons
/// - Draggable time ruler with hour/15-min ticks, blue recording bars, and center red needle.
class PlaybackTimelineRuler extends StatefulWidget {
  const PlaybackTimelineRuler({
    super.key,
    required this.day,
    required this.currentSeconds,
    required this.minSeconds,
    required this.maxSeconds,
    required this.segments,
    required this.isPlaying,
    required this.isPaused,
    required this.onChanged,
    required this.onSeekEnd,
    required this.onSkipSeconds,
  });

  final DateTime day;
  final double currentSeconds;
  final double minSeconds;
  final double maxSeconds;
  final List<RecordingSegment> segments;
  final bool isPlaying;
  final bool isPaused;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onSeekEnd;
  final ValueChanged<int> onSkipSeconds;

  @override
  State<PlaybackTimelineRuler> createState() => _PlaybackTimelineRulerState();
}

class _PlaybackTimelineRulerState extends State<PlaybackTimelineRuler> {
  static const double _pixelsPerHour = 132.0; // 2.2 px per minute
  double? _dragSeconds;

  double get _displaySeconds =>
      (_dragSeconds ?? widget.currentSeconds).clamp(widget.minSeconds, widget.maxSeconds);

  DateTime _toDateTime(double sec) {
    final s = sec.round().clamp(0, 86399);
    return DateTime(
      widget.day.year,
      widget.day.month,
      widget.day.day,
      s ~/ 3600,
      (s % 3600) ~/ 60,
      s % 60,
    );
  }

  @override
  Widget build(BuildContext context) {
    final sec = _displaySeconds;
    final dt = _toDateTime(sec);
    final timeStr = DateFormat('yyyy/MM/dd HH:mm:ss').format(dt);

    return Container(
      color: const Color(0xFF0E131D),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Top floating pill: -10s | Current Play Time | +10s
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 6, left: 12, right: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _SkipButton(
                  icon: Icons.replay_10,
                  tooltip: 'Rewind 10s',
                  onTap: () => widget.onSkipSeconds(-10),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A2232),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: widget.isPlaying && !widget.isPaused
                          ? const Color(0xFF1E88E5).withValues(alpha: 0.65)
                          : Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.isPlaying
                              ? (widget.isPaused ? Colors.amber : Colors.lightGreenAccent)
                              : Colors.white30,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        timeStr,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          letterSpacing: 0.4,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _SkipButton(
                  icon: Icons.forward_10,
                  tooltip: 'Forward 10s',
                  onTap: () => widget.onSkipSeconds(10),
                ),
              ],
            ),
          ),
          // Horizontal draggable Time Ruler
          SizedBox(
            height: 56,
            width: double.infinity,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) {
                setState(() => _dragSeconds = widget.currentSeconds);
              },
              onHorizontalDragUpdate: (details) {
                final deltaSec = -(details.delta.dx / _pixelsPerHour) * 3600.0;
                final next = ((_dragSeconds ?? widget.currentSeconds) + deltaSec)
                    .clamp(widget.minSeconds, widget.maxSeconds);
                setState(() => _dragSeconds = next);
                widget.onChanged(next);
              },
              onHorizontalDragEnd: (_) {
                final target = _dragSeconds;
                setState(() => _dragSeconds = null);
                if (target != null) {
                  widget.onSeekEnd(target);
                }
              },
              child: CustomPaint(
                painter: _RulerPainter(
                  day: widget.day,
                  centerSeconds: sec,
                  pixelsPerHour: _pixelsPerHour,
                  segments: widget.segments,
                ),
                size: Size.infinite,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0xFF1A2232),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            child: Icon(icon, size: 19, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.day,
    required this.centerSeconds,
    required this.pixelsPerHour,
    required this.segments,
  });

  final DateTime day;
  final double centerSeconds;
  final double pixelsPerHour;
  final List<RecordingSegment> segments;

  double _secToX(double sec, double centerX) =>
      centerX + ((sec - centerSeconds) / 3600.0) * pixelsPerHour;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2.0;
    final barTop = size.height - 10.0;

    // Background
    final bgPaint = Paint()..color = const Color(0xFF141B27);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    // Base track along bottom
    final trackPaint = Paint()..color = const Color(0xFF222C3D);
    canvas.drawRect(Rect.fromLTWH(0, barTop, size.width, 10), trackPaint);

    // Recording segments in blue (#1E88E5)
    final segPaint = Paint()..color = const Color(0xFF1E88E5);
    final dayStart = DateTime(day.year, day.month, day.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    for (final seg in segments) {
      if (seg.endTime.isBefore(dayStart) || seg.startTime.isAfter(dayEnd)) continue;
      final sSec = seg.startTime.isBefore(dayStart)
          ? 0.0
          : seg.startTime.difference(dayStart).inSeconds.toDouble();
      final eSec = seg.endTime.isAfter(dayEnd)
          ? 86400.0
          : seg.endTime.difference(dayStart).inSeconds.toDouble();
      final x1 = _secToX(sSec, centerX).clamp(0.0, size.width);
      final x2 = _secToX(eSec, centerX).clamp(0.0, size.width);
      if (x2 > x1) {
        canvas.drawRect(Rect.fromLTWH(x1, barTop, x2 - x1, 10), segPaint);
      }
    }

    // Hour & 15-minute tick marks
    final majorTickPaint = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1.2;
    final minorTickPaint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1.0;

    final visibleHalfSec = ((size.width / 2.0) / pixelsPerHour) * 3600.0;
    final startMin = (((centerSeconds - visibleHalfSec) / 900.0).floor() * 15).clamp(0, 1440);
    final endMin = (((centerSeconds + visibleHalfSec) / 900.0).ceil() * 15).clamp(0, 1440);

    for (var m = startMin; m <= endMin; m += 15) {
      final sec = m * 60.0;
      final x = _secToX(sec, centerX);
      if (x < -20 || x > size.width + 20) continue;
      final isHour = m % 60 == 0;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, isHour ? 14 : 7),
        isHour ? majorTickPaint : minorTickPaint,
      );
      if (isHour) {
        final hh = (m ~/ 60).toString().padLeft(2, '0');
        final tp = TextPainter(
          text: TextSpan(
            text: '$hh:00',
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white70,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2.0, 18));
      }
    }

    // Center crimson-red playhead needle
    final needlePaint = Paint()
      ..color = const Color(0xFFE53935)
      ..strokeWidth = 2.0;
    canvas.drawLine(Offset(centerX, 0), Offset(centerX, size.height), needlePaint);

    // Small red triangle at top of center needle
    final tri = Path()
      ..moveTo(centerX - 5, 0)
      ..lineTo(centerX + 5, 0)
      ..lineTo(centerX, 6)
      ..close();
    canvas.drawPath(tri, Paint()..color = const Color(0xFFE53935));
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) =>
      old.centerSeconds != centerSeconds ||
      old.segments != segments ||
      old.day != day;
}
