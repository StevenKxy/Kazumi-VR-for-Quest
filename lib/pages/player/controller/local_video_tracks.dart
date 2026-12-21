import 'dart:async';
import 'dart:io';
import 'package:media_kit/media_kit.dart';
import 'package:kazumi/services/logging/logger.dart';

/// Use a second demuxer only. mpv owns a single video decoder, the original
/// audio clock, subtitles and the existing video output throughout the switch.
class LocalVideoTracks {
  LocalVideoTracks(this.player);
  final Player player;
  NativePlayer get _mpv => player.platform as NativePlayer;
  String? _original;
  final _loaded = <String, String>{};
  String? mode;
  Timer? _timer;
  String? _sync;
  String? _mc;

  void dispose() => _timer?.cancel();

  Future<String> _add(String file) async {
    if (!await File(file).exists()) throw StateError('找不到增强文件');
    final title = 'Anime4K-${DateTime.now().microsecondsSinceEpoch}';
    await _mpv.command(['video-add', file, 'auto', title]);
    final count = int.parse(await _mpv.getProperty('track-list/count'));
    for (int i = 0; i < count; i++) {
      final key = 'track-list/$i';
      if (await _mpv.getProperty('$key/type') == 'video' &&
          await _mpv.getProperty('$key/title') == title &&
          await _mpv.getProperty('$key/external-filename') == file) {
        return _mpv.getProperty('$key/id');
      }
    }
    throw StateError('增强视频轨加载失败');
  }

  Future<void> _restore() async {
    try {
      if (_sync != null) await _mpv.setProperty('video-sync', _sync!);
      if (_mc != null) await _mpv.setProperty('mc', _mc!);
    } catch (e) {
      KazumiLogger().w('恢复视频同步设置失败', error: e);
    }
  }

  Future<void> select(String? next, String? path) async {
    if (next == mode) return;
    final previous = await _mpv.getProperty('vid');
    if (int.tryParse(previous) == null) throw StateError('未找到原始视频轨');
    final firstLoad = path != null && !_loaded.containsKey(path);
    _original ??= previous;
    final target = path == null
        ? _original!
        : (_loaded[path] ??= await _add(path));
    final paused = await _mpv.getProperty('pause') == 'yes';
    _timer?.cancel();
    try {
      if (!paused && await _mpv.getProperty('aid') != 'no') {
        // During decoder re-init mpv can hold the new frame for the full
        // buffered audio duration. Let it advance while timing converges.
        _sync ??= await _mpv.getProperty('video-sync');
        _mc ??= await _mpv.getProperty('mc');
        if (_sync == 'audio') {
          await _mpv.setProperty('mc', '1');
          await _mpv.setProperty('video-sync', 'desync');
        }
      }
      await _mpv.setProperty('vid', target);
      // Wait until the selected track is active before refreshing its frame.
      var trackReady = false;
      for (int i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (await _mpv.getProperty('vid') != target) break;
        if (await _mpv.getProperty('seeking') == 'no' &&
            (await _mpv.getProperty('video-format')).isNotEmpty &&
            await _mpv.getProperty('vo-configured') == 'yes' &&
            (await _mpv.getProperty('video-out-params/w')).isNotEmpty &&
            await _mpv.getProperty('current-tracks/video/id') == target) {
          trackReady = true;
          break;
        }
      }
      if (!trackReady) throw StateError('目标视频轨未就绪');

      // Only a newly attached demuxer needs priming. Never rewind to a
      // position captured before video-add, or flush audio on cached switches.
      if (firstLoad && !await _framesMoving(target)) {
        await _mpv.command(['seek', '0', 'relative+exact']);
        var refreshed = false;
        for (int i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          if (await _mpv.getProperty('vid') != target) {
            throw StateError('切换后视频轨发生变化');
          }
          if (await _mpv.getProperty('seeking') == 'no' &&
              await _mpv.getProperty('current-tracks/video/id') == target) {
            refreshed = true;
            break;
          }
        }
        if (!refreshed) throw StateError('目标视频帧未刷新');
      }
      mode = next;
    } catch (e) {
      try {
        await _mpv.setProperty('vid', previous);
        await _mpv.command(['seek', '0', 'relative+exact']);
      } catch (restoreError) {
        KazumiLogger().w('恢复原视频轨失败', error: restoreError);
      }
      rethrow;
    } finally {
      if (_sync != null) {
        _timer = Timer(const Duration(milliseconds: 1400), _restore);
      }
    }
  }

  Future<bool> _framesMoving(String target) async {
    if (await _mpv.getProperty('pause') == 'yes') return false;
    String? first;
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (await _mpv.getProperty('vid') != target) {
        throw StateError('切换后视频轨发生变化');
      }
      try {
        // Estimated timecodes follow the playback clock even on a frozen
        // frame. A change in decoded picture type requires another frame.
        final stamp = await _mpv.getProperty('video-frame-info/picture-type');
        if (stamp.isEmpty) continue;
        first ??= stamp;
        if (stamp != first) return true;
      } catch (_) {
        // Some Android decoders do not expose picture types.
        return false;
      }
    }
    return false;
  }
}
