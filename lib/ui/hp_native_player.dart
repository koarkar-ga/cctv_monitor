import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/hp_netsdk_service.dart';

/// Native HPNetSDK video grid for Windows (Win32 child HWND) and Android (SurfaceView PlatformView).
class HpNativeVideoGrid extends StatefulWidget {
  const HpNativeVideoGrid({
    super.key,
    required this.sdk,
    required this.split,
    required this.selectedSlot,
    required this.slotLabels,
    this.slotOffset = 0,
    this.onSlotSelected,
  });

  final HpNetSdkService sdk;
  final int split; // 1 => 1x1, 2 => 2x2, 3 => 3x3
  final int selectedSlot; // relative index 0..(split*split - 1)
  final Map<int, String> slotLabels; // keyed by global slotId (slotOffset + i)
  final int slotOffset;
  final ValueChanged<int>? onSlotSelected;

  @override
  State<HpNativeVideoGrid> createState() => _HpNativeVideoGridState();
}

class _HpNativeVideoGridState extends State<HpNativeVideoGrid> {
  final Map<int, GlobalKey> _cellKeys = {};

  GlobalKey _keyFor(int slotId) => _cellKeys.putIfAbsent(slotId, GlobalKey.new);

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
    final count = widget.split * widget.split;
    for (var i = 0; i < 9; i++) {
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
      // Leave 24px header bar above the child HWND so Flutter label/selection remains visible
      const headerHeight = 24.0;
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
    final count = widget.split * widget.split;
    if (!kIsWeb && Platform.isWindows) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindowsRects());
    }
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (_, constraints) {
          if (!kIsWeb && Platform.isWindows) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindowsRects());
          }
          return GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: widget.split,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
              childAspectRatio: constraints.maxHeight > 0
                  ? (constraints.maxWidth / widget.split) /
                      (constraints.maxHeight / widget.split)
                  : 16 / 9,
            ),
            itemCount: count,
            itemBuilder: (_, i) {
              final slotId = widget.slotOffset + i;
              final selected = widget.selectedSlot == i;
              final label = widget.slotLabels[slotId] ?? 'Window #${i + 1} (HPNetSDK)';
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
                        height: 24,
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        color: selected ? const Color(0xFFD32F2F) : Colors.black87,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Colors.white),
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
                            : const Center(
                                child: Text(
                                  'HPNetSDK Native Video Surface',
                                  style: TextStyle(fontSize: 11, color: Colors.white38),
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
