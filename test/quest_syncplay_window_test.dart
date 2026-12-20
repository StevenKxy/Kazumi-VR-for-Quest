import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/pages/player/controller/player_syncplay_controller.dart';
import 'package:kazumi/pages/player/player_controller.dart';
import 'package:kazumi/pages/player/syncplay_sheet.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class _Player extends Fake implements PlayerController {
  @override
  final syncplay = PlayerSyncPlayController(
    bangumiId: () => 1,
    currentEpisode: () => 1,
    currentRoad: () => 0,
    playing: () => false,
    currentPosition: () => Duration.zero,
    playerPosition: () => Duration.zero,
    duration: () => Duration.zero,
    pause: ({bool enableSync = true}) async {},
    play: ({bool enableSync = true}) async {},
    seek: (_, {bool enableSync = true}) async {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final old = PathProviderPlatform.instance;
    final root = await Directory.systemTemp.createTemp('quest-syncplay-');
    addTearDown(() async {
      PathProviderPlatform.instance = old;
      await Hive.close();
      await root.delete(recursive: true);
    });
    PathProviderPlatform.instance = _Paths(root.path);
    Hive.init(root.path);
    await GStorage.init();
  });

  testWidgets(
    'SyncPlay forms return to the panel and only its root closes it',
    (tester) async {
      var closed = 0;
      final player = _Player();
      await tester.binding.setSurfaceSize(const Size(412, 548));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: syncPlayWindow(
              playerController: player,
              changeEpisode:
                  (_, {int currentRoad = 0, int offset = 0}) async {},
              onClose: () => closed++,
            ),
          ),
        ),
      );
      for (final action in ['创建房间', '加入房间', '同步服务器']) {
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(find.text('一起看'), findsNothing);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('一起看'), findsOneWidget);
        expect(closed, 0);
      }
      await tester.tap(find.byTooltip('关闭'));
      expect(closed, 1);
    },
  );
}
