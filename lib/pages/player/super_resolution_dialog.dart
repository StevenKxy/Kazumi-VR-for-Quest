import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/connected_button_group.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/utils/constants.dart';

typedef SuperResolutionSelection = (SuperResolutionMode, SuperResolutionShader);

class SuperResolutionDialog extends StatefulWidget {
  const SuperResolutionDialog({
    super.key,
    this.onFinish,
    required this.mode,
    required this.shader,
  });

  final ValueChanged<SuperResolutionSelection?>? onFinish;
  final SuperResolutionMode mode;
  final SuperResolutionShader shader;

  @override
  State<SuperResolutionDialog> createState() => _SuperResolutionDialogState();
}

class _SuperResolutionDialogState extends State<SuperResolutionDialog> {
  late SuperResolutionMode _mode = widget.mode;
  late SuperResolutionShader _shader = widget.shader;

  void _finish(SuperResolutionSelection? selection) {
    final callback = widget.onFinish;
    if (callback != null) {
      callback(selection);
    } else {
      Navigator.of(context).pop(selection);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttonStyle = StateActionButton.styleOf(context);
    final size = MediaQuery.sizeOf(context);
    final compact = size.height < LayoutBreakpoint.compact['height']!;
    final sideBySide =
        compact &&
        size.width >= LayoutBreakpoint.compact['width']! &&
        SuperResolutionShader.selectable;

    final modeGroup = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupHeader(
          title: '档位',
          entries: [
            for (final mode in SuperResolutionMode.values)
              if (mode.description != null) (mode.label, mode.description!),
          ],
        ),
        const SizedBox(height: 8),
        ConnectedButtonGroup<SuperResolutionMode>(
          color: colors.surfaceContainerHighest,
          segments: [
            for (final mode in SuperResolutionMode.values)
              ButtonSegment(value: mode, label: Text(mode.label)),
          ],
          selected: _mode,
          onSelected: (mode) => setState(() => _mode = mode),
        ),
        _SelectionWarning(
          visible: QuestTheater.enabled || _mode == SuperResolutionMode.quality,
          message: QuestTheater.enabled
              ? questSuperResolutionHint
              : '图形性能不足时可能卡顿',
        ),
      ],
    );
    final shaderGroup = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupHeader(
          title: '着色器',
          entries: [
            for (final shader in SuperResolutionShader.values)
              (shader.label, shader.description),
          ],
        ),
        const SizedBox(height: 8),
        ConnectedButtonGroup<SuperResolutionShader>(
          color: colors.surfaceContainerHighest,
          segments: [
            for (final shader in SuperResolutionShader.values)
              ButtonSegment(value: shader, label: Text(shader.label)),
          ],
          selected: _shader,
          onSelected: (shader) => setState(() => _shader = shader),
        ),
        _SelectionWarning(
          visible:
              Platform.isAndroid && _shader == SuperResolutionShader.compute,
          message: '仅较新的 Android 设备支持',
        ),
      ],
    );

    final groups = sideBySide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 24,
            children: [
              Expanded(child: modeGroup),
              Expanded(child: shaderGroup),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              modeGroup,
              if (SuperResolutionShader.selectable) ...[
                const SizedBox(height: 20),
                shaderGroup,
              ],
            ],
          );
    final actions = [
      TextButton(
        style: buttonStyle,
        onPressed: () => _finish(null),
        child: const Text('取消'),
      ),
      FilledButton(
        style: buttonStyle,
        onPressed: () => _finish((_mode, _shader)),
        child: const Text('应用'),
      ),
    ];

    if (widget.onFinish != null) {
      return Material(
        color: colors.surfaceContainerHigh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 12),
            MaterialBottomSheetHeader(
              title: '超分辨率',
              onClose: () => _finish(null),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: groups,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ),
          ],
        ),
      );
    }

    return AlertDialog(
      constraints: BoxConstraints(
        minWidth: 280,
        maxWidth: sideBySide ? 560 : 440,
      ),
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: colors.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      clipBehavior: Clip.antiAlias,
      scrollable: true,
      iconPadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      icon: compact
          ? null
          : Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.onPrimaryContainer,
                  size: 28,
                ),
              ),
            ),
      titlePadding: EdgeInsets.fromLTRB(24, compact ? 24 : 16, 24, 0),
      title: Text(
        '超分辨率',
        textAlign: compact ? TextAlign.start : TextAlign.center,
      ),
      titleTextStyle: theme.textTheme.headlineSmall?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w600,
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      content: SizedBox(width: sideBySide ? 512 : 392, child: groups),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      actionsOverflowButtonSpacing: 8,
      actions: actions,
    );
  }
}

class _SelectionWarning extends StatelessWidget {
  const _SelectionWarning({required this.visible, required this.message});

  final bool visible;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: visible
          ? Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Row(
                spacing: 8,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.entries});

  final String title;
  final List<(String, String)> entries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        SectionHeader(title: Text(title)),
        const SizedBox(width: 4),
        Tooltip(
          triggerMode: TooltipTriggerMode.tap,
          mouseCursor: SystemMouseCursors.help,
          positionDelegate: _richTooltipPosition,
          showDuration: const Duration(seconds: 5),
          constraints: const BoxConstraints(maxWidth: 312),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            boxShadow: kElevationToShadow[3],
          ),
          richMessage: TextSpan(
            children: [
              for (final (index, (label, description)) in entries.indexed) ...[
                if (index > 0)
                  const TextSpan(text: '\n\n', style: TextStyle(fontSize: 6)),
                TextSpan(
                  text: '$label\n',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
                TextSpan(
                  text: description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          child: SizedBox.square(
            dimension: 32,
            child: Icon(
              Icons.help_outline_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

// Compose rich tooltip placement: start-aligned, above the anchor if it fits.
Offset _richTooltipPosition(TooltipPositionContext context) {
  const spacing = 4.0;
  final anchor = Rect.fromCenter(
    center: context.target,
    width: context.targetSize.width,
    height: context.targetSize.height,
  );
  final size = context.tooltipSize;
  var x = anchor.left;
  if (x + size.width > context.overlaySize.width) {
    x = anchor.right - size.width;
  }
  var y = anchor.top - size.height - spacing;
  if (y < 0) {
    y = anchor.bottom + spacing;
  }
  return Offset(x, y);
}
