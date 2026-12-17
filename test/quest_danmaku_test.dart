import 'dart:io';
import 'dart:typed_data';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/services/platform/quest_danmaku.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/danmaku/danmaku_module.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/player/controller/player_danmaku_controller.dart';
import 'package:kazumi/pages/settings/danmaku/quest_danmaku_tile.dart';
import 'package:kazumi/request/core/dio_factory.dart';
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
    DioFactory.reset();
    QuestTheater.enabled = false;
    await GStorage.putSetting(SettingsKeys.danmakuTimeOffset, 0.0);
  });

  testWidgets('Quest forwards style and drops queued bullets on clear', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(QuestTheater.channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(QuestTheater.channel, null),
    );
    final native = QuestDanmaku(DanmakuOption(strokeWidth: 2, fontWeight: 6));
    final controller = native.controller;
    expect(calls.single.arguments['stroke'], closeTo(3.6, .001));
    expect(calls.single.arguments['weight'], 600);
    controller.addDanmaku(DanmakuContentItem('旧'));
    controller.clear();
    await tester.pump();
    expect(calls.last.method, 'clear');
    controller.updateOption(
      controller.option.copyWith(strokeWidth: 0, hideTop: true),
    );
    expect(calls.last.arguments['stroke'], 0);
    controller.addDanmaku(DanmakuContentItem('隐藏', type: DanmakuItemType.top));
    controller.addDanmaku(DanmakuContentItem('一'));
    controller.addDanmaku(DanmakuContentItem('二'));
    await tester.pump();
    expect(calls.where((c) => c.method == 'bullets'), hasLength(1));
    expect((calls.last.arguments as List).map((e) => e['text']), ['一', '二']);
    native.dispose();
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
      await tester.tap(find.text('50%'));
      await tester.pumpAndSettle();
      for (final digit in ['3', '7']) {
        await tester.tap(find.text(digit));
        await tester.pump();
      }
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(GStorage.getSetting(depth), 37);
      expect(tester.widget<Slider>(slider).value, 37);
    },
  );

  test('Quest matches the episode online and can switch sources', () async {
    QuestTheater.enabled = true;
    final paths = <String>[];
    DioFactory.apiDio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path;
          paths.add(path);
          final data = path == '/api/v2/bangumi/bgmtv/123'
              ? {
                  'bangumi': {'animeId': 456, 'episodes': []},
                  'success': true,
                  'errorCode': 0,
                  'errorMessage': '',
                }
              : {
                  'comments': [
                    {'m': path, 'p': '3,1,16777215,BiliBili'},
                  ],
                };
          handler.resolve(Response(requestOptions: options, data: data));
        },
      ),
    );
    final controller = PlayerDanmakuController(
      isLocalPlayback: () => false,
      downloadController: _Downloads(),
    );
    final result = await controller.fetchDanmaku(123, 'online', 2);
    expect(result.bangumiID, 456);
    expect(result.danmakus.single.message, '/api/v2/comment/4560002');
    controller.applyDanmakuLoad(result, enableDanmaku: true);
    expect(await controller.getDanDanmakuByEpisodeID(789), isTrue);
    expect(controller.danDanmakus.single.message, '/api/v2/comment/789');
    expect(paths, [
      '/api/v2/bangumi/bgmtv/123',
      '/api/v2/comment/4560002',
      '/api/v2/comment/789',
    ]);
  });

  test('Quest reports a rejected request without demo comments', () async {
    QuestTheater.enabled = true;
    DioFactory.apiDio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.reject(
            DioException.badResponse(
              statusCode: 401,
              requestOptions: options,
              response: Response(requestOptions: options, statusCode: 401),
            ),
          );
        },
      ),
    );
    final controller = PlayerDanmakuController(
      isLocalPlayback: () => false,
      downloadController: _Downloads(),
    );
    final result = await controller.fetchDanmaku(123, 'online', 2);
    expect(result.isFailed, isTrue);
    expect(result.danmakus, isEmpty);
  });

  test('Quest playback uses cached episode comments without looping', () async {
    QuestTheater.enabled = true;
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
  });
}
