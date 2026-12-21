import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/navigation.dart';
import 'package:kazumi/bean/dialog/dialog.dart';
import 'package:kazumi/modules/bangumi/bangumi_relation.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/pages/player/super_resolution_dialog.dart';
import 'package:kazumi/pages/settings/recenter_settings.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/pages/video/quest_window.dart';

void main() {
  const side = MethodChannel('com.kazumi.vr/side');
  Future<void> send(WidgetTester tester, String method, dynamic args) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      side.name,
      side.codec.encodeMethodCall(MethodCall(method, args)),
      (reply) => side.codec.decodeEnvelope(reply!),
    );
    await tester.pump();
  }

  testWidgets('side engine fields accept touch and keyboard input', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: QuestWindow(
          aspectRatio: .75,
          child: Material(
            child: Center(child: TextField(controller: controller)),
          ),
        ),
      ),
    );
    final field = tester.element(find.byType(TextField));
    expect(View.maybeOf(field), same(tester.view));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.enterText('测试弹幕源');
    await tester.pump();
    expect(controller.text, '测试弹幕源');
  });

  testWidgets(
    'cinema screen can use square corners and restore rounded corners',
    (tester) async {
      Future<void> show(BorderRadius radius) async {
        await tester.pumpWidget(
          MaterialApp(
            home: QuestWindow(
              aspectRatio: 16 / 9,
              borderRadius: radius,
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        );
      }

      await show(BorderRadius.zero);
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
        BorderRadius.zero,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: QuestWindow(
            aspectRatio: 16 / 9,
            child: ColoredBox(color: Colors.black),
          ),
        ),
      );
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).borderRadius,
        BorderRadius.circular(20),
      );
    },
  );

  testWidgets('dialogs stay in the originating XR window', (tester) async {
    QuestTheater.windowEngine = true;
    addTearDown(() => QuestTheater.windowEngine = false);
    final root = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: root,
        home: Navigator(
          onGenerateRoute: (_) =>
              MaterialPageRoute(builder: (_) => const Text('本集评论')),
        ),
      ),
    );
    final context = tester.element(find.text('本集评论'));
    final local = Navigator.of(context);
    expect(local, isNot(same(root.currentState)));
    final result = KazumiDialog.show<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('本集预览')),
    );
    await tester.pumpAndSettle();
    expect(local.canPop(), isTrue);
    expect(root.currentState!.canPop(), isFalse);
    await local.maybePop();
    await tester.pumpAndSettle();
    await result;
    expect(local.canPop(), isFalse);
    expect(find.text('本集评论'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('recenter previews in place and commits only on save', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    late int id;
    messenger.setMockMethodCallHandler(side, (call) async {
      if (call.method == 'openDirect') {
        id = call.arguments['id'];
        expect(jsonDecode(call.arguments['state'])['initial'], [2.1, 12, 90]);
        return true;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(QuestTheater.channel, (call) async {
      calls.add(call);
      if (call.method == 'beginCenterPreview') return [2.1, 12.0, 90.0];
      return null;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRecenterSettings(context),
              child: const Text('回正'),
            ),
          ),
        ),
      ),
    );
    for (final save in [false, true]) {
      await tester.tap(find.text('回正'));
      await tester.pumpAndSettle();
      expect(find.text('荧幕预览'), findsOneWidget);
      await send(tester, 'action', [
        id,
        jsonEncode({
          'op': 'preview',
          'values': [2.17, -30.0, 360.0],
        }),
      ]);
      expect(calls.last.method, 'previewCenter');
      expect(calls.last.arguments, [2.17, -30, 360]);
      await send(tester, 'action', [
        id,
        jsonEncode({'op': save ? 'save' : 'close'}),
      ]);
      await tester.pumpAndSettle();
      expect(calls.last.method, 'finishCenterPreview');
      expect(calls.last.arguments, save);
      expect(find.text('荧幕预览'), findsNothing);
    }
  });

  testWidgets('local panel slider handles a trigger drag', (tester) async {
    double value = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: QuestWindow(
          aspectRatio: .75,
          child: Material(
            child: Center(
              child: Slider(value: value, onChanged: (v) => value = v),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(Slider));
    await tester.dragFrom(rect.center, Offset(rect.width * .32, 0));
    await tester.pumpAndSettle();
    expect(value, greaterThan(.7));
  });

  testWidgets('recenter waits two seconds and respects cancel', (tester) async {
    final events = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      QuestTheater.channel,
      (call) async {
        events.add(call);
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(navigatorKey: rootNavigatorKey, home: const Scaffold()),
    );
    final result = QuestTheater.recenter();
    await tester.pump();
    await QuestTheater.recenter();
    expect(find.textContaining('2 秒后'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('1 秒后'), findsOneWidget);
    expect(events, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await result;
    expect(events.single.method, 'panel');
    expect(events.single.arguments, 'center');
    await tester.pumpAndSettle();

    final cancelled = QuestTheater.recenter();
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await cancelled;
    expect(events, hasLength(1));
    expect(find.byType(Scaffold), findsOneWidget);
  });

  testWidgets(
    'resolution settings fill the side page and apply the selection',
    (tester) async {
      final selections = <SuperResolutionSelection>[];
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 410,
              height: 548,
              child: SuperResolutionDialog(
                mode: SuperResolutionMode.off,
                shader: SuperResolutionShader.fragment,
                onChanged: selections.add,
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(AlertDialog), findsNothing);
      final page = find
          .descendant(
            of: find.byType(SuperResolutionDialog),
            matching: find.byType(Material),
          )
          .first;
      expect(tester.getSize(page), const Size(410, 548));
      await tester.tap(find.text('仅优化'));
      await tester.pumpAndSettle();
      expect(closed, isFalse);
      await tester.tap(find.text('效率'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      expect(closed, isFalse);
      expect(selections, [
        (SuperResolutionMode.optimize, SuperResolutionShader.fragment),
        (SuperResolutionMode.efficiency, SuperResolutionShader.fragment),
        (SuperResolutionMode.off, SuperResolutionShader.fragment),
      ]);
      await tester.tap(find.text('完成'));
      expect(closed, isTrue);
      expect(selections, hasLength(3));
    },
  );

  testWidgets('resizing the screen reflows the page before video fit', (
    tester,
  ) async {
    const page = Key('page');
    Future<void> resize(double ratio) => tester.pumpWidget(
      MaterialApp(
        home: QuestWindow(
          aspectRatio: ratio,
          child: const ColoredBox(key: page, color: Colors.black),
        ),
      ),
    );
    await resize(16 / 9);
    expect(tester.getSize(find.byKey(page)).aspectRatio, closeTo(16 / 9, .001));
    await resize(4 / 3);
    final size = tester.getSize(find.byKey(page));
    expect(size, const Size(640, 480));
    const source = Size(1920, 1080);
    expect(
      applyBoxFit(BoxFit.contain, source, size).destination,
      const Size(640, 360),
    );
    expect(applyBoxFit(BoxFit.cover, source, size).destination, size);
  });

  test('related cards use the premiere year and ignore absent dates', () {
    BangumiRelation relation(Object? date) =>
        BangumiRelation.fromJson({'id': 1, 'type': 2, 'date': date});
    expect(relation('2024-10-01').year, '2024');
    expect(relation(1999).year, '1999');
    expect(relation(null).year, isNull);
    expect(relation('0000-00-00').year, isNull);
  });

  testWidgets('opening the first panel never intercepts main screen taps', (
    tester,
  ) async {
    final key = GlobalKey<QuestPanelGroupState>();
    final opening = Completer<bool>();
    final methods = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(side, (
      call,
    ) async {
      methods.add(call.method);
      return call.method == 'openDirect' ? opening.future : null;
    });
    int clicks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Center(
              child: TextButton(
                onPressed: () => clicks++,
                child: const Text('主屏'),
              ),
            ),
            QuestPanelGroup(key: key),
          ],
        ),
      ),
    );
    key.currentState!.open(WindowBinding.page(QuestPanelKind.episodes));
    await tester.pump();
    await tester.tap(find.text('主屏'));
    await tester.pump();
    expect(clicks, 1);
    opening.complete(false);
    await tester.pumpAndSettle();
    expect(find.byType(QuestSidePanel), findsNothing);
    expect(methods, ['openDirect', 'close']);
    await tester.tap(find.text('主屏'));
    expect(clicks, 2);
  });

  testWidgets('cancelled drag does not activate a list item', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: QuestWindow(
          aspectRatio: .75,
          child: Material(
            child: ListView.builder(
              controller: scroll,
              itemCount: 80,
              itemBuilder: (_, i) =>
                  ListTile(title: Text('item $i'), onTap: () => taps++),
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(ListView));
    await (await tester.startGesture(center)).cancel();
    await tester.dragFrom(center, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(taps, 0);
    expect(scroll.offset, greaterThan(0));
  });

  testWidgets('distinct windows route actions and ignore stale dismissals', (
    tester,
  ) async {
    final key = GlobalKey<QuestPanelGroupState>();
    final ids = <int>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(side, (
      call,
    ) async {
      if (call.method == 'openDirect') {
        ids.add(call.arguments['id']);
        expect(
          jsonDecode(call.arguments['state'])['kind'],
          call.arguments['kind'],
        );
        return true;
      }
      return null;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(children: [QuestPanelGroup(key: key)]),
      ),
    );
    final hits = <int>[];
    void open(int i) => key.currentState!.open(
      WindowBinding.page(
        QuestPanelKind.values[i],
        action: (cmd) async {
          hits.add(i);
          return null;
        },
      ),
    );
    open(0);
    open(1);
    open(0);
    await tester.pumpAndSettle();
    expect(ids, hasLength(2));
    for (final id in ids.reversed) {
      await send(tester, 'action', [
        id,
        jsonEncode({'op': 'tap'}),
      ]);
    }
    expect(hits, [1, 0]);
    await send(tester, 'dismiss', ids.first);
    open(0);
    await tester.pumpAndSettle();
    await send(tester, 'dismiss', ids.first);
    expect(ids, hasLength(3));
    expect(find.byType(QuestSidePanel), findsNWidgets(2));
  });

  testWidgets('Quest preloads comments once and releases both tabs on close', (
    tester,
  ) async {
    final tabs = TabController(length: 2, vsync: tester);
    addTearDown(tabs.dispose);
    final comments = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: QuestEpisodePages(
          controller: tabs,
          children: [
            const Text('选集'),
            StatefulBuilder(
              key: comments,
              builder: (context, setState) => const Text('评论'),
            ),
          ],
        ),
      ),
    );
    final state = comments.currentState;
    expect(state, isNotNull);
    tabs.animateTo(1);
    await tester.pumpAndSettle();
    expect(comments.currentState, same(state));
    expect(find.text('评论').hitTestable(), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(700, 0), 1500);
    await tester.pumpAndSettle();
    expect(tabs.index, 0);
    expect(comments.currentState, same(state));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(state!.mounted, isFalse);
  });
}
