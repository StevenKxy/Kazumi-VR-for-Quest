import 'dart:async';
import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:mobx/mobx.dart' show reaction, ReactionDisposer;

typedef WindowData = Map<String, dynamic>;

/// Main-isolate owner of a window. Never serialize a controller or a widget.
class WindowBinding {
  const WindowBinding(
    this.kind,
    this.snapshot,
    this.action, {
    this.changes,
    this.cancel,
  });

  /// For self-contained pages only the route and optional arguments are needed.
  factory WindowBinding.page(
    QuestPanelKind kind, {
    WindowData data = const {},
    Future<Object?> Function(WindowData)? action,
  }) => WindowBinding(kind, () => data, action ?? (_) async => null);
  final QuestPanelKind kind;
  final WindowData Function() snapshot;
  final Future<Object?> Function(WindowData) action;
  final Listenable? changes;
  final VoidCallback? cancel;
}

enum QuestPanelKind {
  sources,
  details,
  info,
  danmaku,
  danmakuSource,
  sync,
  ambient,
  resolution,
  recenter,
  character,
  episodes,
}

/// Keep each page and its Navigator alive until its own close button or B.
class QuestPanelGroup extends StatefulWidget {
  const QuestPanelGroup({super.key});

  @override
  State<QuestPanelGroup> createState() => QuestPanelGroupState();
}

class QuestPanelGroupState extends State<QuestPanelGroup> {
  final _windows = <QuestPanelKind, QuestSidePanel>{};

  void openPage(
    QuestPanelKind kind, {
    WindowData data = const {},
    Future<Object?> Function(WindowData)? action,
  }) => open(WindowBinding.page(kind, data: data, action: action));

  void open(WindowBinding binding) {
    final kind = binding.kind;
    if (_windows.containsKey(kind)) {
      binding.cancel?.call();
      return;
    }
    late final QuestSidePanel panel;
    void close() {
      if (!mounted || _windows[kind] != panel) return;
      setState(() => _windows.remove(kind));
    }

    panel = QuestSidePanel(key: UniqueKey(), binding: binding, onClose: close);
    setState(() => _windows[kind] = panel);
  }

  @override
  Widget build(BuildContext context) =>
      Positioned.fill(child: Stack(children: _windows.values.toList()));
}

/// Lifecycle handle only. The page and its Navigator live on the side engine.
class QuestSidePanel extends StatefulWidget {
  const QuestSidePanel({
    super.key,
    required this.binding,
    required this.onClose,
  });

  static bool contains(BuildContext context) => QuestTheater.windowEngine;

  final WindowBinding binding;
  final VoidCallback onClose;

  @override
  State<QuestSidePanel> createState() => _QuestSidePanelState();
}

class _QuestSidePanelState extends State<QuestSidePanel> {
  static const _channel = MethodChannel('com.kazumi.vr/side');
  static final _windows = <int, _QuestSidePanelState>{};
  static int _nextId = 0;

  static Future<dynamic> _dispatch(MethodCall call) async {
    final args = call.arguments;
    final id = args is List ? args.first : args;
    final window = _windows[id];
    if (window == null || window._closing) return;
    if (call.method == 'action') {
      final command = jsonDecode(args[1]) as WindowData;
      if (command['op'] == 'image' || command['op'] == 'link') {
        final raw = (command['url'] as String).trim();
        final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
        if (uri == null ||
            !uri.hasAuthority ||
            uri.host.isEmpty ||
            !const {'https', 'http'}.contains(uri.scheme))
          return null;
        if (command['op'] == 'link') return jsonEncode(await launchUrl(uri));
        try {
          final file = await CachedNetworkImageProvider.defaultCacheManager
              .getSingleFile(uri.toString());
          return jsonEncode(file.path);
        } catch (_) {
          return null;
        }
      }
      if (command['op'] == 'close') {
        window._dismiss();
        return;
      }
      return jsonEncode(await window._binding.action(command));
    } else if (call.method == 'dismiss') {
      window._dismiss();
    }
  }

  final _id = ++_nextId;
  late final WindowBinding _binding;
  bool _closing = false;

  void _dismiss() {
    if (!mounted || _closing) return;
    _closing = true;
    widget.onClose();
  }

  @override
  void initState() {
    super.initState();
    _binding = widget.binding;
    if (_windows.isEmpty) _channel.setMethodCallHandler(_dispatch);
    _windows[_id] = this;
    scheduleMicrotask(_open);
  }

  ReactionDisposer? _stop;
  late ThemeData _theme;
  String? _last;
  bool _pending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _theme = Theme.of(context);
    _changed();
  }

  String _state() {
    final c = _theme.colorScheme;
    return jsonEncode({
      ..._binding.snapshot(),
      'kind': _binding.kind.name,
      'dark': c.brightness == Brightness.dark,
      'font': _theme.textTheme.bodyMedium?.fontFamily,
      'colors': [
        c.primary,
        c.onPrimary,
        c.primaryContainer,
        c.onPrimaryContainer,
        c.secondary,
        c.onSecondary,
        c.secondaryContainer,
        c.onSecondaryContainer,
        c.tertiary,
        c.onTertiary,
        c.tertiaryContainer,
        c.onTertiaryContainer,
        c.surface,
        c.onSurface,
        c.onSurfaceVariant,
        c.surfaceContainerLowest,
        c.surfaceContainerLow,
        c.surfaceContainer,
        c.surfaceContainerHigh,
        c.surfaceContainerHighest,
        c.outline,
        c.outlineVariant,
        c.error,
        c.onError,
        c.errorContainer,
        c.onErrorContainer,
        c.inverseSurface,
        c.onInverseSurface,
        c.inversePrimary,
      ].map((v) => v.toARGB32()).toList(),
    });
  }

  Future<void> _open() async {
    if (!mounted) return;
    try {
      _last = _state();
      final ok = await _channel.invokeMethod<bool>('openDirect', {
        'id': _id,
        'state': _last,
        'kind': _binding.kind.name,
      });
      if (!mounted || _closing) return;
      if (ok != true) {
        _dismiss();
        return;
      }
      _binding.changes?.addListener(_changed);
      _stop = reaction(
        (_) => _state(),
        _send,
        fireImmediately: true,
        delay: 32,
      );
    } catch (error) {
      debugPrint(
        'Window ${_binding.kind.name} failed to open (${error.runtimeType})',
      );
      _dismiss();
    }
  }

  void _changed() {
    if (_pending || _stop == null) return;
    _pending = true;
    scheduleMicrotask(() {
      _pending = false;
      if (!_closing && mounted) _send(_state());
    });
  }

  void _send(String data) {
    if (data == _last || _closing || !mounted) return;
    _last = data;
    unawaited(_channel.invokeMethod<void>('sync', {'id': _id, 'state': data}));
  }

  @override
  void dispose() {
    _closing = true;
    _stop?.call();
    _binding.changes?.removeListener(_changed);
    _binding.cancel?.call();
    _windows.remove(_id);
    if (_windows.isEmpty) _channel.setMethodCallHandler(null);
    unawaited(_channel.invokeMethod<void>('close', _id));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
