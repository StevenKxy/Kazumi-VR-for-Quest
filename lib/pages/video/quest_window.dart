import 'package:flutter/material.dart';

/// The panel texture has a fixed resolution. Lay out the entire page at the
/// physical aspect first, so the compositor's scale restores square pixels.
class QuestWindow extends StatelessWidget {
  const QuestWindow({
    super.key,
    required this.aspectRatio,
    this.contentScale = 1.0,
    required this.child,
  });

  final double aspectRatio;
  final double contentScale;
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
              borderRadius: BorderRadius.circular(20),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
