import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

class EnvironmentSettingsPage extends StatelessWidget {
  const EnvironmentSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
    title: const Text('观看环境'),
    body: ValueListenableBuilder(
      valueListenable: QuestTheater.environment,
      builder: (context, current, _) {
        Widget option(QuestEnvironment scene) => SettingsTile(
          title: Text(scene.label),
          description: scene == QuestEnvironment.custom
              ? const Text('支持 JPG、PNG 和 WebP 格式')
              : null,
          trailing: current == scene
              ? Icon(
                  Icons.check_rounded,
                  color: Theme.of(context).colorScheme.primary,
                )
              : null,
          onPressed: (_) => scene.activate(),
        );

        return SettingsList(
          sections: [
            SettingsSection(
              title: const Text('背景'),
              bottomInfo: const Text('同时按住右手柄扳机、侧键、A 和 B，在彩色透视和上次使用的背景之间切换。'),
              tiles: QuestEnvironment.modes.map(option).toList(),
            ),
            SettingsSection(
              title: const Text('内置全景'),
              tiles: QuestEnvironment.panoramas.map(option).toList(),
            ),
            SettingsSection(
              title: const Text('自定义全景'),
              tiles: [option(QuestEnvironment.custom)],
            ),
          ],
        );
      },
    ),
  );
}
