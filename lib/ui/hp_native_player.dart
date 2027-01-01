import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/hp_netsdk_service.dart';

/// Native HPNetSDK video grid for Windows (Win32 child HWND) and Android (SurfaceView PlatformView).
/// Supports up to 32 channels (1, 4, 9, 16, 25, 32).
class HpNativeVideoGrid extends StatefulWidget {
  const HpNativeVideoGrid({
    super.key,
    required this.sdk,
    required this.channelLayout, // 1, 4, 9, 16, 25, 32
    required this.selectedSlot,
    required this.slotLabels,
    this.slotCameras = const {},
    this.playingSlots = const {},
    this.thumbnailProvider,
    this.onPlaySlot,
    this.fullscreenSlot,
    this.onSlotDoubleTap,
    this.slotOffset = 0,
    this.onSlotSelected,
  });

  final HpNetSdkService sdk;
  final int channelLayout;
  final int selectedSlot; // relative index 0..(channelLayout - 1)
  final Map<int, String> slotLabels; // keyed by global slotId (slotOffset + i)
  final Map<int, Camera> slotCameras; // keyed by global slotId
  final Set<int> playingSlots; // global slotIds actively streaming
  final String? Function(Camera cam)? thumbnailProvider;
  final void Function(int relativeSlot, Camera cam)? onPlaySlot;
  final int? fullscreenSlot; // relative slot index when expanded to fullscreen
  final ValueChanged<int>? onSlotDoubleTap;
  final int slotOffset;
  final ValueChanged<int>? onSlotSelected;

  @override
  State<HpNativeVideoGrid> createState() => _HpNativeVideoGridState();
}

class _HpNativeVideoGridState extends State<HpNativeVideoGrid> {
  final Map<int, GlobalKey> _cellKeys = {};
  final Map<int, (int, int, int, int, bool, bool)> _lastSentRects = {};

  GlobalKey _keyFor(int slotId) => _cellKeys.putIfAbsent(slotId, GlobalKey.new);

  (int cols, int rows) get _gridDims {
    if (widget.fullscreenSlot != null) return (1, 1);
    return switch (widget.channelLayout) {
      1 => (1, 1),
      4 => (2, 2),
      _ => (3, 3),
    };
  }

  @override
  void dispose() {
    _lastSentRects.clear();
    if (!kIsWeb && Platform.isWindows) {
      widget.sdk.hideAllSlots();
    }
    super.dispose();
  }

  void _syncWindowsRects() {
    if (kIsWeb || !Platform.isWindows || !mounted) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final count = widget.channelLayout.clamp(1, 9);
    final maxSlots = widget.slotOffset == 0 ? 9 : 1;
    final fs = widget.fullscreenSlot;
    for (var i = 0; i < maxSlots; i++) {
      final slotId = widget.slotOffset + i;
      final isPlaying = widget.playingSlots.contains(slotId);
      final isVisibleInLayout = fs != null ? (i == fs) : (i < count);
      if (!isVisibleInLayout) {
        final hidden = (0, 0, 0, 0, false, isPlaying);
        if (_lastSentRects[slotId] == hidden) continue;
        _lastSentRects[slotId] = hidden;
        widget.sdk.updateSlotRect(
          slotId: slotId,
          x: 0,
          y: 0,
          width: 0,
          height: 0,
          visible: false,
        );
        continue;
      }
      final ctx = _cellKeys[slotId]?.currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final topLeft = box.localToGlobal(Offset.zero);
      const headerHeight = 28.0;
      final rx = (topLeft.dx * dpr).round();
      final ry = ((topLeft.dy + headerHeight) * dpr).round();
      final rw = (box.size.width * dpr).round();
      final rh = ((box.size.height - headerHeight).clamp(1.0, double.infinity) * dpr).round();
      final next = (rx, ry, rw, rh, true, isPlaying);
      if (_lastSentRects[slotId] == next) continue;
      _lastSentRects[slotId] = next;
      widget.sdk.updateSlotRect(
        slotId: slotId,
        x: rx.toDouble(),
        y: ry.toDouble(),
        width: rw.toDouble(),
        height: rh.toDouble(),
        visible: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fs = widget.fullscreenSlot;
    final count = widget.channelLayout.clamp(1, 9);
    final visibleIndices = fs != null ? [fs] : List<int>.generate(count, (i) => i);
    final (cols, rows) = _gridDims;
    const headerHeight = 28.0;

    if (!kIsWeb && Platform.isWindows) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindowsRects());
    }
    return Container(
      color: const Color(0xFF080A0F),
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (_, constraints) {
          if (!kIsWeb && Platform.isWindows) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindowsRects());
          }
          final cellW = (constraints.maxWidth - (cols - 1) * 4) / cols;
          final cellH = (constraints.maxHeight - (rows - 1) * 4) / rows;
          final ratio = cellH > 0 ? (cellW / cellH).clamp(0.4, 4.0) : 16 / 9;

          return GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
              childAspectRatio: ratio,
            ),
            itemCount: visibleIndices.length,
            itemBuilder: (_, idx) {
              final i = visibleIndices[idx];
              final slotId = widget.slotOffset + i;
              final selected = widget.selectedSlot == i;
              final isPlaying = widget.playingSlots.contains(slotId);
              final label = widget.slotLabels[slotId] ?? 'Window #${i + 1}';
              final isFs = fs == i;
              return GestureDetector(
                onTap: () => widget.onSlotSelected?.call(i),
                onDoubleTap: () => widget.onSlotDoubleTap?.call(i),
                child: Container(
                  key: _keyFor(slotId),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E121A),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: selected
                          ? const Color(0xFFE53935)
                          : Colors.white.withValues(alpha: 0.10),
                      width: selected ? 1.8 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      Container(
                        height: headerHeight,
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: selected
                              ? const Color(0xFFB71C1C).withValues(alpha: 0.92)
                              : const Color(0xFF141923),
                          border: Border(
                            bottom: BorderSide(
                              color: Colors.white.withValues(alpha: 0.06),
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isPlaying ? Colors.lightGreenAccent : Colors.white24,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                label,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (widget.onSlotDoubleTap != null)
                              InkWell(
                                borderRadius: BorderRadius.circular(4),
                                onTap: () => widget.onSlotDoubleTap?.call(i),
                                child: Padding(
                                  padding: const EdgeInsets.all(2),
                                  child: Icon(
                                    isFs ? Icons.fullscreen_exit : Icons.fullscreen,
                                    size: 16,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: !kIsWeb && Platform.isAndroid
                            ? Stack(
                                fit: StackFit.expand,
                                children: [
                                  AndroidView(
                                    key: ValueKey('hp-surface-$slotId'),
                                    viewType: 'hik_tpp/hp_surface_view',
                                    creationParams: {'slotId': slotId},
                                    creationParamsCodec: const StandardMessageCodec(),
                                  ),
                                  if (!isPlaying)
                                    _buildSlotPlaceholder(
                                      relativeSlot: i,
                                      camera: widget.slotCameras[slotId],
                                      isPlaying: false,
                                      compact: count >= 9 && !isFs,
                                    ),
                                ],
                              )
                            : _buildSlotPlaceholder(
                                relativeSlot: i,
                                camera: widget.slotCameras[slotId],
                                isPlaying: isPlaying,
                                compact: count >= 9 && !isFs,
                              ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildSlotPlaceholder({
    required int relativeSlot,
    required Camera? camera,
    required bool isPlaying,
    required bool compact,
  }) {
    // When actively playing on Windows, keep a static black surface behind the native HWND
    // (no 60fps spinner animation that would cause FlutterView repaints/flicker).
    if (isPlaying) {
      return const ColoredBox(color: Color(0xFF0A0C10));
    }
    if (camera == null) {
      return Container(
        color: const Color(0xFF0A0C10),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: EdgeInsets.all(compact ? 10 : 14),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.05),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: Icon(
                Icons.videocam_outlined,
                size: compact ? 22 : 32,
                color: Colors.white38,
              ),
            ),
            SizedBox(height: compact ? 6 : 10),
            Text(
              'Select Camera',
              style: TextStyle(
                fontSize: compact ? 11 : 12.5,
                color: Colors.white38,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    final thumbSrc = (widget.thumbnailProvider?.call(camera) ?? camera.thumbnailUrl).trim();
    Widget? bgImage;
    if (thumbSrc.startsWith('http://') || thumbSrc.startsWith('https://')) {
      bgImage = Image.network(
        thumbSrc,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (!kIsWeb && thumbSrc.isNotEmpty && File(thumbSrc).existsSync()) {
      bgImage = Image.file(
        File(thumbSrc),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }

    return Container(
      color: const Color(0xFF0A0C10),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (bgImage != null)
            Opacity(
              opacity: isPlaying ? 0.35 : 0.6,
              child: bgImage,
            ),
          Container(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  Colors.black.withValues(alpha: 0.2),
                  Colors.black.withValues(alpha: 0.72),
                ],
              ),
            ),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isPlaying)
                  SizedBox(
                    width: compact ? 22 : 28,
                    height: compact ? 22 : 28,
                    child: const CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Color(0xFFD32F2F),
                    ),
                  )
                else
                  Material(
                    color: const Color(0xFFD32F2F).withValues(alpha: 0.9),
                    shape: const CircleBorder(),
                    elevation: 4,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => widget.onPlaySlot?.call(relativeSlot, camera),
                      child: Padding(
                        padding: EdgeInsets.all(compact ? 8 : 12),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: compact ? 24 : 34,
                        ),
                      ),
                    ),
                  ),
                SizedBox(height: compact ? 5 : 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '${camera.name} · Ch ${camera.channel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 10.5 : 12,
                      color: Colors.white70,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
