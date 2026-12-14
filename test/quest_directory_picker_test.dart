import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bean/dialog/quest_directory_picker.dart';
import 'package:kazumi/navigation.dart';
import 'package:kazumi/pages/video/quest_window.dart';
import 'package:path/path.dart' as path;

void main() {
  testWidgets(
    'Quest folder rows, back, cancel and confirm inside a resized window',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('quest-picker');
      addTearDown(() => root.deleteSync(recursive: true));
      final library = Directory(path.join(root.path, 'Kazumi _download'));
      Directory(path.join(library.path, '123_番剧')).createSync(recursive: true);
      File(path.join(root.path, 'video.mp4')).createSync();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavigatorKey,
          builder: (_, child) =>
              QuestWindow(aspectRatio: 16 / 9, child: child!),
          home: const Scaffold(),
        ),
      );
      Future<void> waitForListing() async {
        await tester.pump();
        for (
          var i = 0;
          i < 100 &&
              find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await tester.pumpAndSettle();
      }

      final result = QuestDirectoryPicker.show(
        root: root.path,
        title: '选择下载位置',
      );
      await waitForListing();
      expect(find.text('video.mp4'), findsNothing);
      expect(
        tester.getSize(find.byType(ListTile)).height,
        greaterThanOrEqualTo(64),
      );
      await tester.tap(find.byType(ListTile));
      await waitForListing();
      await tester.tap(find.text('123_番剧'));
      await waitForListing();
      expect(find.text('没有子文件夹'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await waitForListing();
      expect(find.text('123_番剧'), findsOneWidget);
      await tester.tap(find.byTooltip('上一级'));
      await waitForListing();
      await tester.tap(find.text('Kazumi _download'));
      await waitForListing();
      await tester.tap(find.text('选择此目录'));
      await tester.pumpAndSettle();
      expect(await result, library.path);

      final cancelled = QuestDirectoryPicker.show(
        root: root.path,
        title: '选择下载位置',
      );
      await waitForListing();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await cancelled, isNull);
    },
  );
}
