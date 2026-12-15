import 'package:flutter/material.dart';

class ControllerGuide extends StatefulWidget {
  const ControllerGuide({super.key, this.onComplete});

  final VoidCallback? onComplete;

  @override
  State<ControllerGuide> createState() => _ControllerGuideState();
}

class _ControllerGuideState extends State<ControllerGuide> {
  static const lessons = [
    (
      '01_trigger_a',
      '点击与拖动',
      '指向目标，轻扣扳机或按 A 键。按住并移动手柄可拖动滑块。推摇杆可以滚动页面，在播放画面上上下推可调节音量。',
    ),
    (
      '02_thumbstick_double',
      '视线回正',
      '面向希望放置荧幕的方向，双击同一手柄的摇杆中键。倒计时 2 秒后回正。可在「设置 → 视线回正」中预览并调整距离、俯仰角和旋转角。',
    ),
    ('03_b_button', '返回与关闭', '将指针移到目标窗口上，按 B 键返回上一页。在悬浮窗口的首页按 B 键可以关闭窗口。'),
    (
      '04_window_rotation',
      '移动与旋转',
      '指向窗口任意位置，按住侧键。移动或转动手柄，窗口会跟着移动、倾斜或旋转。松开侧键确认。',
    ),
    ('05_screen_distance', '调整远近', '按住侧键，向前推摇杆把窗口推远，向后拉摇杆把窗口拉近。'),
    ('06_uniform_scale', '等比缩放', '按住侧键，向右推摇杆放大窗口，向左推缩小窗口。'),
    ('07_free_resize', '调整宽高', '将指针移到窗口外侧的角标，按住扳机或 A 键拖动。白框显示调整后的范围，松开后应用。'),
    ('08_yaw', '左右转向', '按住扳机或 A 键，左右拖动窗口左边或右边的白条，让窗口绕中心竖轴转动。'),
    ('09_pitch', '上下俯仰', '按住扳机或 A 键，上下拖动窗口上边或下边的白条，让窗口向上或向下倾斜。'),
    (
      '10_floating_windows',
      '悬浮窗口',
      '播放源、选集与评论、番剧资料、弹幕设置及超分辨率可独立展开。窗口按右、左、上、下排列，能单独移动和关闭。打开第五个时会关闭最早的窗口。',
    ),
    (
      '11_floating_danmaku',
      '悬浮弹幕',
      '在弹幕设置中切换画面内弹幕和悬浮弹幕。前移距离从 0% 到 100% 对应荧幕前方 0 到 40 厘米。',
    ),
    (
      '',
      '快速切换观看环境',
      '同时按下右手柄的扳机、侧键、A 和 B，在彩透和上次使用的背景之间切换。全部松开后可再次切换。默认背景为湖畔星夜，重启后沿用上次的观看环境。',
    ),
    ('', '曲面与平面', '点击播放控件右上角的荧幕按钮切换曲面和平面。悬浮窗口始终为平面。退出播放后主窗口恢复平面，下次播放沿用上次选择。'),
  ];
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final (asset, title, description) = lessons[index];
    final theme = Theme.of(context);
    final visual = asset.isEmpty
        ? Center(
            child: Icon(
              index == lessons.length - 1
                  ? Icons.panorama_wide_angle_outlined
                  : Icons.panorama_rounded,
              size: 88,
              color: theme.colorScheme.primary,
            ),
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Image.asset(
              'assets/readme/$asset.gif',
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          );
    final explanation = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        Text(description, style: theme.textTheme.bodyLarge),
        const SizedBox(height: 16),
        Row(
          children: [
            IconButton.filledTonal(
              tooltip: '上一项',
              onPressed: index == 0 ? null : () => setState(() => index--),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('${index + 1} / ${lessons.length}'),
            ),
            IconButton.filledTonal(
              tooltip: index == lessons.length - 1 ? '重新观看' : '下一项',
              onPressed: () {
                setState(() => index = (index + 1) % lessons.length);
                if (index == lessons.length - 1) widget.onComplete?.call();
              },
              icon: Icon(
                index == lessons.length - 1
                    ? Icons.replay_rounded
                    : Icons.chevron_right_rounded,
              ),
            ),
          ],
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, size) {
        final wide = size.maxWidth >= 480;
        final image = SizedBox(
          width: wide ? (size.maxWidth * .43).clamp(160, 380).toDouble() : 240,
          child: AspectRatio(aspectRatio: 4 / 3, child: visual),
        );
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: wide
                ? Row(
                    children: [
                      image,
                      const SizedBox(width: 24),
                      Expanded(child: explanation),
                    ],
                  )
                : Column(
                    children: [image, const SizedBox(height: 12), explanation],
                  ),
          ),
        );
      },
    );
  }
}
