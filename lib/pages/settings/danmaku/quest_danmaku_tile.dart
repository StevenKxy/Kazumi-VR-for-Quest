import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/storage/storage.dart';

class QuestDanmakuTile extends StatelessWidget {
  const QuestDanmakuTile({super.key});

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
        final distance = GStorage.getSetting(
          SettingsKeys.questDanmakuDepthPercent,
        ).clamp(0, 40);
        return Column(
          children: [
            SettingsTile.switchTile(
              leading: Icons.layers_outlined,
              title: const Text('悬浮弹幕'),
              description: Text(floating ? '按观看距离前移，0% 贴合荧幕' : '原版弹幕，显示在画面内'),
              initialValue: floating,
              onToggle: (value) => GStorage.putSetting(key, value ?? !floating),
            ),
            if (floating)
              SettingsSliderTile(
                title: const Text('弹幕前移距离'),
                value: distance.toDouble(),
                valueLabel: '$distance%',
                min: 0,
                max: 40,
                divisions: 40,
                onChanged: (value) => GStorage.putSetting(
                  SettingsKeys.questDanmakuDepthPercent,
                  value.round(),
                ),
              ),
          ],
        );
      },
    );
  }
}
