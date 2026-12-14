import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/storage/storage.dart';

class QuestDanmakuTile extends StatefulWidget {
  const QuestDanmakuTile({super.key});

  @override
  State<QuestDanmakuTile> createState() => _QuestDanmakuTileState();
}

class _QuestDanmakuTileState extends State<QuestDanmakuTile> {
  int? _pendingDistance;

  Future<void> _saveDistance(double value) async {
    final distance = value.round().clamp(0, 100).toInt();
    setState(() => _pendingDistance = distance);
    await GStorage.putSetting(SettingsKeys.questDanmakuDepthPercent, distance);
    if (mounted && _pendingDistance == distance) {
      setState(() => _pendingDistance = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    const key = SettingsKeys.questFloatingDanmaku;
    return StreamBuilder<void>(
      stream: GStorage.watchSettings([
        key,
        SettingsKeys.questDanmakuDepthPercent,
      ]),
      builder: (context, _) {
        final floating = GStorage.getSetting(key);
        final distance =
            _pendingDistance ??
            GStorage.getSetting(
              SettingsKeys.questDanmakuDepthPercent,
            ).clamp(0, 100);
        return Column(
          children: [
            SettingsTile.switchTile(
              leading: Icons.layers_outlined,
              title: const Text('悬浮弹幕'),
              description: Text(
                floating ? '0% 贴合荧幕，100% 前移 40 厘米' : '原版弹幕，显示在画面内',
              ),
              initialValue: floating,
              onToggle: (value) => GStorage.putSetting(key, value ?? !floating),
            ),
            if (floating)
              SettingsSliderTile(
                title: const Text('弹幕前移距离'),
                value: distance.toDouble(),
                valueLabel: '$distance%',
                min: 0,
                max: 100,
                divisions: 100,
                sliderPadding: null,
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
