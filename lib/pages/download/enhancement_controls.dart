import 'package:flutter/material.dart';
import 'package:kazumi/bean/widget/connected_button_group.dart';

const downloadPostProcessing = {0: '无', 2: '效率', 3: '强'};
const enhancementHeights = {1080: '1K', 1440: '2K', 2160: '4K'};

class DownloadQualityOptions extends StatelessWidget {
  const DownloadQualityOptions({
    super.key,
    required this.quality,
    required this.mode,
    required this.onQualityChanged,
    required this.onModeChanged,
  });

  final int quality;
  final int mode;
  final ValueChanged<int> onQualityChanged;
  final ValueChanged<int> onModeChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _choiceRow('优化输出', enhancementHeights, quality, onQualityChanged),
        Text(
          '下载完成后生成指定分辨率的优化文件，不会改变下载源画质。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        _choiceRow('后处理', downloadPostProcessing, mode, onModeChanged),
      ],
    ),
  );
}

Widget _choiceRow(
  String label,
  Map<int, String> choices,
  int value,
  ValueChanged<int> onChanged,
) => Row(
  children: [
    SizedBox(width: 72, child: Text(label)),
    Expanded(
      child: ConnectedButtonGroup<int>(
        segments: [
          for (final entry in choices.entries)
            ButtonSegment(value: entry.key, label: Text(entry.value)),
        ],
        selected: value,
        onSelected: onChanged,
      ),
    ),
  ],
);
