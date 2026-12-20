import 'package:kazumi/pages/settings/danmaku/danmaku_window.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/storage/storage.dart';

class QuestDanmakuTile extends StatefulWidget {
  const QuestDanmakuTile({super.key, this.prefs = const DanmakuPreferences()});

  final DanmakuPreferences prefs;

  @override
  State<QuestDanmakuTile> createState() => _QuestDanmakuTileState();
}

class _QuestDanmakuTileState extends State<QuestDanmakuTile> {
  int? _pendingDistance;

  Future<void> _saveDistance(double value) async {
    final distance = value.round().clamp(0, 100).toInt();
    setState(() => _pendingDistance = distance);
    await widget.prefs.putSetting(
      SettingsKeys.questDanmakuDepthPercent,
      distance,
    );
    if (mounted && _pendingDistance == distance) {
      setState(() => _pendingDistance = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    const key = SettingsKeys.questFloatingDanmaku;
    return StreamBuilder<void>(
      stream: widget.prefs.watchSettings([
        key,
        SettingsKeys.questDanmakuDepthPercent,
      ]),
      builder: (context, _) {
        final floating = widget.prefs.getSetting(key);
        final distance =
            _pendingDistance ??
            widget.prefs
                .getSetting(SettingsKeys.questDanmakuDepthPercent)
                .clamp(0, 100);
        return Column(
          children: [
            SettingsTile.switchTile(
              leading: Icons.layers_outlined,
              title: const Text('悬浮弹幕'),
              description: Text(
                floating ? '0% 贴合荧幕，100% 前移 40 厘米' : '原版弹幕，显示在画面内',
              ),
              initialValue: floating,
              onToggle: (value) =>
                  widget.prefs.putSetting(key, value ?? !floating),
            ),
            if (floating)
              SettingsSliderTile(
                title: const Text('弹幕前移距离'),
                value: distance.toDouble(),
                valueLabel: '$distance%',
                min: 0,
                max: 100,
                divisions: 100,
                onChanged: (value) =>
                    setState(() => _pendingDistance = value.round()),
                onChangeEnd: _saveDistance,
              ),
          ],
        );
      },
    );
  }
}
