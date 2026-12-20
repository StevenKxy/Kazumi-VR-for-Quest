import 'package:kazumi/pages/settings/danmaku/danmaku_window.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';

import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/widget/connected_tabs.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/pages/settings/danmaku/danmaku_ch_convert_tile.dart';
import 'package:kazumi/pages/settings/danmaku/danmaku_shield_settings_sheet.dart';
import 'package:kazumi/pages/settings/danmaku/danmaku_time_offset_sheet.dart';
import 'package:kazumi/pages/settings/danmaku/quest_danmaku_tile.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/services/storage/storage.dart';

enum _DanmakuSettingsDestination {
  timeOffset,
  shield,
}

Future<void> showDanmakuSettingsSheet({
  required BuildContext context,
  required DanmakuController danmakuController,
  required VoidCallback onUpdateDanmakuSpeed,
  VoidCallback? onTimelineOffsetChanged,
}) async {
  final destination =
      await showAdaptiveBottomSheet<_DanmakuSettingsDestination>(
    context: context,
    builder: (context) {
      return DanmakuSettingsSheet(
        danmakuController: danmakuController,
        onUpdateDanmakuSpeed: onUpdateDanmakuSpeed,
      );
    },
  );

  if (!context.mounted || destination == null) return;
  await showAdaptiveBottomSheet<void>(
    context: context,
    builder: (context) => switch (destination) {
      _DanmakuSettingsDestination.shield => const DanmakuShieldSettingsSheet(),
      _DanmakuSettingsDestination.timeOffset => DanmakuTimeOffsetSheet(
          onTimelineOffsetChanged: onTimelineOffsetChanged,
        ),
    },
  );
}

class DanmakuSettingsSheet extends StatefulWidget {
  final DanmakuController? danmakuController;
  final WindowData? data;
  final Future<dynamic> Function(WindowData)? send;
  const DanmakuSettingsSheet.window(this.data,this.send,this.onClose,{super.key}):danmakuController=null,onTimelineOffsetChanged=null,onUpdateDanmakuSpeed=null;
  final VoidCallback? onUpdateDanmakuSpeed;

  final VoidCallback? onClose;
  final VoidCallback? onTimelineOffsetChanged;

  const DanmakuSettingsSheet({
    super.key, this.data,this.send,
    this.onClose,
    this.onTimelineOffsetChanged,
    required this.danmakuController,
    required this.onUpdateDanmakuSpeed,
  });

  @override
  State<DanmakuSettingsSheet> createState() => _DanmakuSettingsSheetState();
}

class _DanmakuSettingsSheetState extends State<DanmakuSettingsSheet> {
  // The slider uses stored duration, before playback speed scales it.
  late double _duration;
  late double _borderSize;

  late final remote = widget.data == null ? null : DanmakuMirror(widget.data!,widget.send!);
  late final prefs = DanmakuPreferences.window(remote);
  DanmakuOption get _option => remote?.option ?? widget.danmakuController!.option;

  @override
  void didUpdateWidget(DanmakuSettingsSheet oldWidget){
    super.didUpdateWidget(oldWidget);
    if(widget.data != oldWidget.data) remote?.syncRules(widget.data!['rules']);
  }

  @override
  void dispose(){
    remote?.changes.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _borderSize = prefs.getSetting(SettingsKeys.danmakuBorderSize);
    _duration = prefs.getSetting(SettingsKeys.danmakuDuration);
  }

  void _open(_DanmakuSettingsDestination destination) {
    final navigator = Navigator.of(context);
    if (widget.onClose == null) {
      navigator.pop(destination);
      return;
    }
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => switch (destination) {
        _DanmakuSettingsDestination.shield => DanmakuShieldSettingsSheet(remote:remote),
        _DanmakuSettingsDestination.timeOffset => DanmakuTimeOffsetSheet(
          prefs:prefs, onTimelineOffsetChanged: widget.onTimelineOffsetChanged,
        ),
      },
    )).then((_){if(mounted)setState((){});});
  }

  void _applyOption(DanmakuOption option) {
    setState((){
      if(remote!=null){remote!.option=option;}else{widget.danmakuController!.updateOption(option);}
    });
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          MaterialBottomSheetHeader(
            title: '弹幕设置',
            onClose: widget.onClose ?? () => Navigator.of(context).pop(),
          ),
          const ConnectedTabs(
              padding: materialBottomSheetTabsPadding, labels: ['外观', '播放']),
          Expanded(
              child: TabBarView(children: [
            ListView(
              key: const PageStorageKey('danmaku-appearance'),
              padding: materialBottomSheetContentPadding,
              children: [
                ContentSection.group(title: '显示效果', children: [
                  if (QuestTheater.enabled) ...[
                    QuestDanmakuTile(prefs:prefs),
                    SettingsTile.switchTile(
                      title: const Text('弹幕描边'),
                      initialValue: _option.strokeWidth > 0,
                      onToggle: (next) {
                        final enabled = next ?? _option.strokeWidth == 0;
                        _applyOption(_option.copyWith(strokeWidth: enabled ? _borderSize : 0));
                        prefs.putSetting(SettingsKeys.danmakuBorder, enabled);
                      },
                    ),
                    if (_option.strokeWidth > 0)
                      SettingsSliderTile(
                        title: const Text('描边粗细'),
                        value: _borderSize,
                        valueLabel: _borderSize.toStringAsFixed(1),
                        min: .1, max: 3, divisions: 29, decimals: 1,
                        onChanged: (value) {
                          _borderSize = (value * 10).round() / 10;
                          _applyOption(_option.copyWith(strokeWidth: _borderSize));
                          prefs.putSetting(SettingsKeys.danmakuBorderSize, _borderSize);
                        },
                      ),
                    SettingsSliderTile(
                      title: const Text('字体字重'),
                      value: _option.fontWeight.toDouble().clamp(1,9),
                      valueLabel: '${_option.fontWeight}',
                      min: 1, max: 9, divisions: 8,
                      onChanged: (value) {
                        _applyOption(_option.copyWith(fontWeight: value.round()));
                        prefs.putSetting(SettingsKeys.danmakuFontWeight, value.round());
                      },
                    ),
                  ],
                  SettingsSliderTile(
                    title: Text('字体大小'),
                    value: _option.fontSize,
                    min: 10,
                    max: 48,
                    valueLabel: '${_option.fontSize.floor()}',
                    onChanged: (value) {
                      final fontSize = value.floorToDouble();
                      _applyOption(_option.copyWith(fontSize: fontSize));
                      prefs.putSetting<double>(
                          SettingsKeys.danmakuFontSize, fontSize);
                    },
                  ),
                  SettingsSliderTile(
                    title: Text('不透明度'),
                    value: _option.opacity,
                    min: 0.1,
                    max: 1,
                    inputScale: 100,
                    valueLabel: '${(_option.opacity * 100).round()}%',
                    onChanged: (value) {
                      _applyOption(_option.copyWith(opacity: value));
                      prefs.putSetting<double>(SettingsKeys.danmakuOpacity,
                          double.parse(value.toStringAsFixed(2)));
                    },
                  ),
                  SettingsSliderTile(
                    title: Text('显示区域'),
                    value: _option.area,
                    min: 0,
                    max: 1,
                    divisions: 100,
                    inputScale: 100,
                    valueLabel: '${(_option.area * 100).round()}%',
                    onChanged: (value) {
                      _applyOption(_option.copyWith(area: value));
                      prefs.putSetting<double>(
                          SettingsKeys.danmakuArea, value);
                    },
                  ),
                  SettingsSliderTile(
                    title: Text('行间距'),
                    value: _option.lineHeight,
                    min: 0,
                    max: 3,
                    divisions: 30,
                    decimals: 1,
                    valueLabel: _option.lineHeight.toStringAsFixed(1),
                    onChanged: (value) {
                      final lineHeight = double.parse(value.toStringAsFixed(1));
                      _applyOption(_option.copyWith(lineHeight: lineHeight));
                      prefs.putSetting<double>(
                          SettingsKeys.danmakuLineHeight, lineHeight);
                    },
                  ),
                ]),
                const SizedBox(height: 24),
                ContentSection(
                  title: '弹幕类型',
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    _typeChip('滚动', !_option.hideScroll, (show) {
                      _applyOption(_option.copyWith(hideScroll: !show));
                      prefs.putSetting<bool>(
                          SettingsKeys.danmakuScroll, show);
                    }),
                    _typeChip('顶部', !_option.hideTop, (show) {
                      _applyOption(_option.copyWith(hideTop: !show));
                      prefs.putSetting<bool>(SettingsKeys.danmakuTop, show);
                    }),
                    _typeChip('底部', !_option.hideBottom, (show) {
                      _applyOption(_option.copyWith(hideBottom: !show));
                      prefs.putSetting<bool>(
                          SettingsKeys.danmakuBottom, show);
                    }),
                  ]),
                ),
              ],
            ),
            ListView(
              key: const PageStorageKey('danmaku-playback'),
              padding: materialBottomSheetContentPadding,
              children: [
                ContentSection.group(title: '速度', children: [
                  SettingsSliderTile(
                    title: Text('停留时间'),
                    value: _duration,
                    min: 2,
                    max: 16,
                    divisions: 14,
                    valueLabel: '${_duration.round()} 秒',
                    onChanged: (value) {
                      final duration = value.roundToDouble();
                      setState(() => _duration = duration);
                      prefs.putSetting<double>(
                          SettingsKeys.danmakuDuration, duration);
                      widget.onUpdateDanmakuSpeed?.call();
                    },
                  ),
                  SettingsTile.switchTile(
                    onToggle: (value) {
                      bool followSpeed = value ??
                          !prefs.getSetting<bool>(
                              SettingsKeys.danmakuFollowSpeed);
                      prefs.putSetting<bool>(
                          SettingsKeys.danmakuFollowSpeed, followSpeed);
                      widget.onUpdateDanmakuSpeed?.call();
                      setState(() {});
                    },
                    title: Text('跟随视频倍速'),
                    initialValue: prefs.getSetting<bool>(
                        SettingsKeys.danmakuFollowSpeed),
                  ),
                ]),
                const SizedBox(height: 24),
                ContentSection.group(title: '校准与过滤', children: [
                  DanmakuChConvertTile(prefs:prefs),
                  SettingsTile(
                    leading: Icons.sync_rounded,
                    title: const Text('时间校准'),
                    description: Text(formatDanmakuTimeOffset(
                      normalizeDanmakuTimeOffset(prefs.getSetting<double>(
                          SettingsKeys.danmakuTimeOffset)),
                    )),
                    onPressed: (_) => _open(_DanmakuSettingsDestination.timeOffset),
                  ),
                  SettingsTile(
                    leading: Icons.filter_alt_outlined,
                    title: const Text('屏蔽规则'),
                    description: const Text('关键词与正则表达式'),
                    onPressed: (_) => _open(_DanmakuSettingsDestination.shield),
                  ),
                ]),
              ],
            ),
          ])),
        ],
      ),
    );
  }

  Widget _typeChip(String label, bool selected, ValueChanged<bool> onSelected) {
    return FilterChip(
        label: Text(label), selected: selected, onSelected: onSelected);
  }
}
