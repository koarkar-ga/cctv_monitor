import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/app_state.dart';

/// Monthly Calendar Dialog for Playback that marks every date containing
/// recorded footage with a crisp Green Checkmark (`✓`).
Future<DateTime?> showPlaybackCalendarDialog({
  required BuildContext context,
  required AppState state,
  required Camera? camera,
  required DateTime initialDate,
}) async {
  await state.hpNetSdk.hideAllSlots();
  if (!context.mounted) return null;

  return showDialog<DateTime>(
    context: context,
    builder: (ctx) => _PlaybackCalendarDialog(
      state: state,
      camera: camera,
      initialDate: initialDate,
    ),
  );
}

class _PlaybackCalendarDialog extends StatefulWidget {
  const _PlaybackCalendarDialog({
    required this.state,
    required this.camera,
    required this.initialDate,
  });

  final AppState state;
  final Camera? camera;
  final DateTime initialDate;

  @override
  State<_PlaybackCalendarDialog> createState() => _PlaybackCalendarDialogState();
}

class _PlaybackCalendarDialogState extends State<_PlaybackCalendarDialog> {
  late DateTime _viewMonth = DateTime(widget.initialDate.year, widget.initialDate.month, 1);
  bool _loading = false;
  Set<int> _recordedDays = {};
  String? _note;

  @override
  void initState() {
    super.initState();
    _loadMonthRecordings();
  }

  Future<void> _loadMonthRecordings() async {
    final cam = widget.camera;
    if (cam == null) {
      setState(() {
        _recordedDays = {};
        _note = 'Select a camera first to highlight recorded dates';
      });
      return;
    }
    setState(() {
      _loading = true;
      _recordedDays = {};
      _note = 'Checking recorded dates…';
    });
    try {
      final monthStart = DateTime(_viewMonth.year, _viewMonth.month, 1, 0, 0, 0);
      final nextMonth = DateTime(_viewMonth.year, _viewMonth.month + 1, 1);
      final now = DateTime.now();
      final monthEnd = nextMonth.isAfter(now)
          ? now
          : nextMonth.subtract(const Duration(seconds: 1));
      if (monthStart.isAfter(now)) {
        if (mounted) {
          setState(() {
            _loading = false;
            _recordedDays = {};
            _note = 'Future month';
          });
        }
        return;
      }

      final segs = await widget.state
          .searchRecordings(cam, monthStart, monthEnd)
          .timeout(const Duration(seconds: 18));
      final days = <int>{};
      for (final seg in segs) {
        var cur = DateTime(seg.startTime.year, seg.startTime.month, seg.startTime.day);
        final endDay = DateTime(seg.endTime.year, seg.endTime.month, seg.endTime.day);
        while (!cur.isAfter(endDay)) {
          if (cur.year == _viewMonth.year && cur.month == _viewMonth.month) {
            days.add(cur.day);
          }
          cur = cur.add(const Duration(days: 1));
        }
      }
      if (mounted) {
        setState(() {
          _recordedDays = days;
          _loading = false;
          _note = '${days.length} day(s) with recordings in ${DateFormat('MMMM yyyy').format(_viewMonth)}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _note = 'Could not scan month ($e)';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final year = _viewMonth.year;
    final month = _viewMonth.month;
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    final firstWeekday = DateTime(year, month, 1).weekday % 7; // Sun = 0
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.calendar_month, color: Color(0xFF22C55E)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Playback Calendar', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                if (widget.camera != null)
                  Text(
                    widget.camera!.name,
                    style: const TextStyle(fontSize: 11.5, color: Colors.white60),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Previous month',
            icon: const Icon(Icons.chevron_left),
            onPressed: () {
              setState(() => _viewMonth = DateTime(year, month - 1, 1));
              _loadMonthRecordings();
            },
          ),
          Text(
            DateFormat('MMM yyyy').format(_viewMonth),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          IconButton(
            tooltip: 'Next month',
            icon: const Icon(Icons.chevron_right),
            onPressed: DateTime(year, month + 1, 1).isAfter(today)
                ? null
                : () {
                    setState(() => _viewMonth = DateTime(year, month + 1, 1));
                    _loadMonthRecordings();
                  },
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            const SizedBox(height: 8),
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Text('Sun', style: TextStyle(fontSize: 11, color: Colors.white54)),
                Text('Mon', style: TextStyle(fontSize: 11, color: Colors.white54)),
                Text('Tue', style: TextStyle(fontSize: 11, color: Colors.white54)),
                Text('Wed', style: TextStyle(fontSize: 11, color: Colors.white54)),
                Text('Thu', style: TextStyle(fontSize: 11, color: Colors.white54)),
                Text('Fri', style: TextStyle(fontSize: 11, color: Colors.white54)),
                Text('Sat', style: TextStyle(fontSize: 11, color: Colors.white54)),
              ],
            ),
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                childAspectRatio: 1.05,
              ),
              itemCount: firstWeekday + daysInMonth,
              itemBuilder: (_, idx) {
                if (idx < firstWeekday) return const SizedBox.shrink();
                final dayNum = idx - firstWeekday + 1;
                final date = DateTime(year, month, dayNum);
                final isFuture = date.isAfter(today);
                final isSelected = date.year == widget.initialDate.year &&
                    date.month == widget.initialDate.month &&
                    date.day == widget.initialDate.day;
                final hasRec = _recordedDays.contains(dayNum);

                return Material(
                  color: isSelected
                      ? const Color(0xFFE53935).withValues(alpha: 0.25)
                      : (hasRec
                          ? const Color(0xFF22C55E).withValues(alpha: 0.14)
                          : const Color(0xFF141923)),
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: isFuture ? null : () => Navigator.pop(context, date),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFFE53935)
                              : (hasRec
                                  ? const Color(0xFF22C55E).withValues(alpha: 0.65)
                                  : Colors.white.withValues(alpha: 0.08)),
                        ),
                      ),
                      child: Stack(
                        children: [
                          Center(
                            child: Text(
                              '$dayNum',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected || hasRec ? FontWeight.w700 : FontWeight.w400,
                                color: isFuture ? Colors.white24 : Colors.white,
                              ),
                            ),
                          ),
                          if (hasRec)
                            const Positioned(
                              right: 3,
                              bottom: 2,
                              child: Icon(
                                Icons.check_circle,
                                size: 13,
                                color: Color(0xFF22C55E),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.check_circle, size: 14, color: Color(0xFF22C55E)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _note ?? 'Green checkmark = Recordings available',
                    style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
