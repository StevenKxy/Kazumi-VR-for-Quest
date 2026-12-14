import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// The video stays in the Flutter texture. The native window owns its physical size.
class QuestTheater {
  static const channel = MethodChannel('com.kazumi.vr/theater');
  static bool enabled = false;
  static Future<void> Function()? onPause;
  static final layout = ValueNotifier<double>(16 / 9);

  static Future<void> initialize() async {
    if (!Platform.isAndroid) return;
    try {
      enabled = await channel.invokeMethod<bool>('available') ?? false;
      if (enabled) {
        channel.setMethodCallHandler((call) async {
          if (call.method == 'layout') layout.value = call.arguments as double;
          if (call.method == 'pause') await onPause?.call();
        });
      }
    } on MissingPluginException {
      enabled = false;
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
