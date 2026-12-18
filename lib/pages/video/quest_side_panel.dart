import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/pages/video/quest_window.dart';

enum QuestPanelKind {
  episodes,
  info,
  danmaku,
  resolution,
  source,
  videoDetails,
  ambient,
}

/// Keep each page and its Navigator alive until its own close button or B.
class QuestPanelGroup extends StatefulWidget {
  const QuestPanelGroup({super.key});

  @override
  State<QuestPanelGroup> createState() => QuestPanelGroupState();
}

class QuestPanelGroupState extends State<QuestPanelGroup> {
  final _windows = <QuestPanelKind, QuestSidePanel>{};

  void open(
    QuestPanelKind kind,
    Widget Function(VoidCallback close) createPage,
  ) {
    if (_windows.containsKey(kind)) return;
    late final QuestSidePanel panel;
    void close() {
      if (!mounted || _windows[kind] != panel) return;
      setState(() => _windows.remove(kind));
    }

    final page = createPage(close);
    panel = QuestSidePanel(
      key: UniqueKey(),
      onClose: close,
      builder: (_) => page,
    );
    setState(() => _windows[kind] = panel);
  }

  @override
  Widget build(BuildContext context) =>
      Positioned.fill(child: Stack(children: _windows.values.toList()));
}

/// Keep the original tabs, their navigator and the playback route in one
/// Flutter engine. Only the panel's pixels and local pointer events cross XR.
class QuestSidePanel extends StatefulWidget {
  const QuestSidePanel({
    super.key,
    required this.builder,
    required this.onClose,
  });

  static bool contains(BuildContext context) =>
      context.findAncestorWidgetOfExactType<QuestSidePanel>() != null;

  final WidgetBuilder builder;
  final VoidCallback onClose;

  @override
  State<QuestSidePanel> createState() => _QuestSidePanelState();
}

class _QuestSidePanelState extends State<QuestSidePanel> {
  static const _channel = MethodChannel('com.kazumi.vr/side');
  static const _size = Size(360, 480);
  static final _windows = <int, _QuestSidePanelState>{};
  static int _nextId = 0;
  static int _nextPointer = 0;

  static Future<void> _dispatch(MethodCall call) async {
    final args = call.arguments;
    final id = args is List ? args.first : args;
    await _windows[id]?._input(call);
  }

  final _id = ++_nextId;
  late final _frames = BasicMessageChannel<ByteData>(
    'com.kazumi.vr/side/frame/$_id',
    const BinaryCodec(),
  );
  late final Future<void> _opened;
  final _key = GlobalKey();
  final _navigator = GlobalKey<NavigatorState>();
  double _aspectRatio = 0.75;
  int _inFlight = 0;
  int _sequence = 0;
  int _submitted = 0;
  bool _scheduled = false;
  bool _dirty = false;
  BoxHitTestResult? _hit;
  Offset _position = Offset.zero;
  int _pointer = 0;

  RenderRepaintBoundary? get _boundary =>
      _key.currentContext?.findRenderObject() as RenderRepaintBoundary?;

  @override
  void initState() {
    super.initState();
    if (_windows.isEmpty) _channel.setMethodCallHandler(_dispatch);
    _windows[_id] = this;
    _opened = _channel.invokeMethod<void>('open', _id);
  }

  // A retained panel costs nothing while the video behind it keeps playing.
  // Coalesce paints while a readback or platform transfer is in progress.
  void _scheduleCapture() {
    if (!mounted) return;
    _dirty = true;
    if (_scheduled || _inFlight >= 2) return;
    _scheduled = true;
    scheduleMicrotask(_capture);
  }

  // Enqueue rasterization and readback together. At most two frames can
  // be live, including the single platform send. Drop stale completions.
  Future<void> _transfer = Future<void>.value();

  Future<void> _capture() async {
    _scheduled = false;
    _dirty = false;
    _inFlight++;
    final sequence = ++_sequence;
    try {
      final boundary = _boundary;
      if (!mounted || boundary == null || !boundary.attached) return;
      final image = boundary.toImageSync(pixelRatio: 2.0);
      final ByteData? pixels;
      try {
        pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
      await _opened;
      if (!mounted || pixels == null) return;
      await _transfer;
      if (!mounted || sequence <= _submitted) return;
      _submitted = sequence;
      _transfer = _frames.send(pixels).then<void>((_) {});
      await _transfer;
    } finally {
      _inFlight--;
      if (_dirty) _scheduleCapture();
    }
  }

  Future<void> _input(MethodCall call) async {
    if (call.method == 'layout' && mounted) {
      setState(() => _aspectRatio = (call.arguments as List)[1] as double);
      return;
    }
    if (call.method == 'dismiss') {
      widget.onClose();
      return;
    }
    if (call.method == 'back' && call.arguments == _id) {
      final handled = await _navigator.currentState?.maybePop() ?? false;
      if (mounted && !handled) widget.onClose();
      return;
    }
    if (!mounted || call.method != 'pointer') return;
    final args = call.arguments as List;
    if (args[0] != _id) return;
    final action = args[1] as int;
    final boundary = _boundary;
    if (boundary == null || !boundary.attached || !boundary.hasSize) {
      _cancel();
      return;
    }
    // The texture is local to the panel. Sliders also use globalToLocal,
    // so the event and the hit test must include the main window's transform.
    final local = Offset(args[2] * _size.width, args[3] * _size.height);
    final position = boundary.localToGlobal(local);
    final time = Duration(milliseconds: args[4] as int);
    final binding = GestureBinding.instance;
    if (action == 0) {
      _cancel();
      final result = BoxHitTestResult();
      final hit = result.addWithPaintTransform(
        transform: boundary.getTransformTo(null),
        position: position,
        hitTest: (result, point) => boundary.hitTest(result, position: point),
      );
      if (!hit) return;
      result.add(HitTestEntry(binding));
      _hit = result;
      _pointer = --_nextPointer;
      binding.dispatchEvent(
        PointerDownEvent(
          timeStamp: time,
          pointer: _pointer,
          position: position,
          buttons: kPrimaryButton,
        ),
        result,
      );
    } else if (_hit != null) {
      if (action == 2) {
        binding.dispatchEvent(
          PointerMoveEvent(
            timeStamp: time,
            pointer: _pointer,
            position: position,
            delta: position - _position,
            buttons: kPrimaryButton,
          ),
          _hit,
        );
      } else if (action == 1) {
        binding.dispatchEvent(
          PointerUpEvent(
            timeStamp: time,
            pointer: _pointer,
            position: position,
          ),
          _hit,
        );
        _hit = null;
      } else {
        _cancel();
      }
    }
    _position = position;
  }

  void _cancel() {
    if (_hit == null) return;
    GestureBinding.instance.dispatchEvent(
      PointerCancelEvent(pointer: _pointer, position: _position),
      _hit,
    );
    _hit = null;
  }

  @override
  void dispose() {
    _cancel();
    _windows.remove(_id);
    if (_windows.isEmpty) _channel.setMethodCallHandler(null);
    unawaited(_channel.invokeMethod<void>('close', _id));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 0,
    width: _size.width,
    height: _size.height,
    child: ExcludeSemantics(
      child: ClipRect(
        clipper: const _HideOnMainScreen(),
        child: _PanelBoundary(
          key: _key,
          onPaint: _scheduleCapture,
          child: QuestWindow(
            aspectRatio: _aspectRatio,
            contentScale: .875,
            child: Material(
              child: Navigator(
                key: _navigator,
                requestFocus: false,
                onGenerateRoute: (_) =>
                    MaterialPageRoute(builder: widget.builder),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

// Clip outside the repaint boundary so the player never displays the side page.
class _HideOnMainScreen extends CustomClipper<Rect> {
  const _HideOnMainScreen();
  @override
  Rect getClip(Size size) => Rect.zero;
  @override
  bool shouldReclip(_HideOnMainScreen oldClipper) => false;
}

// Listen at the layer boundary so a nested list, image or animated tab can
// update independently without forcing the entire side page to repaint.
class _PanelBoundary extends SingleChildRenderObjectWidget {
  const _PanelBoundary({
    super.key,
    required this.onPaint,
    required super.child,
  });

  final VoidCallback onPaint;

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _PanelRenderBox(onPaint);
}

class _PanelRenderBox extends RenderRepaintBoundary {
  _PanelRenderBox(this.onPaint);
  final VoidCallback onPaint;

  @override
  OffsetLayer updateCompositedLayer({required OffsetLayer? oldLayer}) =>
      oldLayer ?? _PanelLayer(onPaint);
}

class _PanelLayer extends OffsetLayer {
  _PanelLayer(this.onPaint);
  final VoidCallback onPaint;
  bool _reading = false;

  @override
  void addToScene(ui.SceneBuilder builder) {
    super.addToScene(builder);
    if (!_reading) onPaint();
  }

  @override
  ui.Image toImageSync(Rect bounds, {double pixelRatio = 1.0}) {
    _reading = true;
    try {
      return super.toImageSync(bounds, pixelRatio: pixelRatio);
    } finally {
      _reading = false;
    }
  }
}
