import 'package:flutter/material.dart';

/// The panel texture has a fixed resolution. Lay out the entire page at the
/// physical aspect first, so the compositor's scale restores square pixels.
class QuestWindow extends StatelessWidget {
  const QuestWindow({
    super.key,
    required this.aspectRatio,
    this.feather,
    this.contentScale = 1.0,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    required this.child,
  });

  final ValueNotifier<double>? feather;
  final double aspectRatio;
  final double contentScale;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = (480 * aspectRatio).clamp(360.0, 1440.0);
    final size = Size(width, width / aspectRatio) / contentScale;
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(size: size),
            child: ClipRRect(
              borderRadius: borderRadius,
              child: CustomPaint(
                foregroundPainter: feather == null
                    ? null
                    : _EdgeFade(feather!, borderRadius),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Fade the composited player at the transparent window boundary. Only the
// narrow perimeter is drawn, leaving the video and input geometry intact.
class _EdgeFade extends CustomPainter {
  _EdgeFade(this.percent, this.radius) : super(repaint: percent);

  final ValueNotifier<double> percent;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (percent.value <= 0 || radius == BorderRadius.zero) return;
    final edge = radius.toRRect(Offset.zero & size);
    final width = size.shortestSide * percent.value / 100;
    final paint = Paint()..blendMode = BlendMode.dstOut;
    // Nested rounded rings give the same falloff on straight edges and corners.
    // Each pass removes a fraction of the remaining opacity.
    const steps = 16;
    for (int i = steps; i > 0; i--) {
      paint.color = Color.fromARGB((255 / i).round(), 0, 0, 0);
      canvas.drawDRRect(
        edge.inflate(1),
        edge.deflate(width * i / steps),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_EdgeFade old) =>
      percent != old.percent || radius != old.radius;
}
