import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:kazumi/pages/settings/danmaku/danmaku_window.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:flutter/gestures.dart';
import 'dart:io';
import 'package:kazumi/bbcode/bbcode_widget.dart';
import 'package:kazumi/bean/widget/bangumi_avatar.dart';
import 'package:kazumi/services/network/quest_window_images.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/pages/video/quest_window_app.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/player/episode_comments_sheet.dart';
import 'package:kazumi/pages/player/episode_comments_view.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

void main() {
  testWidgets(
    'window avatars, BBCode and emoticons decode shared files locally',
    (tester) async {
      final requests = <String>[];
      QuestTheater.enabled = true;
      QuestTheater.windowEngine = true;
      QuestWindowImage.resolvePath = (url) async {
        requests.add(url);
        return File('assets/images/noface.jpeg').absolute.path;
      };
      addTearDown(() {
        QuestWindowImage.resolvePath = null;
        QuestTheater.enabled = false;
        QuestTheater.windowEngine = false;
        PaintingBinding.instance.imageCache.clear();
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                BangumiAvatar(imageUrl: 'https://example.org/a.jpg'),
                BBCodeWidget(
                  bbcode:
                      '[img]https://example.org/b.jpg[/img] (bgm11) (bgm25)',
                ),
              ],
            ),
          ),
        ),
      );
      for (var n = 0; n < 12; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
      expect(
        requests,
        containsAll([
          'https://example.org/a.jpg',
          'https://example.org/b.jpg',
          'https://bangumi.tv/img/smiles/bgm/11.gif',
          'https://bangumi.tv/img/smiles/tv/02.gif',
        ]),
      );
      expect(find.byType(CircleAvatar), findsNothing);
      expect(
        tester
            .widgetList<RawImage>(find.byType(RawImage))
            .where((i) => i.image != null)
            .length,
        4,
      );
    },
  );

  const side = MethodChannel('com.kazumi.vr/side');
  const window = MethodChannel('com.kazumi.vr/window');
  testWidgets(
    'Activity mode never mounts the pixel producer and releases subscriptions',
    (tester) async {
      final calls = <String>[];
      final value = ValueNotifier(0);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(side, (
        call,
      ) async {
        calls.add(call.method);
        return call.method == 'openDirect' ? true : null;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              QuestSidePanel(
                binding: WindowBinding(
                  QuestPanelKind.info,
                  () => {'v': value.value},
                  (_) async => null,
                  changes: value,
                ),
                onClose: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Navigator), findsOneWidget);
      value.value++;
      await tester.pump();
      expect(calls, ['openDirect', 'sync']);
      await tester.pumpWidget(const SizedBox());
      value.value++;
      await tester.pump();
      expect(calls, ['openDirect', 'sync', 'close']);
    },
  );
  testWidgets(
    'window isolate renders and scrolls episodes locally, reuses engine and rejects stale hide',
    (tester) async {
      QuestTheater.enabled = true;
      QuestTheater.windowEngine = true;
      addTearDown(() {
        QuestTheater.enabled = false;
        QuestTheater.windowEngine = false;
      });
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(window, (
        call,
      ) async {
        if (call.method == 'action') {
          final command = jsonDecode(call.arguments['body']);
          calls.add(command['op']);
          if (command['op'] == 'profile')
            return jsonEncode({'id': 3, 'name': '角色', 'summary': '资料正文'});
          if (command['op'] == 'comments' && call.arguments['id'] == 7)
            return jsonEncode([
              for (var i = 0; i < 45; i++)
                {
                  'user': {'id': i, 'nickname': '观众$i', 'avatar': {}},
                  'content': '评论第$i条',
                  'createdAt': 1700000000 + i,
                  'replies': [],
                },
            ]);
          if (call.arguments['id'] == 10 && command['op'] == 'characters')
            return jsonEncode([
              {'id': 3, 'name': '人物甲', 'images': {}, 'actors': []},
            ]);
          if (call.arguments['id'] == 10) return '[]';
          if (command['op'] == 'comments')
            return jsonEncode([
              {'id': 1, 'sort': 1},
              [],
            ]);
        } else {
          calls.add(call.method);
        }
        return null;
      });
      final host = QuestWindowHost();
      await tester.binding.setSurfaceSize(const Size(720, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ValueListenableBuilder<int?>(
          valueListenable: host.active,
          builder: (_, id, _) =>
              id == null ? const SizedBox.shrink() : host.build(id),
        ),
      );
      Future<void> show(int id, Map<String, dynamic> data) async {
        await host.receive(
          MethodCall('show', [
            id,
            jsonEncode({
              'dark': true,
              'colors': List.filled(29, 0xff888888),
              ...data,
            }),
            .75,
          ]),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      final labels = List.generate(90, (i) => '第${i + 1}集');
      await show(1, {
        'kind': 'episodes',
        'title': '标题',
        'road': 0,
        'episode': 1,
        'playing': [0, 1],
        'comments': 1,
        'roads': [
          ['线路', labels, labels],
        ],
        'offline': false,
        'disabled': true,
        'downloads': {},
      });
      expect(find.text('选集'), findsOneWidget);
      expect(find.byType(QuestDiscussionPanel), findsOneWidget);
      await tester.timedDrag(
        find.byType(PageView).last,
        const Offset(-540, 0),
        const Duration(milliseconds: 240),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EpisodeCommentsView>(find.byType(EpisodeCommentsView))
            .onSelectEpisode,
        isNotNull,
      );
      await tester.tap(find.text('选集'));
      await tester.pumpAndSettle();
      expect(calls, contains('painted'));
      await tester.tap(find.text('第2集').first);
      await tester.pumpAndSettle();
      expect(calls, contains('select'));
      final before = calls.length;
      await tester.drag(find.text('第3集').first, const Offset(0, -440));
      await tester.pumpAndSettle();
      expect(calls.length, before);
      await host.receive(const MethodCall('hide', 1));
      await tester.pump();
      expect(find.text('选集'), findsNothing);
      await show(2, {
        'kind': 'sync',
        'room': '',
        'session': false,
        'rtt': 0,
        'server': 'localhost:23456',
        'username': 'test',
      });
      await host.receive(const MethodCall('hide', 1));
      await tester.tap(find.text('加入房间'));
      await tester.pumpAndSettle();
      await host.receive(const MethodCall('back', 2));
      await tester.pumpAndSettle();
      expect(find.text('一起看'), findsOneWidget);
      await host.receive(const MethodCall('back', 2));
      expect(calls.last, 'close');
      for (final entry in <int, Map<String, dynamic>>{
        3: {
          'kind': 'ambient',
          'enabled': true,
          'locked': true,
          'strength': 50,
          'width': 1.5,
        },
        4: {
          'kind': 'sources',
          'keyword': 'test',
          'groups': [
            [
              '来源',
              'test',
              1,
              [
                ['项目', 'url'],
              ],
            ],
          ],
          'first': '来源',
        },
        5: {'kind': 'resolution', 'mode': 1, 'shader': 1},
        6: {
          'kind': 'recenter',
          'initial': [2.4, 0.0, 0.0],
        },
        7: {
          'kind': 'character',
          'id': 1,
          'name': '角色',
          'relation': '',
          'actors': [],
        },
        8: {
          'kind': 'danmakuSource',
          'id': 1,
          'keyword': 'test',
          'history': [],
          'private': true,
        },
        9: {
          'kind': 'details',
          'width': 1280,
          'height': 720,
          'video': '',
          'audio': '',
          'playlist': '',
          'at': '',
          'vt': '',
          'ab': '',
          'vb': '',
          'url': '',
          'count': 0,
        },
        10: {
          'kind': 'info',
          'page': 1,
          'type': 0,
          'reviews': false,
          'rating': true,
          'subject': {
            'id': 1,
            'name': '番剧测试',
            'summary': '概览内容',
            'images': {},
            'rating': {'total': 10, 'count': List.filled(10, 1)},
          },
        },
        11: {
          'kind': 'danmaku',
          ...danmakuWindowState(
            const DanmakuOption(),
            {
              for (final key in SettingsKeys.all)
                if (key.group == SettingGroup.danmaku ||
                    key == SettingsKeys.questFloatingDanmaku ||
                    key == SettingsKeys.questDanmakuDepthPercent)
                  key.name: key.defaultValue,
            },
            ['测试规则'],
          ),
        },
      }.entries) {
        await host.receive(MethodCall('hide', entry.key - 1));
        await tester.pump();
        await show(entry.key, entry.value);
        if (entry.key == 7) {
          expect(find.byType(QuestDiscussionPanel), findsOneWidget);
          expect(find.text('资料正文'), findsOneWidget);
          expect(
            find.byType(EpisodeCommentsSheet, skipOffstage: false),
            findsOneWidget,
          );
          final beforeSwitch = calls.where((op) => op == 'comments').length;
          await tester.timedDrag(
            find.byType(PageView).last,
            const Offset(-540, 0),
            const Duration(milliseconds: 240),
          );
          await tester.pumpAndSettle();
          EpisodeCommentsView discussion() => tester
              .widget<EpisodeCommentsView>(find.byType(EpisodeCommentsView));
          expect(discussion().onSelectEpisode, isNull);
          expect(discussion().comments.first.comment.comment, '评论第44条');
          expect(calls.where((op) => op == 'comments').length, beforeSwitch);
          await tester.tap(find.text('最早'));
          await tester.pumpAndSettle();
          expect(discussion().comments.first.comment.comment, '评论第0条');
          await tester.tap(find.byTooltip('刷新评论'));
          await tester.pumpAndSettle();
          expect(
            calls.where((op) => op == 'comments').length,
            beforeSwitch + 1,
          );
          expect(discussion().comments.first.comment.comment, '评论第0条');
          final center = tester.getCenter(find.byType(CustomScrollView).last);
          final list = tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView).last,
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: center,
              scrollDelta: const Offset(0, 300),
            ),
          );
          await tester.pumpAndSettle();
          expect(list.position.pixels, greaterThan(0));
          final offset = list.position.pixels;
          final trigger = await tester.startGesture(center);
          await trigger.moveBy(const Offset(65, -4));
          await tester.pump();
          await trigger.moveBy(const Offset(30, -110));
          await tester.pump();
          await trigger.moveBy(const Offset(20, -140));
          await trigger.up();
          await tester.pumpAndSettle();
          expect(list.position.pixels, greaterThan(offset));
          final afterDrag = list.position.pixels;
          final pager = find.byType(PageView).last;
          final pages = tester.widget<PageView>(pager).controller!;
          expect(pages.page, 1);
          await tester.timedDrag(
            pager,
            Offset(tester.getSize(pager).width * .8, 0),
            const Duration(milliseconds: 80),
          );
          await tester.pumpAndSettle();
          expect(pages.page, 0);
          await tester.timedDrag(
            pager,
            Offset(-tester.getSize(pager).width * .8, 0),
            const Duration(milliseconds: 350),
          );
          await tester.pumpAndSettle();
          expect(pages.page, 1);
          expect(list.position.pixels, afterDrag);
          await tester.tap(find.text('资料'));
          await tester.pumpAndSettle();
          expect(pages.page, 0);
          await tester.tap(find.text('吐槽'));
          await tester.pumpAndSettle();
          expect(pages.page, 1);
          expect(list.position.pixels, afterDrag);
        }
        if (entry.key == 10) {
          for (final label in ['吐槽', '角色', '关联', '制作人员', '概览']) {
            await tester.ensureVisible(find.text(label).first);
            await tester.tap(find.text(label).first);
            await tester.pumpAndSettle();
            if (label == '角色') expect(find.textContaining('人物甲'), findsWidgets);
          }
          expect(calls, containsAll(['characters', 'staff', 'relations']));
        }
        if (entry.key == 11) {
          await tester.tap(find.text('悬浮弹幕'));
          await tester.pumpAndSettle();
          expect(calls, contains('setting'));
          await tester.tap(find.text('播放'));
          await tester.pumpAndSettle();
          await tester.dragFrom(const Offset(370, 710), const Offset(0, -320));
          await tester.pumpAndSettle();
          await tester.tap(find.text('时间校准'));
          await tester.pumpAndSettle();
          await host.receive(const MethodCall('back', 11));
          await tester.pumpAndSettle();
          await tester.tap(find.text('屏蔽规则'));
          await tester.pumpAndSettle();
          expect(find.text('测试规则'), findsOneWidget);
        }
      }
      await host.receive(const MethodCall('hide', 11));
      await tester.pump();
      // Teardown may schedule one final focus or semantics update.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
