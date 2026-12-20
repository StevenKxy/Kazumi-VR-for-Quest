import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/connected_tabs.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/tonal_card.dart';
import 'package:kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:kazumi/pages/player/player_controller.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:mobx/mobx.dart' show runInAction;

void showVideoDetailsSheet(
  BuildContext context, {
  required PlayerController playerController,
}) {
  showAdaptiveBottomSheet<void>(
    context: context,
    maxHeightFactor: 0.86,
    compactLandscapeMaxHeightFactor: 0.95,
    builder: (context) => VideoDetailsSheet(playerController: playerController),
  );
}

class _LogEntry {
  const _LogEntry({
    required this.raw,
    required this.level,
    required this.prefix,
    required this.message,
  });

  static final RegExp _pattern = RegExp(
    r'^PlayerLog\(prefix: (.*?), level: (.*?), text: (.*)\)$',
    dotAll: true,
  );

  factory _LogEntry.parse(String raw) {
    final match = _pattern.firstMatch(raw);
    if (match == null) {
      return _LogEntry(raw: raw, level: '', prefix: '', message: raw);
    }
    return _LogEntry(
      raw: raw,
      level: match.group(2)!.trim(),
      prefix: match.group(1)!.trim(),
      message: match.group(3)!.trim(),
    );
  }

  final String raw;
  final String level;
  final String prefix;
  final String message;

  bool get isProblem => level == 'fatal' || level == 'error' || level == 'warn';
}

WindowBinding detailsBinding(PlayerController player) {
  final d = player.debug;
  return WindowBinding(QuestPanelKind.details,
    () => {
      'url': player.videoUrl,
      'width': d.playerWidth,
      'height': d.playerHeight,
      'video': d.playerVideoParams,
      'audio': d.playerAudioParams,
      'playlist': d.playerPlaylist,
      'at': d.playerAudioTracks,
      'vt': d.playerVideoTracks,
      'ab': d.playerAudioBitrate,
      'vb': d.playerVideoBitrate,
      'count': d.playerLog.length,
      'first': d.playerLog.firstOrNull,
      'last': d.playerLog.lastOrNull,
    },
    (cmd) async => d.playerLog
        .skip((cmd['from'] as int).clamp(0, d.playerLog.length))
        .toList(),
  );
}

class WindowDetails extends StatefulWidget {
  const WindowDetails(this.data, this.action, this.close, {super.key});
  final WindowData data;
  final Future<dynamic> Function(WindowData) action;
  final VoidCallback close;
  @override
  State<WindowDetails> createState() => _WindowDetailsState();
}

class _WindowDetailsState extends State<WindowDetails> {
  final debug = PlayerDebugController();
  bool reading = false;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(WindowDetails old) {
    super.didUpdateWidget(old);
    if (old.data['first'] != widget.data['first'] ||
        old.data['count'] > widget.data['count'] ||
        (old.data['count'] == widget.data['count'] &&
            old.data['last'] != widget.data['last'])) {
      generation++;
      runInAction(() => debug.playerLog.clear());
    }
    _sync();
  }

  void _sync() {
    final data = widget.data;
    runInAction(() {
      debug.playerWidth = data['width'];
      debug.playerHeight = data['height'];
      debug.playerVideoParams = data['video'];
      debug.playerAudioParams = data['audio'];
      debug.playerPlaylist = data['playlist'];
      debug.playerAudioTracks = data['at'];
      debug.playerVideoTracks = data['vt'];
      debug.playerAudioBitrate = data['ab'];
      debug.playerVideoBitrate = data['vb'];
    });
    _read();
  }

  Future<void> _read() async {
    if (reading) return;
    reading = true;
    try {
      while (mounted && debug.playerLog.length < widget.data['count']) {
        final version = generation;
        final rows = await widget.action({
          'op': 'logs',
          'from': debug.playerLog.length,
        });
        if (!mounted || rows == null) return;
        if (generation != version) continue;
        if (rows.isEmpty) return;
        runInAction(() => debug.playerLog.addAll(List<String>.from(rows)));
      }
    } finally {
      reading = false;
    }
  }

  @override
  Widget build(BuildContext context) => VideoDetailsSheet(
    playerController: null,
    debug: debug,
    url: widget.data['url'],
    onClose: widget.close,
  );
}

class VideoDetailsSheet extends StatefulWidget {
  const VideoDetailsSheet({
    super.key,
    required this.playerController,
    this.debug,
    this.url,
    this.onClose,
  });

  final VoidCallback? onClose;

  final PlayerController? playerController;
  final PlayerDebugController? debug;
  final String? url;

  @override
  State<VideoDetailsSheet> createState() => _VideoDetailsSheetState();
}

class _VideoDetailsSheetState extends State<VideoDetailsSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 2,
    vsync: this,
  );
  final ScrollController _logScrollController = ScrollController();
  bool _logInitialScrollDone = false;
  int _lastLogCount = 0;

  PlayerDebugController get currentDebug =>
      widget.debug ?? widget.playerController!.debug;

  @override
  void dispose() {
    _tabController.dispose();
    _logScrollController.dispose();
    super.dispose();
  }

  void _copyToClipboard(BuildContext context, String value) {
    Clipboard.setData(ClipboardData(text: value));
    KazumiDialog.showToast(message: '已复制到剪贴板', context: context);
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            children: [
              MaterialBottomSheetHeader(
                title: '播放信息',
                onClose: widget.onClose ?? () => Navigator.of(context).pop(),
              ),
              ConnectedTabs(
                padding: materialBottomSheetTabsPadding,
                controller: _tabController,
                labels: const ['概览', '日志'],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [_buildStatusTab(context), _buildLogTab(context)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusTab(BuildContext context) {
    return Observer(
      builder: (context) {
        final debug = currentDebug;
        final theme = Theme.of(context);
        final resolution = debug.playerWidth > 0 && debug.playerHeight > 0
            ? '${debug.playerWidth} × ${debug.playerHeight}'
            : '等待画面';
        return ListView(
          key: const PageStorageKey('video-details-overview'),
          padding: materialBottomSheetContentPadding,
          children: [
            ContentSection(
              title: '画面与声音',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(resolution, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _metric(
                          context,
                          '视频码率',
                          debug.playerVideoBitrate,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _metric(
                          context,
                          '音频码率',
                          debug.playerAudioBitrate,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            ContentSection.group(
              title: '媒体',
              children: [
                _statusField(
                  context,
                  '媒体地址',
                  widget.url ?? widget.playerController!.videoUrl,
                  compact: true,
                ),
                _statusField(
                  context,
                  '播放列表',
                  debug.playerPlaylist,
                  compact: true,
                ),
              ],
            ),
            const SizedBox(height: 24),
            ContentSection.group(
              title: '技术信息',
              children: [
                ExpansionTile(
                  key: const PageStorageKey('video-parameters'),
                  title: const Text('视频参数'),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    _statusField(context, '编码参数', debug.playerVideoParams),
                    _statusField(context, '轨道', debug.playerVideoTracks),
                  ],
                ),
                ExpansionTile(
                  key: const PageStorageKey('audio-parameters'),
                  title: const Text('音频参数'),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  children: [
                    _statusField(context, '编码参数', debug.playerAudioParams),
                    _statusField(context, '轨道', debug.playerAudioTracks),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _metric(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(value.isEmpty ? '—' : value, style: theme.textTheme.titleMedium),
      ],
    );
  }

  Widget _statusField(
    BuildContext context,
    String label,
    String value, {
    bool compact = false,
  }) {
    return ListTile(
      title: Text(label),
      subtitle: Text(
        value.isEmpty ? '尚未获取' : value,
        maxLines: compact ? 2 : null,
        overflow: compact ? TextOverflow.ellipsis : null,
      ),
      trailing: value.isEmpty
          ? null
          : IconButton(
              tooltip: '复制$label',
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              onPressed: () => _copyToClipboard(context, value),
            ),
      onTap: value.isEmpty ? null : () => _copyToClipboard(context, value),
    );
  }

  // Follow new logs only while the user stays near the bottom.
  void _scheduleLogAutoScroll(int logCount) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_logScrollController.hasClients) {
        return;
      }
      final position = _logScrollController.position;
      if (!_logInitialScrollDone) {
        _logInitialScrollDone = true;
        _lastLogCount = logCount;
        position.jumpTo(position.maxScrollExtent);
        return;
      }
      if (logCount != _lastLogCount) {
        _lastLogCount = logCount;
        if (position.maxScrollExtent - position.pixels < 120) {
          position.jumpTo(position.maxScrollExtent);
        }
      }
    });
  }

  Widget _buildLogTab(BuildContext context) {
    final theme = Theme.of(context);
    return Observer(
      builder: (context) {
        final logs = currentDebug.playerLog;
        _scheduleLogAutoScroll(logs.length);
        return Padding(
          padding: materialBottomSheetContentPadding,
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    '${logs.length} 条记录',
                    style: theme.textTheme.labelMedium,
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: logs.isEmpty
                        ? null
                        : () => _copyToClipboard(context, logs.join('\n')),
                    icon: const Icon(Icons.content_copy_rounded, size: 18),
                    label: const Text('复制全部'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: TonalCard(
                  child: logs.isEmpty
                      ? const GeneralEmptyState(
                          icon: Icons.receipt_long_rounded,
                          title: '还没有运行日志',
                          compact: true,
                        )
                      : ListView.builder(
                          key: const PageStorageKey('videoDetailsLogList'),
                          controller: _logScrollController,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          itemCount: logs.length,
                          itemBuilder: (context, index) => _buildLogRow(
                            context,
                            _LogEntry.parse(logs[index]),
                          ),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLogRow(BuildContext context, _LogEntry entry) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final levelColor = switch (entry.level) {
      'fatal' || 'error' => colorScheme.error,
      'warn' => colorScheme.tertiary,
      'info' || 'status' => colorScheme.primary,
      _ => colorScheme.outline,
    };

    return InkWell(
      onTap: () => _copyToClipboard(context, entry.raw),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: Text.rich(
          TextSpan(
            children: [
              if (entry.level.isNotEmpty)
                TextSpan(
                  text: '${entry.level} ',
                  style: TextStyle(
                    color: levelColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (entry.prefix.isNotEmpty)
                TextSpan(
                  text: '${entry.prefix}  ',
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              TextSpan(
                text: entry.message,
                style: TextStyle(
                  color: entry.isProblem
                      ? colorScheme.onSurface
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            height: 1.4,
            fontFamily: 'monospace',
            fontFamilyFallback: const ['Consolas', 'Menlo', 'Roboto Mono'],
          ),
        ),
      ),
    );
  }
}
