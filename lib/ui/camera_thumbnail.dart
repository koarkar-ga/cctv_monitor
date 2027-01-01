import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';

/// Compact 16:9 CCTV camera thumbnail widget for Live tree and Playback selector.
/// Displays a cached local snapshot (auto-captured during play), cloud/alarm URL,
/// or a crisp camera preview placeholder with channel badge & online indicator.
class CameraThumbnail extends StatelessWidget {
  const CameraThumbnail({
    super.key,
    required this.camera,
    this.thumbnailSource,
    this.width = 52,
    this.height = 32,
  });

  final Camera camera;
  final String? thumbnailSource;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final src = (thumbnailSource ?? camera.thumbnailUrl).trim();
    Widget media;
    if (src.startsWith('http://') || src.startsWith('https://')) {
      media = Image.network(
        src,
        width: width,
        height: height,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else if (!kIsWeb && src.isNotEmpty && File(src).existsSync()) {
      media = Image.file(
        File(src),
        width: width,
        height: height,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else {
      media = _placeholder();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFF141820),
          border: Border.all(
            color: camera.online
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.08),
          ),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            media,
            // Online status dot (top-right)
            Positioned(
              top: 3,
              right: 3,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: camera.online ? Colors.lightGreenAccent : Colors.grey,
                  boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 2)],
                ),
              ),
            ),
            // Channel number badge (bottom-left)
            Positioned(
              left: 2,
              bottom: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0.5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  'CH${camera.channel.toString().padLeft(2, '0')}',
                  style: const TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E2430), Color(0xFF0E1117)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.videocam_outlined,
          size: height * 0.48,
          color: camera.online ? Colors.white54 : Colors.white24,
        ),
      ),
    );
  }
}
