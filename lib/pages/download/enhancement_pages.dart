import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/connected_button_group.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/download/download_widgets.dart';
import 'package:kazumi/pages/menu/route_visibility.dart';
import 'package:kazumi/services/download/download_directory_service.dart';
import 'package:kazumi/services/download/enhancements.dart';
import 'package:kazumi/services/download/quest_library.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/format.dart';

import 'enhancement_controls.dart';

String _jobStatus(Map job) {
  final bytes = formatBytes((job['bytes'] as num? ?? 0).toInt());
  final progress = ((job['progress'] as num? ?? 0) * 100).toStringAsFixed(0);
  final state = switch (job['state']) {
    'ready' => '',
    'failed' => ' · 失败',
    'paused' => ' · 已暂停',
    'running' =>
      job['stage'] == '负载让行' ? ' · 让行 $progress%' : ' · 处理中 $progress%',
    'cancelled' => ' · 已取消',
    _ => ' · 排队中',
  };
  return '$bytes · ${_jobVariant(job)}$state';
}

String _jobVariant(Map job) {
  final height = (job['targetHeight'] as num? ?? 0).toInt();
  final resolution =
      enhancementHeights[height] ?? (height == 0 ? '原尺寸' : '${height}p');
  final mode = (job['mode'] as num? ?? 0).toInt();
  return '$resolution · ${enhancementLabels[mode] ?? '优化'}';
}

class EnhancementTab extends StatefulWidget {
  const EnhancementTab({super.key, required this.controller});
  final DownloadController controller;

  @override
  State<EnhancementTab> createState() => _EnhancementTabState();
}

class _EnhancementTabState extends State<EnhancementTab> {
  final _service = Enhancements.instance;
  final _selected = <String>{};
  final _expanded = <String, bool>{};
  List<DownloadRecord> _sharedRecords = const [];
  bool _busy = false;
  bool _metadataLoading = true;
  bool _fastMode = false;
  Timer? _metadataTimeout;
  TabController? _tabController;
  Animation<double>? _tabAnimation;
  int _metadataRequest = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_readSharedRecords());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false ||
        RouteVisibility.isCoveredOf(context)) {
      if (_fastMode) unawaited(_setFastMode(false));
    }
    final controller = DefaultTabController.of(context);
    if (identical(controller, _tabController)) return;
    _tabController?.removeListener(_onTabChanged);
    _tabAnimation?.removeListener(_onTabChanged);
    _tabController = controller;
    _tabAnimation = controller.animation;
    controller.addListener(_onTabChanged);
    _tabAnimation?.addListener(_onTabChanged);
    _onTabChanged();
  }

  void _onTabChanged() {
    if (!_fastMode) return;
    final controller = _tabController;
    final position = _tabAnimation?.value ?? controller?.index.toDouble() ?? 0;
    if (controller?.index != 2 || position.round() != 2) {
      unawaited(_setFastMode(false));
    }
  }

  Future<void> _setFastMode(bool enabled) async {
    if (_fastMode == enabled) return;
    if (mounted) setState(() => _fastMode = enabled);
    try {
      await _service.setFastMode(enabled);
    } catch (_) {
      if (mounted && enabled) setState(() => _fastMode = false);
      if (enabled) unawaited(_service.setFastMode(false));
    }
  }

  @override
  void dispose() {
    _metadataTimeout?.cancel();
    _tabController?.removeListener(_onTabChanged);
    _tabAnimation?.removeListener(_onTabChanged);
    if (_fastMode) unawaited(_service.setFastMode(false));
    super.dispose();
  }

  Future<void> _readSharedRecords() async {
    final request = ++_metadataRequest;
    _metadataTimeout?.cancel();
    if (!_metadataLoading) setState(() => _metadataLoading = true);
    _metadataTimeout = Timer(const Duration(seconds: 5), () {
      if (mounted && request == _metadataRequest) {
        setState(() => _metadataLoading = false);
      }
    });
    try {
      await _service.refresh();
      if (!mounted || request != _metadataRequest || _service.allJobs.isEmpty)
        return;
      final directory = await QuestLibrary.locate();
      final fallbackRecords = await QuestLibrary.scan(directory);
      if (!mounted || request != _metadataRequest) return;
      for (final record in fallbackRecords) {
        record.bangumiName = '番剧${record.bangumiId}';
      }
      setState(() => _sharedRecords = fallbackRecords);
      final records = await QuestLibrary.resolveMetadata(fallbackRecords);
      if (mounted && request == _metadataRequest) {
        setState(() => _sharedRecords = records);
      }
    } catch (_) {
      // The VR download list and any existing enhancement jobs remain usable.
    } finally {
      if (mounted && request == _metadataRequest) {
        _metadataTimeout?.cancel();
        if (_metadataLoading) setState(() => _metadataLoading = false);
      }
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('操作未完成，请刷新状态后重试')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    await _setFastMode(false);
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AddEnhancementPage(controller: widget.controller),
      ),
    );
    if (!mounted) return;
    _selected.clear();
    unawaited(_readSharedRecords());
  }

  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) {
      final sourceInfo = <String, _EpisodeSource>{};
      final records = <DownloadRecord>[
        ...widget.controller.recordKeys
            .map(widget.controller.getRecordSnapshot)
            .whereType<DownloadRecord>(),
        ..._sharedRecords,
      ];
      for (final record in records) {
        for (final episode in record.episodes.values) {
          if (episode.status == DownloadStatus.completed &&
              episode.localM3u8Path.isNotEmpty) {
            sourceInfo.putIfAbsent(
              episode.localM3u8Path,
              () => _EpisodeSource(record, episode),
            );
          }
        }
      }

      return ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final jobs = _service.allJobs.toList();
          final groups = <String, _JobGroup>{};
          for (final job in jobs) {
            final source = job['source'] as String? ?? '';
            final info = sourceInfo[source] ?? _EpisodeSource.fromPath(source);
            // The original Kazumi library and VR downloads can have different
            // record keys while sharing the same Bangumi series ID.
            final key = info?.record.bangumiId.toString() ?? 'unknown:$source';
            final group = groups.putIfAbsent(
              key,
              () => _JobGroup(info?.record),
            );
            group.add(job, info);
          }
          final jobIds = jobs.map((job) => job['id'] as String).toSet();
          _selected.removeWhere((id) => !jobIds.contains(id));
          final allSelected =
              jobIds.isNotEmpty && _selected.length == jobIds.length;
          final bytes = jobs.fold<int>(
            0,
            (total, job) => total + (job['bytes'] as num? ?? 0).toInt(),
          );

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
                child: SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('在本页保持全速处理'),
                  value: _fastMode,
                  onChanged: _setFastMode,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${jobs.length} 项 · 占用 ${formatBytes(bytes)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: _busy || jobs.isEmpty
                          ? null
                          : () => setState(() {
                              _selected
                                ..clear()
                                ..addAll(
                                  allSelected ? const <String>{} : jobIds,
                                );
                            }),
                      child: Text(allSelected ? '取消全选' : '全选'),
                    ),
                    IconButton(
                      tooltip: '新增优化',
                      onPressed: _busy ? null : _add,
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                    IconButton(
                      tooltip: '删除所选优化',
                      onPressed: _busy || _selected.isEmpty
                          ? null
                          : () => _removeSelected(jobs),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _metadataLoading
                    ? const Center(child: CircularProgressIndicator())
                    : groups.isEmpty
                    ? Center(
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _add,
                          icon: const Icon(Icons.add),
                          label: const Text('新增优化'),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          for (final entry in groups.entries)
                            _buildGroup(entry.key, entry.value),
                        ],
                      ),
              ),
            ],
          );
        },
      );
    },
  );

  Widget _buildGroup(String key, _JobGroup group) {
    final expanded = _expanded.putIfAbsent(key, () => true);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: DownloadRecordCard(
          record: group.record,
          sourceLabel: group.sourceLabel,
          expanded: expanded,
          onToggle: () => setState(() => _expanded[key] = !expanded),
          totalSpeed: 0,
          episodeTileBuilder: () => [
            for (final item in group.jobs)
              _buildJobTile(item.job, item.info?.episode),
          ],
        ),
      ),
    );
  }

  Widget _buildJobTile(Map job, DownloadEpisode? original) {
    final id = job['id'] as String;
    final state = job['state'];
    final canPause = state == 'queued' || state == 'running';
    final canResume = state == 'paused' || state == 'failed';
    final number = original?.episodeNumber ?? 0;
    final name = number > 0
        ? '第$number集'
        : Uri.file(job['source'] as String).pathSegments.last;
    final progress = ((job['progress'] as num? ?? 0).toDouble())
        .clamp(0.0, 1.0)
        .toDouble();
    final episodeStatus = switch (state) {
      'ready' => DownloadStatus.completed,
      'failed' => DownloadStatus.failed,
      'paused' => DownloadStatus.paused,
      'running' => DownloadStatus.downloading,
      _ => DownloadStatus.pending,
    };
    final row = DownloadEpisode(
      number,
      name,
      0,
      episodeStatus,
      progress,
      1,
      1,
      '',
      '',
      '',
      null,
      '',
      0,
      '',
    );
    return DownloadEpisodeTile(
      episode: row,
      statusText: _jobStatus(job),
      actions: [
        if (canPause || canResume)
          IconButton(
            tooltip: canPause ? '暂停' : (state == 'failed' ? '重试' : '恢复'),
            icon: Icon(
              canPause ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
            onPressed: _busy
                ? null
                : () => _run(
                    () => _service.command(
                      canPause ? 'pause' : 'resume',
                      job['source'] as String,
                      id: id,
                    ),
                  ),
          ),
        Checkbox(
          value: _selected.contains(id),
          onChanged: _busy
              ? null
              : (value) => setState(() {
                  if (value == true) {
                    _selected.add(id);
                  } else {
                    _selected.remove(id);
                  }
                }),
        ),
      ],
    );
  }

  Future<void> _removeSelected(List<Map> jobs) async {
    final selected = jobs
        .where((job) => _selected.contains(job['id']))
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${selected.length} 项优化？'),
        content: const Text('会删除所选优化文件和检查点，原片仍然保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      for (final job in selected) {
        await _service.command(
          'remove',
          job['source'] as String,
          id: job['id'] as String,
        );
      }
      _selected.clear();
    });
  }
}

class AddEnhancementPage extends StatefulWidget {
  const AddEnhancementPage({super.key, required this.controller});
  final DownloadController controller;

  @override
  State<AddEnhancementPage> createState() => _AddEnhancementPageState();
}

class _AddEnhancementPageState extends State<AddEnhancementPage> {
  final _selected = <String>{};
  final _expanded = <String, bool>{};
  List<DownloadRecord> _sharedRecords = const [];
  String? _libraryDirectory;
  String? _libraryError;
  bool _loading = true;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadShared());
  }

  Future<void> _loadShared({bool choose = false}) async {
    if (_working) return;
    setState(() {
      _loading = true;
      _libraryError = null;
    });
    try {
      Directory directory;
      if (choose) {
        final selected = await DownloadDirectoryService().pickDirectory(
          title: '选择原版 Kazumi 下载目录',
          initialDirectory: _libraryDirectory,
        );
        if (selected == null || !mounted) return;
        await GStorage.putSetting(SettingsKeys.questLibraryDirectory, selected);
        directory = Directory(selected);
      } else {
        directory = await QuestLibrary.locate();
      }
      final records = await QuestLibrary.resolveMetadata(
        await QuestLibrary.scan(directory),
      );
      await Enhancements.instance.refresh();
      if (!mounted) return;
      setState(() {
        _libraryDirectory = directory.path;
        _sharedRecords = records;
      });
      if (records.isEmpty) {
        setState(() => _libraryError = '原版 Kazumi 目录中没有可优化的视频');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _libraryError = error is DownloadDirectoryException
            ? error.message
            : '无法读取原版 Kazumi 下载目录';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _start() async {
    final sources = _selected.toList();
    if (sources.isEmpty || _working) return;
    final options = await showDialog<({int height, int mode})>(
      context: context,
      builder: (_) => const _EnhancementOptionsDialog(),
    );
    if (options == null || !mounted) return;
    setState(() => _working = true);
    try {
      await Enhancements.instance.enqueueMany(
        sources,
        mode: options.mode,
        targetHeight: options.height,
      );
      if (!mounted) return;
      KazumiDialog.showToast(message: '已添加 ${sources.length} 集到优化队列');
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('添加优化任务失败，请检查下载文件后重试')));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('新增优化'),
      actions: [
        IconButton(
          tooltip: '刷新原版下载',
          onPressed: _loading || _working ? null : () => _loadShared(),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: Enhancements.instance,
      builder: (context, _) => Observer(
        builder: (context) {
          final records = <DownloadRecord>[
            ...widget.controller.recordKeys
                .map(widget.controller.getRecordSnapshot)
                .whereType<DownloadRecord>(),
            ..._sharedRecords,
          ];
          final allSources = <String>{};
          final groups = <int, _SourceGroup>{};
          for (final record in records) {
            final group = groups.putIfAbsent(
              record.bangumiId,
              () => _SourceGroup(record),
            );
            for (final episode in record.episodes.values) {
              if (episode.status == DownloadStatus.completed &&
                  episode.localM3u8Path.isNotEmpty) {
                allSources.add(episode.localM3u8Path);
                group.add(record, episode);
              }
            }
          }
          final lockedSources = <String, String>{};
          for (final job in Enhancements.instance.allJobs) {
            final source = job['source'] as String? ?? '';
            final state = job['state'];
            if (source.isEmpty) continue;
            if (state == 'ready') {
              lockedSources[source] = '已优化';
            } else if (!lockedSources.containsKey(source)) {
              final label = switch (state) {
                'running' => '处理中',
                'paused' => '已暂停',
                'queued' => '排队中',
                _ => null,
              };
              if (label != null) lockedSources[source] = label;
            }
          }
          final available = allSources
              .where((source) => !lockedSources.containsKey(source))
              .toSet();
          final sortedGroups =
              groups.values.where((group) => group.episodes.isNotEmpty).toList()
                ..sort(
                  (a, b) =>
                      a.record.bangumiName.compareTo(b.record.bangumiName),
                );
          _selected.removeWhere((source) => !available.contains(source));
          final allSelected =
              available.isNotEmpty && _selected.length == available.length;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '已选 ${_selected.length} 集',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: _working || available.isEmpty
                          ? null
                          : () => setState(() {
                              _selected
                                ..clear()
                                ..addAll(
                                  allSelected ? const <String>{} : available,
                                );
                            }),
                      child: Text(allSelected ? '取消全选' : '全选'),
                    ),
                    IconButton(
                      tooltip: '选择原版 Kazumi 下载目录',
                      onPressed: _loading || _working
                          ? null
                          : () => _loadShared(choose: true),
                      icon: const Icon(Icons.folder_open_rounded),
                    ),
                  ],
                ),
              ),
              if (_libraryDirectory != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '原版：$_libraryDirectory',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : records.isEmpty
                    ? GeneralEmptyState(
                        icon: Icons.video_library_outlined,
                        title: _libraryError ?? '还没有可优化的已下载视频',
                      )
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          for (final group in sortedGroups)
                            _buildSourceGroup(group, lockedSources),
                          if (_libraryError != null)
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                _libraryError!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _working || _selected.isEmpty ? null : _start,
                      icon: _working
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_rounded),
                      label: Text('开始优化 ${_selected.length} 集'),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _buildSourceGroup(
    _SourceGroup group,
    Map<String, String> lockedSources,
  ) {
    final record = group.record;
    final selectable = group.episodes.toList()
      ..sort((a, b) {
        final number = a.episode.episodeNumber.compareTo(
          b.episode.episodeNumber,
        );
        if (number != 0) return number;
        return _sourceLabel(a.record).compareTo(_sourceLabel(b.record));
      });
    final expanded = _expanded.putIfAbsent(
      'series:${record.bangumiId}',
      () => true,
    );
    final enabledSources = selectable
        .map((item) => item.episode.localM3u8Path)
        .where((source) => !lockedSources.containsKey(source))
        .toSet();
    final allSelected =
        enabledSources.isNotEmpty && enabledSources.every(_selected.contains);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: DownloadRecordCard(
          record: record,
          sourceLabel: group.sourceLabel,
          expanded: expanded,
          onToggle: () => setState(
            () => _expanded['series:${record.bangumiId}'] = !expanded,
          ),
          totalSpeed: 0,
          episodeTileBuilder: () => [
            if (enabledSources.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _working
                      ? null
                      : () => setState(() {
                          if (allSelected) {
                            _selected.removeAll(enabledSources);
                          } else {
                            _selected.addAll(enabledSources);
                          }
                        }),
                  icon: Icon(
                    allSelected
                        ? Icons.done_all_rounded
                        : Icons.select_all_rounded,
                  ),
                  label: Text(allSelected ? '取消全选本番' : '全选本番'),
                ),
              ),
            for (final item in selectable)
              _buildSourceEpisodeTile(
                item.record,
                item.episode,
                lockedSources[item.episode.localM3u8Path],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceEpisodeTile(
    DownloadRecord record,
    DownloadEpisode episode,
    String? lockedLabel,
  ) {
    final row = DownloadEpisode(
      episode.episodeNumber,
      '第${episode.episodeNumber}集',
      episode.road,
      episode.status,
      episode.progressPercent,
      episode.totalSegments,
      episode.downloadedSegments,
      episode.localM3u8Path,
      episode.downloadDirectory,
      episode.networkM3u8Url,
      episode.completedAt,
      episode.errorMessage,
      episode.totalBytes,
      episode.episodePageUrl,
    );
    return DownloadEpisodeTile(
      episode: row,
      statusText:
          lockedLabel ??
          '${episode.totalBytes > 0 ? formatBytes(episode.totalBytes) : '本地播放列表'} · ${_sourceLabel(record)}',
      actions: [
        Checkbox(
          value: _selected.contains(episode.localM3u8Path),
          onChanged: _working || lockedLabel != null
              ? null
              : (value) => setState(() {
                  if (value == true) {
                    _selected.add(episode.localM3u8Path);
                  } else {
                    _selected.remove(episode.localM3u8Path);
                  }
                }),
        ),
      ],
    );
  }
}

class _EnhancementOptionsDialog extends StatefulWidget {
  const _EnhancementOptionsDialog();

  @override
  State<_EnhancementOptionsDialog> createState() =>
      _EnhancementOptionsDialogState();
}

class _EnhancementOptionsDialogState extends State<_EnhancementOptionsDialog> {
  int _height = 1080;
  int _mode = 2;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('选择优化参数'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('目标分辨率', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        ConnectedButtonGroup<int>(
          segments: [
            for (final entry in enhancementHeights.entries)
              ButtonSegment(value: entry.key, label: Text(entry.value)),
          ],
          selected: _height,
          onSelected: (value) => setState(() => _height = value),
        ),
        const SizedBox(height: 20),
        Text('后处理强度', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        ConnectedButtonGroup<int>(
          segments: const [
            ButtonSegment(value: 1, label: Text('无')),
            ButtonSegment(value: 2, label: Text('效率')),
            ButtonSegment(value: 3, label: Text('强')),
          ],
          selected: _mode,
          onSelected: (value) => setState(() => _mode = value),
        ),
        const SizedBox(height: 8),
        Text(
          _mode == 1
              ? '只按目标尺寸缩放并重新编码，不运行 Anime4K 画质处理。'
              : '输出视频按目标分辨率编码，并使用对应 Anime4K 画质处理档位。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (height: _height, mode: _mode)),
        child: const Text('开始优化'),
      ),
    ],
  );
}

class _EpisodeSource {
  const _EpisodeSource(this.record, this.episode);
  final DownloadRecord record;
  final DownloadEpisode episode;

  // Keep jobs grouped even if scanning shared storage exceeds the deadline.
  static _EpisodeSource? fromPath(String source) {
    final folder = File(source).parent;
    final number = int.tryParse(folder.path.split(Platform.pathSeparator).last);
    final series = folder.parent.path.split(Platform.pathSeparator).last;
    final id = int.tryParse(series.split('_').first);
    if (id == null || number == null) return null;
    final episode = DownloadEpisode(
      number,
      '第$number集',
      0,
      DownloadStatus.completed,
      1,
      1,
      1,
      source,
      folder.path,
      '',
      null,
      '',
      0,
      '',
    );
    return _EpisodeSource(
      DownloadRecord(id, '番剧$id', '', QuestLibrary.sourcePrefix, {
        number: episode,
      }, DateTime.now()),
      episode,
    );
  }
}

class _JobGroup {
  _JobGroup(DownloadRecord? source)
    : record = DownloadRecord(
        source?.bangumiId ?? 0,
        source?.bangumiName ?? '无法识别的原片',
        source?.bangumiCover ?? '',
        source == null ? '本地文件' : _sourceLabel(source),
        <int, DownloadEpisode>{},
        source?.createdAt ?? DateTime.now(),
      );
  final DownloadRecord record;
  final _sourceLabels = <String>{};
  final jobs = <({Map job, _EpisodeSource? info})>[];

  String get sourceLabel =>
      _sourceLabels.isEmpty ? '本地文件' : _sourceLabels.join(' · ');

  void add(Map job, _EpisodeSource? info) {
    jobs.add((job: job, info: info));
    if (info == null) return;
    _sourceLabels.add(_sourceLabel(info.record));
    record.episodes.putIfAbsent(info.episode.episodeNumber, () => info.episode);
    if (record.bangumiName == '无法识别的原片' && info.record.bangumiName.isNotEmpty) {
      record.bangumiName = info.record.bangumiName;
    }
    if (record.bangumiCover.isEmpty) {
      record.bangumiCover = info.record.bangumiCover;
    }
  }
}

class _SourceGroup {
  _SourceGroup(DownloadRecord source)
    : record = DownloadRecord(
        source.bangumiId,
        source.bangumiName,
        source.bangumiCover,
        source.pluginName,
        <int, DownloadEpisode>{},
        source.createdAt,
      );

  final DownloadRecord record;
  final episodes = <({DownloadRecord record, DownloadEpisode episode})>[];
  final _sourceLabels = <String>{};
  final _paths = <String>{};

  String get sourceLabel => _sourceLabels.join(' · ');

  void add(DownloadRecord source, DownloadEpisode episode) {
    if (!_paths.add(episode.localM3u8Path)) return;
    _sourceLabels.add(_sourceLabel(source));
    episodes.add((record: source, episode: episode));
    record.episodes.putIfAbsent(episode.episodeNumber, () => episode);
  }
}

String _sourceLabel(DownloadRecord record) =>
    record.pluginName.startsWith(QuestLibrary.sourcePrefix)
    ? '原版 Kazumi'
    : 'VR 下载';
