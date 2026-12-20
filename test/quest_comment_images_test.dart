import 'dart:io';
import 'package:kazumi/services/network/quest_window_images.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bbcode/bbcode_widget.dart';
import 'package:kazumi/bean/widget/bangumi_avatar.dart';
import 'package:kazumi/bean/widget/image_preview.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

void main() {
  testWidgets(
    'late comment images repaint and preview inside their side window',
    (tester) async {
      final ready = Completer<void>();
      QuestTheater.windowEngine = true;
      QuestWindowImage.resolvePath = (_) async {
        await ready.future;
        return File('assets/images/noface.jpeg').absolute.path;
      };
      final previousEnabled = QuestTheater.enabled;
      QuestTheater.enabled = true;
      addTearDown(() {
        QuestTheater.windowEngine = false;
        QuestWindowImage.resolvePath = null;
        QuestTheater.enabled = previousEnabled;
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              shrinkWrap: true,
              children: const [
                BangumiAvatar(
                  imageUrl: 'https://example.com/avatar.jpg',
                  radius: 18,
                ),
                BBCodeWidget(
                  bbcode: '[img]https://example.com/comment.jpg[/img]',
                ),
              ],
            ),
          ),
        ),
      );
      Future<void> renderFrames() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
        }
      }

      await renderFrames();
      ready.complete();
      await renderFrames();
      final comment = find.byType(BBCodeWidget);
      final image = find.descendant(
        of: comment,
        matching: find.byType(RawImage),
      );
      expect(image, findsOneWidget);
      expect(tester.widget<RawImage>(image).image, isNotNull);
      final avatar = find.descendant(
        of: find.byType(BangumiAvatar),
        matching: find.byType(RawImage),
      );
      expect(tester.widget<RawImage>(avatar).image, isNotNull);

      final context = tester.element(comment);
      final local = Navigator.of(context);
      unawaited(
        ImageViewer.show(
          context,
          imageUrls: ['https://example.com/comment.jpg'],
        ),
      );
      await renderFrames();
      expect(find.byType(ImageViewer), findsOneWidget);
      expect(local.canPop(), isTrue);
      await local.maybePop();
      await renderFrames();
      expect(find.byType(ImageViewer), findsNothing);
      expect(local.canPop(), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
