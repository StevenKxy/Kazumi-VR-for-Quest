import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:media_kit/media_kit.dart';

enum QuestEnvironment {
  passthrough('pass', '彩色透视'),
  dark('dark', '暗场'),
  cinema('cinema', '沉浸影院'),
  lakeside('lakeside_night', '湖畔星夜'),
  dusk('qwantani_dusk_1', '山湖暮色'),
  forest('monks_forest', '林间小径'),
  custom('custom', '选择 360° 全景图');

  const QuestEnvironment(this.id, this.label);
  final String id;
  final String label;

  static const modes = [passthrough, dark];
  static const panoramas = [lakeside, dusk, forest];

  Future<void> activate() {
    if (this == cinema) return QuestTheater.setCinema(true);
    if (this == custom) return QuestTheater.pickPanorama();
    if (this == dark || this == passthrough) return QuestTheater.panel(id);
    return QuestTheater.channel.invokeMethod<void>('builtinPanorama', id);
  }
}

/// The video stays in the Flutter texture. The native window owns its physical size.
class QuestTheater {
  static const channel = MethodChannel('com.kazumi.vr/theater');
  static bool enabled = false;
  static bool windowEngine = false;
  static ValueChanged<String>? openWindowLink;
  static Future<void> Function()? onPause;
  static final layout = ValueNotifier<double>(16 / 9);
  static final feather = ValueNotifier<double>(0);
  static final featherWidth = ValueNotifier<double>(1.5);
  static bool _featherVisible = false;

  static void setFeatherWidth(double value, {bool save = false}) {
    final tenths = (value * 10).round().clamp(0, 60);
    featherWidth.value = tenths / 10;
    feather.value = _featherVisible ? featherWidth.value : 0;
    if (save) unawaited(channel.invokeMethod<void>('featherWidth', tenths));
  }

  static final ambient = ValueNotifier(false);
  static final lockVideoAspect = ValueNotifier(false);

  static Future<void> setVideoAspectLock(bool value) async {
    await channel.invokeMethod<void>('lockVideoAspect', value);
    lockVideoAspect.value = value;
  }

  static final ambientStrength = ValueNotifier(65);

  static Future<void> setAmbient(bool value) async {
    await channel.invokeMethod<void>('ambient', value);
    ambient.value = value;
  }

  static void setAmbientStrength(double value, {bool save = false}) {
    final level = value.round().clamp(0, 100);
    ambientStrength.value = level;
    unawaited(
      channel.invokeMethod<void>('ambientStrength', {
        'level': level,
        'save': save,
      }),
    );
  }

  static final curved = ValueNotifier(false);
  static final cinema = ValueNotifier(false);
  static final environment = ValueNotifier(QuestEnvironment.passthrough);
  static bool _cinemaAcknowledged = false;

  // Dev only. Report boundaries and a movement flag, never coordinates.
  static final _starts = <int, Offset>{};
  static void _traceTouch(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    final id = event.pointer;
    if (event is PointerDownEvent) {
      _starts[id] = event.position;
      unawaited(channel.invokeMethod<void>('mainTouch', 0));
    } else if (event is PointerMoveEvent) {
      final start = _starts[id];
      if (start != null && (event.position - start).distance > kTouchSlop) {
        _starts.remove(id);
      }
    } else if (event is PointerCancelEvent || event is PointerUpEvent) {
      final moved = _starts.remove(id) == null;
      unawaited(channel.invokeMethod<void>('mainTouch',
          event is PointerCancelEvent ? 3 : (moved ? 2 : 1)));
    }
  }

  static Future<void> initialize() async {
    if (!Platform.isAndroid) return;
    try {
      enabled = await channel.invokeMethod<bool>('available') ?? false;
      if (enabled) {
        channel.setMethodCallHandler((call) async {
          if (call.method == 'feather') {
            _featherVisible = call.arguments == true;
            feather.value = _featherVisible ? featherWidth.value : 0;
          }
          if (call.method == 'layout') layout.value = call.arguments as double;
          if (call.method == 'cinema') cinema.value = call.arguments == true;
          if (call.method == 'curveState') {
            curved.value = call.arguments == true;
          }
          if (call.method == 'environment') {
            environment.value = QuestEnvironment.values.firstWhere(
              (scene) => scene.id == call.arguments,
            );
          }
          if (call.method == 'pause') await onPause?.call();
          if (call.method == 'recenter') unawaited(recenter());
        });
        final state = await channel.invokeMapMethod<String, dynamic>(
          'preferences',
        );
        if (state?['traceTouches'] == true) {
          GestureBinding.instance.pointerRouter.addGlobalRoute(_traceTouch);
        }
        setFeatherWidth(((state?['featherWidth'] as int?) ?? 15) / 10);
        lockVideoAspect.value = state?['lockVideoAspect'] == true;
        ambient.value = state?['ambient'] == true;
        ambientStrength.value = state?['ambientStrength'] as int? ?? 65;
        curved.value = state?['curved'] == true;
        cinema.value = state?['cinema'] == true;
        _cinemaAcknowledged = state?['cinemaAcknowledged'] == true;
        environment.value = QuestEnvironment.values.firstWhere(
          (scene) => scene.id == state?['environment'],
          orElse: () => QuestEnvironment.passthrough,
        );
      }
    } on MissingPluginException {
      enabled = false;
    }
  }

  static Future<void> toggleCurve() async {
    if (cinema.value) return;
    final applied = await channel.invokeMethod<bool>('curve', !curved.value);
    if (applied != null) curved.value = applied;
  }

  static bool _changingCinema = false;

  static Future<void> setCinema(bool enabled) async {
    if (_changingCinema || cinema.value == enabled) return;
    _changingCinema = true;
    try {
      var acknowledged = _cinemaAcknowledged;
      if (enabled && !acknowledged) {
        final remember = await KazumiDialog.show<bool>(
          clickMaskDismiss: false,
          builder: (_) => const QuestCinemaDialog(),
        );
        if (remember == null) return;
        acknowledged = remember;
      }
      final applied = await channel.invokeMethod<bool>('cinema', {
        'enabled': enabled,
        'confirmed': enabled,
        'acknowledged': acknowledged,
      });
      if (applied != null) {
        cinema.value = applied;
        _cinemaAcknowledged = acknowledged;
      }
    } finally {
      _changingCinema = false;
    }
  }

  static bool _centering = false;

  static Future<void> recenter() async {
    if (_centering) return;
    _centering = true;
    try {
      final confirmed = await KazumiDialog.show<bool>(
        builder: (_) => const QuestRecenterDialog(),
      );
      if (confirmed == true) await panel('center');
    } finally {
      _centering = false;
    }
  }

  static Future<void> pickPanorama() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
      );
      final path = result?.files.single.path;
      if (path != null) await channel.invokeMethod<void>('panorama', path);
    } on PlatformException {
      await channel.invokeMethod<void>('pickerError');
    }
  }

  static Future<void> panel(String name) =>
      channel.invokeMethod<void>('panel', name);

  int? _session;
  StreamSubscription<VideoParams>? _videoParams;
  final _displayReady = Completer<bool>();

  // mpv accepts the URL before it knows whether the stream has a video track.
  Future<void> waitForDisplay() async {
    final ready = await _displayReady.future.timeout(
      const Duration(seconds: 25),
    );
    if (!ready) throw StateError('视频输出已关闭');
  }

  Future<void> attach(Player player) async {
    final session = await channel.invokeMethod<int>('acquire');
    if (session == null || session == 0) throw StateError('播放窗口未就绪');
    _session = session;
    _videoParams = player.stream.videoParams
        .where((params) => (params.dw ?? 0) > 0 && (params.dh ?? 0) > 0)
        .take(1)
        .listen((params) async {
          final width = params.dw!;
          final height = params.dh!;
          final sideways = params.rotate == 90 || params.rotate == 270;
          try {
            final shown = await channel.invokeMethod<bool>('aspect', {
              'session': session,
              'ratio': sideways ? height / width : width / height,
            });
            if (!_displayReady.isCompleted) {
              _displayReady.complete(shown == true);
            }
          } on PlatformException {
            if (!_displayReady.isCompleted) _displayReady.complete(false);
          }
        });
  }

  Future<void> release() async {
    if (!_displayReady.isCompleted) _displayReady.complete(false);
    await _videoParams?.cancel();
    final session = _session;
    _session = null;
    if (session != null) await channel.invokeMethod<void>('release', session);
  }
}

class QuestCinemaDialog extends StatefulWidget {
  const QuestCinemaDialog({super.key});

  @override
  State<QuestCinemaDialog> createState() => _QuestCinemaDialogState();
}

class _QuestCinemaDialogState extends State<QuestCinemaDialog> {
  bool _remember = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('进入沉浸影院'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '影院会遮挡现实环境。请先确认周围安全，建议坐下使用，并保持系统安全边界开启。点击影厅荧幕左侧的 Exit 牌可退出影院。',
          ),
          const SizedBox(height: 16),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('我已了解风险，不再提示'),
            value: _remember,
            onChanged: (value) => setState(() => _remember = value == true),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => KazumiDialog.dismiss(context: context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () =>
            KazumiDialog.dismiss(context: context, popWith: _remember),
        child: const Text('确认安全并进入'),
      ),
    ],
  );
}

class QuestRecenterDialog extends StatefulWidget {
  const QuestRecenterDialog({super.key});

  @override
  State<QuestRecenterDialog> createState() => _QuestRecenterDialogState();
}

class _QuestRecenterDialogState extends State<QuestRecenterDialog> {
  int _remaining = 2;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (timer.tick >= 2) {
        timer.cancel();
        final current = ModalRoute.isCurrentOf(context) == true;
        KazumiDialog.dismiss(context: context, popWith: current);
      } else {
        setState(() => _remaining = 1);
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('视线回正'),
    content: Text('请看向希望放置荧幕的方向，$_remaining 秒后根据头显朝向回正。'),
    actions: [
      TextButton(
        onPressed: () => KazumiDialog.dismiss(context: context),
        child: const Text('取消'),
      ),
    ],
  );
}
