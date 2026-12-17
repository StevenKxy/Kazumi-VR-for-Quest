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
  testWidgets(
    'side window text fields retain their Flutter view and accept input',
    (tester) async {
      const channel = MethodChannel('com.kazumi.vr/side');
      final messenger = tester.binding.defaultBinaryMessenger;
      int? id;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') id = call.arguments as int;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              QuestSidePanel(
                onClose: () {},
                builder: (_) =>
                    Center(child: TextField(controller: controller)),
              ),
            ],
          ),
        ),
      );
      final field = tester.element(find.byType(TextField));
      expect(View.maybeOf(field), same(tester.view));
      for (final action in [0, 1]) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('pointer', [id, action, .5, .5, 1000 + action * 50]),
          ),
          (data) => channel.codec.decodeEnvelope(data!),
        );
        await tester.pump();
      }
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('测试弹幕源');
      await tester.pump();
      expect(controller.text, '测试弹幕源');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
    const channel = MethodChannel('com.kazumi.vr/side');
    final messenger = tester.binding.defaultBinaryMessenger;
    int? id;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') id = call.arguments as int;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final root = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: root,
        home: Stack(
          children: [
            QuestSidePanel(
              builder: (_) => const Text('本集评论'),
              onClose: () => fail('B should dismiss the nested dialog first'),
            ),
          ],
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
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('back', id)),
      (data) => channel.codec.decodeEnvelope(data!),
    );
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
    const side = MethodChannel('com.kazumi.vr/side');
    messenger.setMockMethodCallHandler(side, (_) async => null);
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
      final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(sliders.map((s) => s.value), [2.1, 12, 90]);
      sliders[0].onChanged!(1.5);
      sliders[1].onChanged!(-30);
      sliders[2].onChanged!(360);
      await tester.pump();
      expect(calls.last.method, 'previewCenter');
      expect(calls.last.arguments, [1.5, -30, 360]);
      // The editor is inside the offscreen Navigator of the Quest panel.
      tester
          .widget<TextButton>(
            find.ancestor(
              of: find.text('1.50 米'),
              matching: find.bySubtype<TextButton>(),
            ),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(QuestSidePanel),
          matching: find.byType(AlertDialog),
        ),
        findsOneWidget,
      );
      for (final digit in ['2', '.', '1', '7', '确定']) {
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text(digit),
                matching: find.bySubtype<FilledButton>(),
              ),
            )
            .onPressed!();
        await tester.pumpAndSettle();
      }
      expect(calls.last.arguments, [2.17, -30, 360]);
      final button = find.widgetWithText(
        save ? FilledButton : TextButton,
        save ? '保存' : '取消',
      );
      tester.widget<ButtonStyleButton>(button).onPressed!();
      await tester.pumpAndSettle();
      expect(calls.last.method, 'finishCenterPreview');
      expect(calls.last.arguments, save);
      expect(find.text('荧幕预览'), findsNothing);
    }
  });

  testWidgets('side panel slider drag retains the primary pointer button', (
    tester,
  ) async {
    const channel = MethodChannel('com.kazumi.vr/side');
    final messenger = tester.binding.defaultBinaryMessenger;
    int? id;
    var value = 0.0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') id = call.arguments as int;
      return null;
    });
    Future<void> send(String method, dynamic args) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)),
        (data) => channel.codec.decodeEnvelope(data!),
      );
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: QuestWindow(
          aspectRatio: 2.4,
          child: Stack(
            children: [
              QuestSidePanel(
                onClose: () {},
                builder: (_) => Material(
                  child: Center(
                    child: Slider(
                      value: value,
                      min: 0,
                      max: 40,
                      divisions: 40,
                      onChanged: (next) => value = next,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await send('pointer', [id, 0, .5, .5, 800]);
    await send('pointer', [id, 1, .5, .5, 860]);
    expect(value, 20);
    await send('pointer', [id, 0, .05, .5, 1000]);
    await send('pointer', [id, 2, .8, .5, 1040]);
    await send('pointer', [id, 1, .8, .5, 1080]);
    expect(value, greaterThan(25));
    await tester.pumpWidget(const SizedBox.shrink());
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
      SuperResolutionSelection? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 410,
              height: 548,
              child: SuperResolutionDialog(
                mode: SuperResolutionMode.off,
                shader: SuperResolutionShader.fragment,
                onFinish: (value) => selected = value,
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
      await tester.tap(find.text('效率档'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      expect(selected, (
        SuperResolutionMode.efficiency,
        SuperResolutionShader.fragment,
      ));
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

  testWidgets(
    'stick drags scroll the resized side page and cancellation prevents clicks',
    (tester) async {
      const channel = MethodChannel('com.kazumi.vr/side');
      final messenger = tester.binding.defaultBinaryMessenger;
      int? id;
      var taps = 0;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') id = call.arguments as int;
        return null;
      });
      Future<void> send(String method, dynamic args) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, args)),
          (data) => channel.codec.decodeEnvelope(data!),
        );
        await tester.pump();
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              QuestSidePanel(
                onClose: () {},
                builder: (context) => ListView.builder(
                  controller: scroll,
                  itemExtent: 64,
                  itemCount: 100,
                  itemBuilder: (_, index) => TextButton(
                    onPressed: () => taps++,
                    child: Text('第$index集'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      final initialSize = tester.getSize(find.byType(ListView));
      expect(initialSize.width, closeTo(360 / .875, .01));
      expect(initialSize.height, closeTo(480 / .875, .01));
      await send('layout', [id, 1.25]);
      await send('pointer', [id, 0, .5, .6, 1000]);
      await send('pointer', [id, 3, .5, .6, 1010]);
      await send('pointer', [id, 1, .5, .6, 1020]);
      expect(taps, 0);
      await send('pointer', [id, 0, .5, .6, 1100]);
      await send('pointer', [id, 2, .5, .51, 1140]);
      await send('pointer', [id, 2, .5, .36, 1210]);
      await send('pointer', [id, 1, .5, .36, 1270]);
      expect(scroll.offset, greaterThan(0));
      expect(taps, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('side panel handles taps and back independently of playback', (
    tester,
  ) async {
    const channel = MethodChannel('com.kazumi.vr/side');
    final messenger = tester.binding.defaultBinaryMessenger;
    int? id;
    var closed = false;
    var mainTaps = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') id = call.arguments as int;
      return null;
    });
    Future<void> send(String method, dynamic arguments) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (data) => channel.codec.decodeEnvelope(data!),
      );
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => mainTaps++,
              ),
            ),
            QuestSidePanel(
              onClose: () => closed = true,
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const Text('线路'))),
                  child: const Text('选集'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(id, isNotNull);
    await tester.tapAt(const Offset(180, 240));
    expect(mainTaps, 1);
    await send('pointer', [id, 0, 0.5, 0.5, 1000]);
    await send('pointer', [id, 1, 0.5, 0.5, 1100]);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('线路'), findsOneWidget);
    expect(mainTaps, 1);
    await send('back', id);
    await tester.pump(const Duration(milliseconds: 500));
    expect(closed, isFalse);
    expect(find.text('选集'), findsOneWidget);
    await send('back', id);
    expect(closed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'distinct windows keep taps and layout, repeated opens reuse a window',
    (tester) async {
      const channel = MethodChannel('com.kazumi.vr/side');
      final messenger = tester.binding.defaultBinaryMessenger;
      final ids = <int>[];
      final closed = <int>[];
      final taps = <int>[];
      final group = GlobalKey<QuestPanelGroupState>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') ids.add(call.arguments as int);
        if (call.method == 'close') closed.add(call.arguments as int);
        return null;
      });
      Future<void> send(String method, dynamic args) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, args)),
          (data) => channel.codec.decodeEnvelope(data!),
        );
        await tester.pump();
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Stack(children: [QuestPanelGroup(key: group)]),
        ),
      );
      for (var i = 0; i < 3; i++) {
        group.currentState!.open(
          QuestPanelKind.values[i],
          (close) => GestureDetector(
            key: ValueKey(i),
            behavior: HitTestBehavior.opaque,
            onTap: () => taps.add(i),
            child: const SizedBox.expand(),
          ),
        );
      }
      await tester.pump();
      group.currentState!.open(
        QuestPanelKind.episodes,
        (close) => fail('duplicate'),
      );
      await tester.pump();
      expect(ids.toSet(), hasLength(3));
      await send('layout', [ids[1], 1.25]);
      expect(
        tester.getSize(find.byKey(const ValueKey(1))).aspectRatio,
        closeTo(1.25, .001),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey(0))).aspectRatio,
        closeTo(.75, .001),
      );
      for (final id in ids) {
        await send('pointer', [id, 0, .5, .5, 1000]);
      }
      for (final id in ids.reversed) {
        await send('pointer', [id, 1, .5, .5, 1050]);
      }
      expect(taps, [2, 1, 0]);
      await send('dismiss', ids[1]);
      await send('back', ids[2]);
      expect(closed, [ids[1], ids[2]]);
      await send('pointer', [ids.first, 0, .5, .5, 2000]);
      await send('pointer', [ids.first, 1, .5, .5, 2050]);
      expect(taps, [2, 1, 0, 0]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(closed.last, ids.first);
    },
  );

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
