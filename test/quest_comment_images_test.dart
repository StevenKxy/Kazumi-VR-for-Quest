import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
// ignore: depend_on_referenced_packages
import 'package:file/memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bbcode/bbcode_widget.dart';
import 'package:kazumi/bean/widget/bangumi_avatar.dart';
import 'package:kazumi/bean/widget/image_preview.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

class _Images extends Fake implements BaseCacheManager {
  final ready = Completer<void>();
  late final FileInfo image;

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    await ready.future;
    yield image;
  }
}

void main() {
  testWidgets(
    'late comment images repaint and preview inside their side window',
    (tester) async {
      final cache = _Images();
      final bytes = await rootBundle.load('assets/images/noface.jpeg');
      final file = MemoryFileSystem().file('/comment.jpg')
        ..writeAsBytesSync(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      cache.image = FileInfo(
        file,
        FileSource.Cache,
        DateTime(2100),
        'https://example.com/comment.jpg',
      );
      CachedNetworkImageProvider.defaultCacheManager = cache;
      final previousEnabled = QuestTheater.enabled;
      QuestTheater.enabled = true;
      addTearDown(() {
        QuestTheater.enabled = previousEnabled;
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      });
      const channel = MethodChannel('com.kazumi.vr/side');
      final messenger = tester.binding.defaultBinaryMessenger;
      int? id;
      var frames = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          id = call.arguments as int;
          messenger.setMockMessageHandler('com.kazumi.vr/side/frame/$id', (
            data,
          ) async {
            frames++;
            return null;
          });
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMessageHandler('com.kazumi.vr/side/frame/$id', null);
      });
      final root = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: root,
          home: Stack(
            children: [
              QuestSidePanel(
                onClose: () =>
                    fail('preview back must keep the comment window open'),
                builder: (_) => ListView(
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
            ],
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
      final initialFrames = frames;
      expect(initialFrames, greaterThan(0));
      cache.ready.complete();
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
      expect(frames, greaterThan(initialFrames));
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
      expect(root.currentState!.canPop(), isFalse);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('back', id)),
        (data) => channel.codec.decodeEnvelope(data!),
      );
      await renderFrames();
      expect(find.byType(ImageViewer), findsNothing);
      expect(local.canPop(), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
