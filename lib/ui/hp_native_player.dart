import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    this.slotOffset = 0,
    this.onSlotSelected,
  });

  final HpNetSdkService sdk;
  final int channelLayout;
  final int selectedSlot; // relative index 0..(channelLayout - 1)
  final Map<int, String> slotLabels; // keyed by global slotId (slotOffset + i)
  final int slotOffset;
  final ValueChanged<int>? onSlotSelected;

  @override
  State<HpNativeVideoGrid> createState() => _HpNativeVideoGridState();
}

class _HpNativeVideoGridState extends State<HpNativeVideoGrid> {
  final Map<int, GlobalKey> _cellKeys = {};

  GlobalKey _keyFor(int slotId) => _cellKeys.putIfAbsent(slotId, GlobalKey.new);

  (int cols, int rows) get _gridDims => switch (widget.channelLayout) {
        1 => (1, 1),
        4 => (2, 2),
        9 => (3, 3),
        16 => (4, 4),
        25 => (5, 5),
        32 => (8, 4),
        _ => (2, 2),
      };

  @override
  void dispose() {
    if (!kIsWeb && Platform.isWindows) {
      widget.sdk.hideAllSlots();
    }
    super.dispose();
  }

  void _syncWindowsRects() {
    if (kIsWeb || !Platform.isWindows || !mounted) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final count = widget.channelLayout.clamp(1, 32);
    final maxSlots = widget.slotOffset == 0 ? 32 : 1;
    for (var i = 0; i < maxSlots; i++) {
      final slotId = widget.slotOffset + i;
      if (i >= count) {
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
      final headerHeight = count >= 16 ? 18.0 : 24.0;
      widget.sdk.updateSlotRect(
        slotId: slotId,
        x: topLeft.dx * dpr,
        y: (topLeft.dy + headerHeight) * dpr,
        width: box.size.width * dpr,
        height: (box.size.height - headerHeight).clamp(1.0, double.infinity) * dpr,
        visible: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.channelLayout.clamp(1, 32);
    final (cols, rows) = _gridDims;
    final headerHeight = count >= 16 ? 18.0 : 24.0;

    if (!kIsWeb && Platform.isWindows) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindowsRects());
    }
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(3),
      child: LayoutBuilder(
        builder: (_, constraints) {
          if (!kIsWeb && Platform.isWindows) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindowsRects());
          }
          final cellW = (constraints.maxWidth - (cols - 1) * 3) / cols;
          final cellH = (constraints.maxHeight - (rows - 1) * 3) / rows;
          final ratio = cellH > 0 ? (cellW / cellH).clamp(0.4, 4.0) : 16 / 9;

          return GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 3,
              mainAxisSpacing: 3,
              childAspectRatio: ratio,
            ),
            itemCount: count,
            itemBuilder: (_, i) {
              final slotId = widget.slotOffset + i;
              final selected = widget.selectedSlot == i;
              final label = widget.slotLabels[slotId] ?? 'Win #${i + 1}';
              return GestureDetector(
                onTap: () => widget.onSlotSelected?.call(i),
                child: Container(
                  key: _keyFor(slotId),
                  decoration: BoxDecoration(
                    color: const Color(0xFF101318),
                    border: Border.all(
                      color: selected ? const Color(0xFFD32F2F) : Colors.white24,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    children: [
                      Container(
                        height: headerHeight,
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        color: selected ? const Color(0xFFD32F2F) : Colors.black87,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: count >= 16 ? 10 : 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Expanded(
                        child: !kIsWeb && Platform.isAndroid
                            ? AndroidView(
                                key: ValueKey('hp-surface-$slotId'),
                                viewType: 'hik_tpp/hp_surface_view',
                                creationParams: {'slotId': slotId},
                                creationParamsCodec: const StandardMessageCodec(),
                              )
                            : Center(
                                child: Text(
                                  count >= 16 ? '#${i + 1}' : 'HPNetSDK Surface #${i + 1}',
                                  style: const TextStyle(fontSize: 10, color: Colors.white30),
                                ),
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
}
