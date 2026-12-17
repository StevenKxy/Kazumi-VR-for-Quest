import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/bean/dialog/dialog.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/settings/environment_settings.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

void main() {
  testWidgets('player submenus open on click only and keep the panel visible', (
    tester,
  ) async {
    var held = false;
    var picked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: PlayerPanelHoldMenuAnchor(
              acquirePlayerPanelHold: () {
                held = true;
                return PlayerPanelHold(onRelease: () => held = false);
              },
              onVisibilityChanged: (_) {},
              builder: (_, toggle) =>
                  TextButton(onPressed: toggle, child: const Text('更多选项')),
              menuChildren: [
                PlayerClickSubmenu(
                  menuChildren: [
                    PlayerClickSubmenu(
                      menuChildren: [
                        KazumiMenuItem(
                          label: '湖畔星夜',
                          onPressed: () => picked = true,
                        ),
                      ],
                      child: const Text('内置全景'),
                    ),
                  ],
                  child: const Text('空间设置'),
                ),
                PlayerClickSubmenu(
                  menuChildren: [
                    KazumiMenuItem(label: '15 分钟', onPressed: () {}),
                  ],
                  child: const Text('定时关闭'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('更多选项');
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer();
    addTearDown(pointer.removePointer);
    for (final (parent, child) in [('空间设置', '内置全景'), ('内置全景', '湖畔星夜')]) {
      await pointer.moveTo(tester.getCenter(find.text(parent)));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(child), findsNothing);
      await tap(parent);
      expect(find.text(child), findsOneWidget);
      expect(held, isTrue);
      await pointer.moveTo(tester.getCenter(find.text(child)));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(child), findsOneWidget);
      expect(find.text(parent), findsOneWidget);
    }
    expect(find.text('定时关闭'), findsNothing);
    await tap('内置全景');
    expect(find.text('湖畔星夜'), findsNothing);
    await tap('空间设置');
    await pointer.moveTo(tester.getCenter(find.text('定时关闭')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('15 分钟'), findsNothing);
    await tap('定时关闭');
    expect(find.text('15 分钟'), findsOneWidget);
    expect(find.text('内置全景'), findsNothing);
    await tap('定时关闭');
    expect(find.text('15 分钟'), findsNothing);
    await tap('空间设置');
    await tap('内置全景');
    await tap('湖畔星夜');
    expect(picked, isTrue);
    expect(held, isFalse);
    expect(find.text('空间设置'), findsNothing);
  });

  testWidgets('settings can change panoramas repeatedly outside playback', (
    tester,
  ) async {
    final changes = <(String, Object?)>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(QuestTheater.channel, (call) async {
      changes.add((call.method, call.arguments));
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(QuestTheater.channel, null),
    );
    await tester.pumpWidget(const MaterialApp(home: EnvironmentSettingsPage()));
    for (final name in ['湖畔星夜', '山湖暮色', '暗场', '林间小径', '彩色透视']) {
      await tester.ensureVisible(find.text(name));
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }
    expect(changes, [
      ('builtinPanorama', 'lakeside_night'),
      ('builtinPanorama', 'qwantani_dusk_1'),
      ('panel', 'dark'),
      ('builtinPanorama', 'monks_forest'),
      ('panel', 'pass'),
    ]);
  });

  testWidgets(
    'cinema requires confirmation and remembers explicit acknowledgement',
    (tester) async {
      final calls = <Map<dynamic, dynamic>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      QuestTheater.cinema.value = false;
      messenger.setMockMethodCallHandler(QuestTheater.channel, (call) async {
        if (call.method == 'cinema') {
          final args = call.arguments as Map<dynamic, dynamic>;
          calls.add(args);
          return args['enabled'];
        }
        return null;
      });
      addTearDown(() {
        QuestTheater.cinema.value = false;
        messenger.setMockMethodCallHandler(QuestTheater.channel, null);
      });
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [KazumiDialog.observer],
          home: const EnvironmentSettingsPage(),
        ),
      );
      await tester.tap(find.text('沉浸影院'));
      await tester.pumpAndSettle();
      expect(find.text('进入沉浸影院'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(QuestTheater.cinema.value, isFalse);
      await tester.tap(find.text('沉浸影院'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认安全并进入'));
      await tester.pumpAndSettle();
      expect(calls.last['acknowledged'], isFalse);
      expect(QuestTheater.cinema.value, isTrue);
      await QuestTheater.setCinema(false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('沉浸影院'));
      await tester.pumpAndSettle();
      expect(find.text('进入沉浸影院'), findsOneWidget);
      await tester.tap(find.text('我已了解风险，不再提示'));
      await tester.tap(find.text('确认安全并进入'));
      await tester.pumpAndSettle();
      expect(calls.last['acknowledged'], isTrue);
      await QuestTheater.setCinema(false);
      await QuestTheater.setCinema(true);
      await tester.pumpAndSettle();
      expect(find.text('进入沉浸影院'), findsNothing);
      expect(QuestTheater.cinema.value, isTrue);
    },
  );
}
