import 'dart:io';

import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:kazumi/services/download/download_directory_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path/path.dart' as path;

/// Keep these read-only snapshots outside the VR download and deletion queues.
class QuestLibrary {
  static const sourcePrefix = '原版 · ';
  static final _seriesName = RegExp(r'^([1-9]\d*)_(.+)$');
  static final _rootName = RegExp(
    r'^kazumi[ _-]*(?:downloads?)?$',
    caseSensitive: false,
  );

  static Future<Directory> locate() async {
    final storage = await DownloadDirectoryService().sharedRoot();
    final selected = GStorage.getSetting(SettingsKeys.questLibraryDirectory);
    if (selected.isNotEmpty) return Directory(selected);
    return discover(storage);
  }

  static Future<Directory> discover(String storage) async {
    for (final base in [
      storage,
      path.join(storage, 'Download'),
      path.join(storage, 'Movies'),
    ]) {
      final parent = Directory(base);
      if (!await parent.exists()) continue;
      await for (final child in parent.list(followLinks: false)) {
        if (child is! Directory ||
            !_rootName.hasMatch(path.basename(child.path))) {
          continue;
        }
        if (await child
            .list(followLinks: false)
            .any(
              (item) =>
                  item is Directory &&
                  _seriesName.hasMatch(path.basename(item.path)),
            )) {
          return child;
        }
      }
    }
    throw const DownloadDirectoryException('请选择原版 Kazumi 存放各部番剧的下载目录');
  }

  static Future<List<DownloadRecord>> scan(
    Directory root, {
    int? onlyId,
  }) async {
    final records = <DownloadRecord>[];
    await for (final series in root.list(followLinks: false)) {
      if (series is! Directory) continue;
      final match = _seriesName.firstMatch(path.basename(series.path));
      if (match == null) continue;
      final id = int.tryParse(match[1]!);
      if (id == null || (onlyId != null && id != onlyId)) continue;
      final episodes = <int, DownloadEpisode>{};
      try {
        await for (final folder in series.list(followLinks: false)) {
          if (folder is! Directory) continue;
          final number = int.tryParse(path.basename(folder.path));
          if (number == null || number < 1) continue;
          for (final name in ['video.mp4', 'playlist.m3u8']) {
            final file = File(path.join(folder.path, name));
            final stat = await file.stat();
            if (stat.type != FileSystemEntityType.file ||
                stat.size == 0 ||
                await FileSystemEntity.isLink(file.path)) {
              continue;
            }
            episodes[number] = DownloadEpisode(
              number,
              '第$number集',
              0,
              DownloadStatus.completed,
              1,
              1,
              1,
              file.path,
              folder.path,
              '',
              stat.modified,
              '',
              name == 'video.mp4' ? stat.size : 0,
              '',
            );
            break;
          }
        }
      } on FileSystemException {
        // The other app may have removed a series during enumeration.
        continue;
      }
      if (episodes.isEmpty) continue;
      final latest = episodes.values
          .map((e) => e.completedAt!)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      records.add(
        DownloadRecord(
          id,
          match[2]!,
          '',
          sourcePrefix + match[2]!,
          episodes,
          latest,
        ),
      );
    }
    records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return records;
  }

  static Future<List<DownloadRecord>> resolveMetadata(
    List<DownloadRecord> records,
  ) async {
    await Future.wait(
      records.map((record) async {
        if (record.bangumiCover.isNotEmpty) return;
        try {
          final item =
              GStorage.collectibles
                  .get(record.bangumiId.toString())
                  ?.bangumiItem ??
              await BangumiApi.getBangumiInfoByID(record.bangumiId);
          if (item == null) return;
          record.bangumiName = item.nameCn.isEmpty ? item.name : item.nameCn;
          record.bangumiCover = item.images['large'] ?? '';
        } catch (_) {
          // The folder name remains available when metadata is offline.
        }
      }),
    );
    return records;
  }
}
