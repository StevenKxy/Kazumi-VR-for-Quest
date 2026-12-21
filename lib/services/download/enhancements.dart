import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/modules/download/download_module.dart';

const enhancementLabels = {1: '无', 2: '效率', 3: '强', 4: '仅优化'};
const _enhancementHeightLabels = {1080: '1K', 1440: '2K', 2160: '4K'};

class EnhancementVersion {
  const EnhancementVersion({
    required this.id,
    required this.mode,
    required this.targetHeight,
    required this.path,
  });

  final String id;
  final int mode;
  final int targetHeight;
  final String path;

  String get label {
    final resolution =
        _enhancementHeightLabels[targetHeight] ??
        (targetHeight == 0 ? '原尺寸' : '${targetHeight}p');
    return '$resolution · ${enhancementLabels[mode] ?? '处理'}';
  }

  factory EnhancementVersion.fromMap(Map value) => EnhancementVersion(
    id: value['id'] as String,
    mode: (value['mode'] as num).toInt(),
    targetHeight: (value['targetHeight'] as num).toInt(),
    path: value['path'] as String,
  );
}

class Enhancements extends ChangeNotifier {
  Enhancements({bool? supported})
    : _supported = supported ?? Platform.isAndroid;
  final bool _supported;
  static final instance = Enhancements();
  static const _channel = MethodChannel('com.kazumi.vr/enhance');
  List<Map> _jobs = [];
  Timer? _timer;
  int _revision = 0;

  Iterable<Map> get allJobs => List.unmodifiable(_jobs);

  Iterable<Map> jobs(String source) =>
      _jobs.where((j) => j['source'] == source);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_timer != null) return;
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_jobs.any((j) => ['queued', 'running'].contains(j['state']))) {
        unawaited(refresh());
      }
    });
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> refresh() async {
    if (!_supported || !hasListeners) return;
    final id = ++_revision;
    final list = await _channel.invokeListMethod<Map>('list') ?? [];
    if (id != _revision) return;
    _jobs = list;
    notifyListeners();
  }

  Future<void> setFastMode(bool enabled) async {
    if (!_supported) return;
    await _channel.invokeMethod<void>('setFastMode', {'enabled': enabled});
  }

  Future<void> command(
    String action,
    String source, {
    int mode = 0,
    int targetHeight = 1080,
    String? id,
  }) async {
    if (!_supported || source.isEmpty) return;
    await _channel.invokeMethod<void>(action, {
      'source': source,
      'mode': mode,
      'targetHeight': targetHeight,
      if (id != null) 'id': id,
    });
    await refresh();
  }

  Future<void> enqueueMany(
    List<String> sources, {
    required int mode,
    required int targetHeight,
  }) async {
    if (!_supported || sources.isEmpty) return;
    await _channel.invokeMethod<void>('enqueueMany', {
      'sources': sources,
      'mode': mode,
      'targetHeight': targetHeight,
    });
    await refresh();
  }

  Future<bool> afterDownload(DownloadEpisode ep) async {
    if (ep.status != DownloadStatus.completed ||
        !enhancementLabels.containsKey(ep.enhancementMode) ||
        ep.localM3u8Path.isEmpty ||
        !_supported) {
      return false;
    }
    await command(
      'enqueue',
      ep.localM3u8Path,
      mode: ep.enhancementMode,
      targetHeight: ep.enhancementHeight,
    );
    ep.enhancementMode = 0;
    return true;
  }

  Future<List<EnhancementVersion>> versions(String source) async {
    if (!_supported || source.isEmpty) return const [];
    final values = await _channel.invokeListMethod<Map>('versions', {
      'source': source,
    });
    final versions = [
      for (final value in values ?? const <Map>[])
        EnhancementVersion.fromMap(value),
    ];
    versions.sort((a, b) {
      final height = b.targetHeight.compareTo(a.targetHeight);
      return height != 0 ? height : b.mode.compareTo(a.mode);
    });
    return versions;
  }
}
