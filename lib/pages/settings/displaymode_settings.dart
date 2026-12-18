import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

class SetDisplayMode extends StatefulWidget {
  const SetDisplayMode({super.key});

  @override
  State<SetDisplayMode> createState() => _SetDisplayModeState();
}

class _SetDisplayModeState extends State<SetDisplayMode> {
  int? _active;
  bool _pending = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _select(int? rate) async {
    if (_pending || rate == null || rate == _active) return;
    if (rate == 120) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('切换到 120 Hz？'),
          content: const Text('120 Hz 对 Quest 性能要求较高，可能增加耗电和发热，播放时也可能掉帧。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('切换'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    await _refresh(rate);
  }

  Future<void> _refresh([int? requested]) async {
    if (_pending) return;
    setState(() => _pending = true);
    try {
      const channel = QuestTheater.channel;
      final accepted =
          requested == null ||
          await channel.invokeMethod<bool>('setRate', requested) == true;
      final target = accepted ? requested : null;
      for (var attempt = 0; attempt < 6; attempt++) {
        if (target != null) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (!mounted) return;
        _active = await channel.invokeMethod<int>('getRate', target);
        if (target == null || _active == target) break;
      }
      _message = !accepted
          ? '当前 XR 会话未接受 $requested Hz 请求。'
          : requested != null && _active != requested
          ? '请求了 $requested Hz，实际仍为 $_active Hz。请检查头显的刷新率锁定设置。'
          : null;
    } catch (_) {
      _message = '暂时无法读取或调整头显刷新率。';
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
    title: const Text('屏幕帧率'),
    body: SettingsList(
      sections: [
        SettingsRadioSection<int>(
          title: Text(
            _pending
                ? '正在读取头显刷新率…'
                : _active == null
                ? '头显刷新率'
                : '当前刷新率 $_active Hz',
          ),
          groupValue: _active,
          onChanged: _select,
          tiles: [
            for (final rate in [60, 72, 90, 120])
              SettingsTile<int>.radioTile(
                radioValue: rate,
                enabled: !_pending,
                title: Text('$rate Hz'),
                description: switch (rate) {
                  60 => const Text('部分头显或系统版本不支持'),
                  120 => const Text('性能要求较高，可能掉帧并增加耗电'),
                  _ => null,
                },
              ),
          ],
          bottomInfo: Text(_message ?? '这里显示头显刷新率，窗口实际帧率取决于内容和负载。'),
        ),
      ],
    ),
  );
}
