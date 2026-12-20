import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Each engine has its own image cache. Only the main engine owns the disk
/// cache and the proxy. Share a file path, never a decoded frame or RGBA bytes.
class QuestWindowImage extends ImageProvider<QuestWindowImage> {
  const QuestWindowImage(this.url);
  final String url;
  static Future<String?> Function(String)? resolvePath;

  @override
  Future<QuestWindowImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    QuestWindowImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(codec: key._load(decode), scale: 1);
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final path = await resolvePath?.call(url);
      if (path == null) throw StateError('Window image unavailable');
      return await decode(await ui.ImmutableBuffer.fromFilePath(path));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is QuestWindowImage && other.url == url;
  @override
  int get hashCode => url.hashCode;
}
