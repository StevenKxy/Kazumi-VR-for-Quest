import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/danmaku/danmaku_module.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/player/controller/player_danmaku_controller.dart';
import 'package:kazumi/pages/settings/danmaku/quest_danmaku_tile.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Downloads extends Fake implements DownloadController {
  @override
  Future<List<DanmakuEntry>?> getCachedDanmakus(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    expect((bangumiId, pluginName, episodeNumber), (123, 'offline', 2));
    return [
      DanmakuEntry.fromJson({'m': '第二集', 'p': '1201,1,16777215,BiliBili'}),
      DanmakuEntry.fromJson({'m': '开场', 'p': '1,1,16777215,Gamer'}),
    ];
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final original = PathProviderPlatform.instance;
    final directory = await Directory.systemTemp.createTemp('kazumi-quest-');
    addTearDown(() async {
      PathProviderPlatform.instance = original;
      await Hive.close();
      await directory.delete(recursive: true);
    });
    PathProviderPlatform.instance = _Paths(directory.path);
    Hive.init(directory.path);
    // Widget tests run on a fake clock. Keep gesture writes off the disk queue.
    final settings = await Hive.openBox<dynamic>(
      'setting',
      bytes: Uint8List(0),
    );
    await settings.put('questDanmakuDistance', 24);
    await settings.put('questDanmakuDepthPercent', 24);
    await GStorage.init();
    expect(GStorage.getSetting(SettingsKeys.questDanmakuDepthPercent), 60);
    expect(settings.containsKey('questDanmakuDistance'), isFalse);
  });

  tearDown(() async {
    QuestTheater.enabled = false;
    await GStorage.putSetting(SettingsKeys.danmakuTimeOffset, 0.0);
  });

  testWidgets(
    'floating danmaku distance updates while dragging and saves on release',
    (tester) async {
      QuestTheater.enabled = true;
      await tester.pumpWidget(
        MaterialApp(home: const Scaffold(body: QuestDanmakuTile())),
      );
      const depth = SettingsKeys.questDanmakuDepthPercent;
      final slider = find.byType(Slider);
      final bounds = tester.getRect(slider);
      final drag = await tester.startGesture(bounds.center);
      await drag.moveTo(bounds.centerRight);
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, 100);
      expect(GStorage.getSetting(depth), 60);
      await drag.moveTo(bounds.centerLeft);
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, 0);
      await drag.up();
      await tester.pumpAndSettle();
      expect(GStorage.getSetting(depth), 0);
      expect(find.text('0%'), findsOneWidget);
      await tester.tapAt(bounds.center);
      await tester.pumpAndSettle();
      expect(GStorage.getSetting(depth), 50);
    },
  );

  for (final local in [false, true]) {
    test('Quest loops the demo for local playback = $local', () async {
      QuestTheater.enabled = true;
      final controller = PlayerDanmakuController(
        isLocalPlayback: () => local,
        downloadController: _Downloads(),
      );
      final result = await controller.fetchDanmaku(456, 'demo', 3);
      expect(controller.enabledByDefault, isTrue);
      expect(result.danmakus, hasLength(800));
      expect(result.danmakus.map((item) => item.type).toSet(), {1, 4, 5});
      controller.applyDanmakuLoad(
        result,
        enableDanmaku: controller.enabledByDefault,
      );
      final crossing = controller.danmakusPlayedBetween(
        const Duration(seconds: 1198),
        const Duration(seconds: 1201),
      );
      expect(crossing.map((item) => item.time), [1198.75, .25]);
      expect(crossing.every((item) => item.source == 'Quest'), isTrue);
      await GStorage.putSetting(SettingsKeys.danmakuTimeOffset, 1.0);
      expect(
        controller.danmakusPlayedBetween(
          Duration.zero,
          const Duration(seconds: 1),
        ),
        isEmpty,
      );
      expect(
        controller
            .danmakusPlayedBetween(
              const Duration(seconds: 2401),
              const Duration(seconds: 2402),
            )
            .single
            .time,
        .25,
      );
    });
  }

  test(
    'Non-Quest playback uses cached episode comments without looping',
    () async {
      final controller = PlayerDanmakuController(
        isLocalPlayback: () => true,
        downloadController: _Downloads(),
      );
      final result = await controller.fetchDanmaku(123, 'offline', 2);
      controller.applyDanmakuLoad(result, enableDanmaku: true);
      expect(controller.danmakuOn, isTrue);
      final entries = controller.danmakusPlayedBetween(
        const Duration(minutes: 20),
        const Duration(minutes: 20, seconds: 2),
      );
      expect(entries.single.message, '第二集');
      expect(entries.single.source, 'BiliBili');
      expect(
        controller.danmakusPlayedBetween(
          const Duration(minutes: 40),
          const Duration(minutes: 40, seconds: 2),
        ),
        isEmpty,
      );
    },
  );
}
