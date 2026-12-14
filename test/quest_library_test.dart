import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/pages/video/video_controller.dart';
import 'package:kazumi/services/download/quest_library.dart';
import 'package:path/path.dart' as path;

void main() {
  test(
    'discover shared Kazumi files and map sparse episodes without writing',
    () async {
      final root = await Directory.systemTemp.createTemp('quest-library');
      addTearDown(() => root.delete(recursive: true));
      final shared = path.join(root.path, 'Kazumi _download');
      Future<void> add(String relative, [String data = 'sample']) async {
        final file = File(path.join(shared, relative));
        await file.parent.create(recursive: true);
        await file.writeAsString(data);
      }

      await add('123_my_rule/10/video.mp4');
      await add('123_my_rule/1/playlist.m3u8', '#EXTM3U');
      await add('123_my_rule/7/video.mp4.tmp');
      await add('123_my_rule/2/video.mp4', '');
      await add('124_第二个来源/3/video.mp4');
      await add('unrelated/1/video.mp4');
      final directory = await QuestLibrary.discover(root.path);
      expect(directory.path, shared);
      expect(await QuestLibrary.scan(directory), hasLength(2));
      final record = (await QuestLibrary.scan(directory, onlyId: 123)).single;
      expect(record.pluginName, QuestLibrary.sourcePrefix + 'my_rule');
      final snapshot = buildOfflineRoadListSnapshot(
        record.episodes.values.toList(),
      );
      expect(snapshot.roads.single.data, ['1', '10']);
      expect(
        snapshot.episodesByNumber[10]!.localM3u8Path,
        endsWith('video.mp4'),
      );
      expect(
        snapshot.episodesByNumber[1]!.localM3u8Path,
        endsWith('playlist.m3u8'),
      );
      expect(
        directory.listSync(recursive: true).whereType<File>(),
        hasLength(6),
      );
    },
  );
}
