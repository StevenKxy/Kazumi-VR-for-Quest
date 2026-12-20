import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

class QuestInputSettings extends StatefulWidget {
  const QuestInputSettings({super.key});

  @override
  State<QuestInputSettings> createState() => _QuestInputSettingsState();
}

class _QuestInputSettingsState extends State<QuestInputSettings> {
  Map<String, dynamic>? _values;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final values = await QuestTheater.channel
          .invokeMapMethod<String, dynamic>('getControls');
      if (mounted)
        setState(() {
          _values = values;
          _failed = values == null;
        });
    } on PlatformException {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _save() async {
    try {
      await QuestTheater.channel.invokeMethod<void>('setControls', _values);
    } on PlatformException {
      if (mounted) setState(() => _failed = true);
    }
  }

  SettingsSliderTile _slider(
    String key,
    String title,
    int min,
    int max,
    String unit,
  ) {
    final current = _values![key] as int;
    return SettingsSliderTile(
      title: Text(title),
      value: current.toDouble(),
      valueLabel: '$current$unit',
      min: min.toDouble(),
      max: max.toDouble(),
      divisions: max - min,
      onChanged: (value) => setState(() => _values![key] = value.round()),
      onChangeEnd: (_) => _save(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final values = _values;
    return SettingsDetailScaffold(
      title: const Text('手柄设置'),
      body: _failed
          ? Center(
              child: TextButton(
                onPressed: _load,
                child: const Text('重新读取手柄设置'),
              ),
            )
          : values == null
          ? const Center(child: CircularProgressIndicator())
          : SettingsList(
              sections: [
                SettingsSection(
                  title: const Text('使用帮助'),
                  tiles: [
                    SettingsTile(
                      leading: Icons.sports_esports_rounded,
                      title: const Text('手柄控制指南'),
                      description: const Text('手柄操作、荧幕调整与空间观影'),
                      onPressed: (context) =>
                          context.pushNamed('/settings/controls'),
                    ),
                  ],
                ),
                SettingsSection(
                  title: const Text('按键'),
                  bottomInfo: const Text('阈值越小，扳机越灵敏。仅在系统提供扳机行程时生效。'),
                  tiles: [
                    _slider('threshold', '扳机触发阈值', 5, 95, '%'),
                    SettingsTile.switchTile(
                      title: const Text('按键震动'),
                      description: const Text('按下时短震一次，推动摇杆时不震动'),
                      initialValue: values['vibration'] as bool,
                      onToggle: (value) {
                        setState(
                          () => values['vibration'] =
                              value ?? !(values['vibration'] as bool),
                        );
                        _save();
                      },
                    ),
                  ],
                ),
                SettingsSection(
                  title: const Text('窗口移动'),
                  bottomInfo: const Text('数值越高，慢速调整越平稳。设为 0 可关闭滤波。'),
                  tiles: [_slider('smoothing', '移动平滑度', 0, 100, '%')],
                ),
                SettingsSection(
                  title: const Text('摇杆'),
                  bottomInfo: const Text('右手前推偏向右侧时用正值，左手镜像校正。设为 0° 可关闭校正。'),
                  tiles: [_slider('angle', '前推偏角', -45, 45, '°')],
                ),
              ],
            ),
    );
  }
}
