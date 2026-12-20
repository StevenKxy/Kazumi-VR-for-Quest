import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

Future<void> showRecenterSettings(BuildContext context) async {
  final initial = await QuestTheater.channel.invokeListMethod<double>(
    'beginCenterPreview',
  );
  if (initial == null) return;
  var save = false;
  try {
    if (!context.mounted) return;
    save =
        await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          useSafeArea: false,
          builder: (dialog) {
            void close() => Navigator.of(dialog).pop(false);
            return Stack(
              fit: StackFit.expand,
              children: [
                const _ScreenPreview(),
                QuestSidePanel(
                  onClose: close,
                  binding: WindowBinding.page(
                    QuestPanelKind.recenter,
                    data: {'initial': initial},
                    action: (cmd) async {
                      if (!dialog.mounted) return null;
                      if (cmd['op'] == 'save') Navigator.of(dialog).pop(true);
                      if (cmd['op'] == 'preview')
                        await QuestTheater.channel.invokeMethod<void>(
                          'previewCenter',
                          cmd['values'],
                        );
                      return null;
                    },
                  ),
                ),
              ],
            );
          },
        ) ??
        false;
  } finally {
    await QuestTheater.channel.invokeMethod<void>('finishCenterPreview', save);
  }
}

class _ScreenPreview extends StatelessWidget {
  const _ScreenPreview();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      child: Container(
        margin: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(color: colors.primary, width: 2),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Divider(color: colors.outlineVariant),
            VerticalDivider(color: colors.outlineVariant),
            Icon(Icons.gps_fixed_rounded, size: 44, color: colors.primary),
            Align(
              alignment: const Alignment(0, -.7),
              child: Text('荧幕预览', style: theme.textTheme.headlineSmall),
            ),
          ],
        ),
      ),
    );
  }
}

class RecenterControls extends StatefulWidget {
  const RecenterControls({
    this.preview,
    required this.initial,
    required this.cancel,
    required this.save,
  });

  final ValueChanged<List<double>>? preview;
  final List<double> initial;
  final VoidCallback cancel;
  final VoidCallback save;

  @override
  State<RecenterControls> createState() => RecenterControlsState();
}

class RecenterControlsState extends State<RecenterControls> {
  late double distance = widget.initial[0];
  late double pitch = widget.initial[1];
  late double roll = widget.initial[2];

  void _update(VoidCallback change) {
    setState(change);
    if (widget.preview != null) {
      widget.preview!([distance, pitch, roll]);
      return;
    }
    unawaited(
      QuestTheater.channel.invokeMethod<void>('previewCenter', [
        distance,
        pitch,
        roll,
      ]),
    );
  }

  void _reset() => _update(() {
    distance = 2.4;
    pitch = 0;
    roll = 0;
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('视线回正'),
      leading: CloseButton(onPressed: widget.cancel),
    ),
    body: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        SettingsSliderTile(
          title: const Text('观看距离'),
          valueLabel: '${distance.toStringAsFixed(2)} 米',
          value: distance,
          min: 1.5,
          max: 3,
          divisions: 150,
          decimals: 2,
          onChanged: (value) => _update(() => distance = value),
        ),
        SettingsSliderTile(
          title: const Text('俯仰角'),
          valueLabel: '${pitch.round()}°',
          value: pitch,
          min: -30,
          max: 30,
          divisions: 60,
          onChanged: (value) => _update(() => pitch = value),
        ),
        SettingsSliderTile(
          title: const Text('荧幕旋转'),
          valueLabel: '${roll.round()}°',
          value: roll,
          min: 0,
          max: 360,
          divisions: 360,
          onChanged: (value) => _update(() => roll = value),
        ),
        Text(
          '以回正时的头显朝向为基准。俯仰角为正时荧幕上移。旋转沿视线方向顺时针进行。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    bottomNavigationBar: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          TextButton(onPressed: _reset, child: const Text('恢复默认')),
          const Spacer(),
          TextButton(onPressed: widget.cancel, child: const Text('取消')),
          const SizedBox(width: 8),
          FilledButton(onPressed: widget.save, child: const Text('保存')),
        ],
      ),
    ),
  );
}
