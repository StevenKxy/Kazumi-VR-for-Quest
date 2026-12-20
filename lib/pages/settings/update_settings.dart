import 'package:flutter/material.dart';

import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/storage/storage.dart';

class UpdateSettingsPage extends StatefulWidget {
  const UpdateSettingsPage({super.key});

  @override
  State<UpdateSettingsPage> createState() => _UpdateSettingsPageState();
}

class _UpdateSettingsPageState extends State<UpdateSettingsPage> {
  bool _auto = GStorage.getSetting(SettingsKeys.autoQuestUpdates);
  bool _beta = GStorage.getSetting(SettingsKeys.includeQuestBeta);
  bool _pluginUpdate = GStorage.getSetting(
    SettingsKeys.checkPluginUpdateOnStartup,
  );

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
    title: const Text('更新设置'),
    body: SettingsList(
      sections: [
        SettingsSection(
          title: const Text('启动时检查更新'),
          tiles: [
            SettingsTile.switchTile(
              leading: Icons.system_update_alt,
              title: const Text('应用更新'),
              initialValue: _auto,
              onToggle: (value) {
                setState(() => _auto = value ?? !_auto);
                GStorage.putSetting(SettingsKeys.autoQuestUpdates, _auto);
              },
            ),
            SettingsTile.switchTile(
              leading: Icons.extension_rounded,
              title: const Text('规则更新'),
              initialValue: _pluginUpdate,
              onToggle: (value) {
                setState(() => _pluginUpdate = value ?? !_pluginUpdate);
                GStorage.putSetting(
                  SettingsKeys.checkPluginUpdateOnStartup,
                  _pluginUpdate,
                );
              },
            ),
          ],
        ),
        SettingsSection(
          title: const Text('应用更新渠道'),
          tiles: [
            SettingsTile.switchTile(
              leading: Icons.science_outlined,
              title: const Text('检查测试版更新'),
              description: const Text('测试版会有更频繁的更新和新功能实验，但是稳定性难以保证。'),
              initialValue: _beta,
              onToggle: (value) {
                setState(() => _beta = value ?? !_beta);
                GStorage.putSetting(SettingsKeys.includeQuestBeta, _beta);
              },
            ),
          ],
        ),
      ],
    ),
  );
}
