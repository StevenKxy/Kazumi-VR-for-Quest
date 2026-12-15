import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/pages/download/download_widgets.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:kazumi/services/download/download_directory_service.dart';
import 'package:kazumi/services/download/quest_library.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/format.dart';

class QuestLibraryTab extends StatefulWidget {
  const QuestLibraryTab({super.key, required this.onPlay});
  final void Function(DownloadRecord, DownloadEpisode) onPlay;

  @override
  State<QuestLibraryTab> createState() => _QuestLibraryTabState();
}

class _QuestLibraryTabState extends State<QuestLibraryTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  // Share the directory snapshot (including resolved titles) across routes.
  static ({String path, List<DownloadRecord> records, DateTime scanned})?
  _cache;
  static Future<List<DownloadRecord>>? _scanning;
  List<DownloadRecord> _records = [];
  final _expanded = <String>{};
  String? _folder;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final cached = _cache;
    final selected = GStorage.getSetting(SettingsKeys.questLibraryDirectory);
    if (cached != null && (selected.isEmpty || selected == cached.path)) {
      _folder = cached.path;
      _records = cached.records;
      if (DateTime.now().difference(cached.scanned) <
          const Duration(minutes: 5)) {
        return;
      }
    }
    _refresh();
  }

  static Future<List<DownloadRecord>> _scanLibrary() async {
    try {
      final directory = await QuestLibrary.locate();
      final records = await QuestLibrary.scan(directory);
      final previous = {
        for (final item in _cache?.records ?? <DownloadRecord>[])
          item.key: item,
      };
      for (final item in records) {
        final old = previous[item.key];
        if (old == null) continue;
        item.bangumiCover = old.bangumiCover;
        item.bangumiName = old.bangumiName;
      }
      _cache = (
        path: directory.path,
        records: records,
        scanned: DateTime.now(),
      );
      return records;
    } finally {
      _scanning = null;
    }
  }

  Future<void> _refresh({bool choose = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (choose) {
        final selected = await DownloadDirectoryService().pickDirectory(
          title: '选择原版 Kazumi 下载目录',
          initialDirectory: _folder,
        );
        if (selected == null || !mounted) return;
        final records = await QuestLibrary.scan(Directory(selected));
        if (!mounted) return;
        if (records.isEmpty) {
          KazumiDialog.showToast(
            message: '该目录没有可播放的 Kazumi 下载，请选择包含番剧文件夹的上级目录',
          );
          return;
        }
        await GStorage.putSetting(SettingsKeys.questLibraryDirectory, selected);
        _cache = (path: selected, records: records, scanned: DateTime.now());
        _folder = selected;
        _records = records;
        _expanded.clear();
      } else {
        _records = await (_scanning ??= _scanLibrary());
        _folder = _cache?.path;
      }
      _error = null;
    } catch (error) {
      if (!mounted) return;
      final message = error is DownloadDirectoryException
          ? error.message
          : '无法读取下载目录，请重新选择';
      if (_records.isNotEmpty) {
        KazumiDialog.showToast(message: message);
      } else {
        _error = message;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _folder ?? '自动查找共享下载目录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => _refresh(choose: true),
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('选择目录'),
              ),
              IconButton(
                tooltip: '刷新',
                onPressed: _busy ? null : () => _refresh(),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        Expanded(child: _content()),
      ],
    );
  }

  Widget _content() {
    if (_busy && _records.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null || _records.isEmpty) {
      return GeneralEmptyState(
        compact: true,
        icon: Icons.folder_outlined,
        title: _error ?? '该目录没有可播放的 Kazumi 下载',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _records.length,
      itemBuilder: (context, index) {
        final record = _records[index];
        return _LibraryCard(
          key: ObjectKey(record),
          record: record,
          expanded: _expanded.contains(record.key),
          onToggle: () => setState(() {
            if (!_expanded.add(record.key)) _expanded.remove(record.key);
          }),
          onPlay: (episode) => widget.onPlay(record, episode),
        );
      },
    );
  }
}

class _LibraryCard extends StatefulWidget {
  const _LibraryCard({
    super.key,
    required this.record,
    required this.expanded,
    required this.onToggle,
    required this.onPlay,
  });
  final DownloadRecord record;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<DownloadEpisode> onPlay;

  @override
  State<_LibraryCard> createState() => _LibraryCardState();
}

class _LibraryCardState extends State<_LibraryCard> {
  @override
  void initState() {
    super.initState();
    _resolveTitle();
  }

  // The filesystem only carries the Bangumi ID. Playback can start offline.
  Future<void> _resolveTitle() async {
    final record = widget.record;
    if (record.bangumiCover.isNotEmpty) return;
    final id = record.bangumiId;
    final item =
        GStorage.collectibles.get(id.toString())?.bangumiItem ??
        await BangumiApi.getBangumiInfoByID(id);
    if (item == null) return;
    record.bangumiName = item.nameCn.isEmpty ? item.name : item.nameCn;
    record.bangumiCover = item.images['large'] ?? '';
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    return DownloadRecordCard(
      record: record,
      sourceLabel: record.pluginName.substring(
        QuestLibrary.sourcePrefix.length,
      ),
      expanded: widget.expanded,
      onToggle: widget.onToggle,
      totalSpeed: 0,
      episodeTileBuilder: () {
        final episodes = record.episodes.values.toList()
          ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
        return [
          for (final episode in episodes)
            DownloadEpisodeTile(
              episode: episode,
              statusText: episode.totalBytes > 0
                  ? formatBytes(episode.totalBytes)
                  : '本地播放列表',
              onPlay: () => widget.onPlay(episode),
              actions: [
                IconButton(
                  tooltip: '播放',
                  icon: const Icon(Icons.play_circle_outline),
                  onPressed: () => widget.onPlay(episode),
                ),
              ],
            ),
        ];
      },
    );
  }
}
