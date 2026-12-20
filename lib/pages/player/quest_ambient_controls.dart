import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

WindowBinding ambientBinding() => WindowBinding(QuestPanelKind.ambient,
  () => {
    'enabled': QuestTheater.ambient.value,
    'locked': QuestTheater.lockVideoAspect.value,
    'strength': QuestTheater.ambientStrength.value,
    'width': QuestTheater.featherWidth.value,
  },
  _apply,
  changes: Listenable.merge([
    QuestTheater.ambient,
    QuestTheater.lockVideoAspect,
    QuestTheater.ambientStrength,
    QuestTheater.featherWidth,
  ]),
);

Future<Object?> _apply(WindowData cmd) async {
  switch (cmd['op']) {
    case 'enabled':
      await QuestTheater.setAmbient(cmd['value']);
    case 'locked':
      await QuestTheater.setVideoAspectLock(cmd['value']);
    case 'strength':
      QuestTheater.setAmbientStrength(cmd['value'], save: cmd['save']);
    case 'width':
      QuestTheater.setFeatherWidth(cmd['value'], save: cmd['save']);
  }
  return null;
}

Widget ambientControls(
  BuildContext context,
  VoidCallback close, {
  void Function(WindowData)? send,
}) {
  void update(String op, Object value, {bool save = false}) {
    if (send != null) {
      send({'op': op, 'value': value, 'save': save});
    } else {
      _apply({'op': op, 'value': value, 'save': save});
    }
  }

  return Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      title: const Text('环境光'),
      actions: [
        IconButton(
          onPressed: close,
          tooltip: '关闭窗口',
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    body: ListView(
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: QuestTheater.ambient,
          builder: (_, enabled, _) => SwitchListTile(
            title: const Text('视频环境光'),
            value: enabled,
            onChanged: (v) => update('enabled', v),
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: QuestTheater.lockVideoAspect,
          builder: (_, locked, _) => SwitchListTile(
            title: const Text('同步锁定长宽比'),
            value: locked,
            onChanged: (v) => update('locked', v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            '建议开启。仅在开启环境光时锁定视频比例。',
            softWrap: true,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        ValueListenableBuilder<int>(
          valueListenable: QuestTheater.ambientStrength,
          builder: (_, level, _) => SettingsSliderTile(
            title: const Text('发散强度'),
            value: level.toDouble(),
            valueLabel: '$level%',
            min: 0,
            max: 100,
            divisions: 100,
            onChanged: (v) => update('strength', v),
            onChangeEnd: (value) => update('strength', value, save: true),
          ),
        ),
        ValueListenableBuilder<double>(
          valueListenable: QuestTheater.featherWidth,
          builder: (_, width, _) => SettingsSliderTile(
            title: const Text('羽化范围'),
            value: width,
            valueLabel: '${width.toStringAsFixed(1)}%',
            min: 0,
            max: 6,
            divisions: 60,
            onChanged: (v) => update('width', v),
            onChangeEnd: (value) => update('width', value, save: true),
          ),
        ),
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('羽化范围按画面短边的百分比计算，仅在非影院模式下生效。调高强度可扩大荧幕周围的光晕，并增强影院内的反射光。'),
        ),
      ],
    ),
  );
}
