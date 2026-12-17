import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

/// Keep the upstream controller contract for settings, local echoes and seeks.
/// A single native layer handles both the clipped and floating presentations.
class QuestDanmaku {
  QuestDanmaku(this._option) {
    _sendStyle();
  }

  DanmakuOption _option;
  bool _running = true;
  bool _disposed = false;
  final _pending = <Map<String, Object>>[];

  late final controller = DanmakuController<dynamic>(
    addDanmaku: _add,
    updateOption: (option) {
      _option = option;
      _sendStyle();
    },
    getOption: () => _option,
    pause: () => _running = false,
    resume: () => _running = true,
    isRunning: () => _running,
    clear: clear,
    findDanmaku: (_) => const [],
    findSingleDanmaku: (_) => null,
    getViewWidth: () => 864 * QuestTheater.layout.value,
    getViewHeight: () => 864,
    scrollDanmaku: [],
    staticDanmaku: [],
    specialDanmaku: [],
  );

  void _sendStyle() {
    if (_disposed) return;
    unawaited(
      QuestTheater.channel.invokeMethod<void>('bulletStyle', {
        'size': _option.fontSize * 1.8,
        'stroke': _option.strokeWidth * 1.8,
        'weight': _option.fontWeight.clamp(1, 9) * 100,
        'systemFont': _option.fontFamily == null,
        'height': _option.lineHeight,
        'area': _option.area,
        'opacity': _option.opacity,
        'seconds': _option.duration,
        'massive': _option.massiveMode,
        'hideScroll': _option.hideScroll,
        'hideTop': _option.hideTop,
        'hideBottom': _option.hideBottom,
      }),
    );
  }

  void _add(DanmakuContentItem item) {
    if (_disposed || _pending.length >= 96) return;
    if (item.type == DanmakuItemType.scroll && _option.hideScroll ||
        item.type == DanmakuItemType.top && _option.hideTop ||
        item.type == DanmakuItemType.bottom &&
            _option.hideBottom &&
            !item.isColorful) {
      return;
    }
    if (_pending.isEmpty) scheduleMicrotask(_flush);
    _pending.add({
      'text': item.text,
      'color': item.color.toARGB32(),
      'type': item.type.name,
      'self': item.selfSend,
      'chat': item.isColorful,
    });
  }

  void _flush() {
    if (_disposed || _pending.isEmpty) return;
    final entries = _pending.toList(growable: false);
    _pending.clear();
    unawaited(QuestTheater.channel.invokeMethod<void>('bullets', entries));
  }

  void clear() {
    _pending.clear();
    if (!_disposed) unawaited(QuestTheater.channel.invokeMethod<void>('clear'));
  }

  void dispose() {
    _disposed = true;
    _pending.clear();
  }
}
