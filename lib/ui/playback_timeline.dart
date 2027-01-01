import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../models/models.dart';

/// Hik-Connect / NVR style horizontal scrollable Time Ruler for Playback.
/// - Recorded intervals are highlighted in Green (#22C55E).
/// - Unrecorded intervals have NO color fill.
/// - Motion / Human / Vehicle events are marked with crisp icons on the ruler.
class PlaybackTimelineRuler extends StatefulWidget {
  const PlaybackTimelineRuler({
    super.key,
    required this.day,
    required this.currentSeconds,
    required this.minSeconds,
    required this.maxSeconds,
    required this.segments,
    this.events = const [],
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
  final List<AlarmEvent> events;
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
          // Top floating pill: -10s | Current Play Time | +10s + Legend
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 6, left: 12, right: 12),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Row(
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
                              ? const Color(0xFF22C55E).withValues(alpha: 0.7)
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
                                  ? (widget.isPaused ? Colors.amber : const Color(0xFF22C55E))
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
                // Compact legend on the right on wide screens
                Positioned(
                  right: 0,
                  child: LayoutBuilder(
                    builder: (ctx, _) {
                      if (MediaQuery.sizeOf(ctx).width < 720) {
                        return const SizedBox.shrink();
                      }
                      return const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _LegendDot(color: Color(0xFF22C55E), label: 'Recorded'),
                          SizedBox(width: 10),
                          Icon(Icons.directions_walk, size: 13, color: Color(0xFF38BDF8)),
                          SizedBox(width: 3),
                          Text('Human', style: TextStyle(fontSize: 11, color: Colors.white60)),
                          SizedBox(width: 10),
                          Icon(Icons.directions_car, size: 13, color: Color(0xFFF59E0B)),
                          SizedBox(width: 3),
                          Text('Vehicle', style: TextStyle(fontSize: 11, color: Colors.white60)),
                          SizedBox(width: 10),
                          Icon(Icons.sensors, size: 13, color: Color(0xFFFB7185)),
                          SizedBox(width: 3),
                          Text('Motion', style: TextStyle(fontSize: 11, color: Colors.white60)),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          // Horizontal draggable Time Ruler
          SizedBox(
            height: 62,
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
                  events: widget.events,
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

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.white60)),
      ],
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
    required this.events,
  });

  final DateTime day;
  final double centerSeconds;
  final double pixelsPerHour;
  final List<RecordingSegment> segments;
  final List<AlarmEvent> events;

  double _secToX(double sec, double centerX) =>
      centerX + ((sec - centerSeconds) / 3600.0) * pixelsPerHour;

  ({IconData icon, Color color}) _eventVisual(AlarmEvent ev) {
    final text = '${ev.type} ${ev.description}'.toLowerCase();
    if (text.contains('vehicle') ||
        text.contains('car') ||
        text.contains('plate') ||
        text.contains('anpr') ||
        text.contains('truck')) {
      return (icon: Icons.directions_car, color: const Color(0xFFF59E0B));
    }
    if (text.contains('human') ||
        text.contains('person') ||
        text.contains('face') ||
        text.contains('linedetection') ||
        text.contains('fielddetection') ||
        text.contains('intrusion')) {
      return (icon: Icons.directions_walk, color: const Color(0xFF38BDF8));
    }
    return (icon: Icons.sensors, color: const Color(0xFFFB7185));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2.0;
    final barTop = size.height - 10.0;

    // Plain dark ruler background (NO color fill where there is no recording)
    final bgPaint = Paint()..color = const Color(0xFF111622);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    // Subtle hairline separator along bottom track (no fill color for unrecorded areas)
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, barTop), Offset(size.width, barTop), linePaint);

    // Recorded intervals ONLY -> Green screen tint + vibrant Green bar (#22C55E)
    final segTintPaint = Paint()..color = const Color(0xFF22C55E).withValues(alpha: 0.16);
    final segBarPaint = Paint()..color = const Color(0xFF22C55E);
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
        // Green translucent band across recorded interval + solid green bar at bottom
        canvas.drawRect(Rect.fromLTWH(x1, 0, x2 - x1, barTop), segTintPaint);
        canvas.drawRect(Rect.fromLTWH(x1, barTop, x2 - x1, 10), segBarPaint);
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
        Offset(x, isHour ? 13 : 6),
        isHour ? majorTickPaint : minorTickPaint,
      );
      if (isHour) {
        final hh = (m ~/ 60).toString().padLeft(2, '0');
        final tp = TextPainter(
          text: TextSpan(
            text: '$hh:00',
            style: const TextStyle(
              fontSize: 10.5,
              color: Colors.white70,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2.0, 16));
      }
    }

    // Motion / Human / Vehicle icon markers on the timeline
    double lastIconX = -9999;
    final sortedEvents = events.where((e) {
      return !e.time.isBefore(dayStart) && e.time.isBefore(dayEnd);
    }).toList()
      ..sort((a, b) => a.time.compareTo(b.time));

    for (final ev in sortedEvents) {
      final evSec = ev.time.difference(dayStart).inSeconds.toDouble();
      final x = _secToX(evSec, centerX);
      if (x < -16 || x > size.width + 16) continue;
      final vis = _eventVisual(ev);

      // Draw colored motion spike on bottom bar
      canvas.drawRect(
        Rect.fromLTWH(x - 1.5, barTop, 3, 10),
        Paint()..color = vis.color,
      );

      // Avoid overlapping icons within 22px
      if ((x - lastIconX).abs() < 22) continue;
      lastIconX = x;

      // Badge circle + crisp Material icon (Human / Vehicle / Motion)
      final badgeCenter = Offset(x, barTop - 12);
      canvas.drawCircle(
        badgeCenter,
        9.5,
        Paint()..color = const Color(0xFF0E131D).withValues(alpha: 0.9),
      );
      canvas.drawCircle(
        badgeCenter,
        9.5,
        Paint()
          ..color = vis.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      final iconPainter = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(vis.icon.codePoint),
          style: TextStyle(
            fontSize: 12.5,
            fontFamily: vis.icon.fontFamily,
            package: vis.icon.fontPackage,
            color: vis.color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      iconPainter.paint(
        canvas,
        Offset(
          badgeCenter.dx - iconPainter.width / 2.0,
          badgeCenter.dy - iconPainter.height / 2.0,
        ),
      );
    }

    // Center crimson-red playhead needle
    final needlePaint = Paint()
      ..color = const Color(0xFFE53935)
      ..strokeWidth = 2.0;
    canvas.drawLine(Offset(centerX, 0), Offset(centerX, size.height), needlePaint);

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
      old.events != events ||
      old.day != day;
}
