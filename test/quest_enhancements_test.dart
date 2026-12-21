import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/pages/player/super_resolution_dialog.dart';
import 'package:kazumi/pages/download/enhancement_controls.dart';
import 'package:kazumi/services/download/enhancements.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'each completed download submits once, failed and partial files wait',
    () async {
      const channel = MethodChannel('com.kazumi.vr/enhance');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = Enhancements(supported: true);
      DownloadEpisode ep(int number) => DownloadEpisode(
        number,
        '',
        0,
        DownloadStatus.downloading,
        0,
        0,
        0,
        '/episodes/$number/video.mp4',
        '',
        '',
        null,
        '',
        0,
        '',
        enhancementMode: 3,
        enhancementHeight: 1080,
      );
      final a = ep(1), b = ep(2);
      expect(await service.afterDownload(a), isFalse);
      b.status = DownloadStatus.failed;
      expect(await service.afterDownload(b), isFalse);
      expect(calls, isEmpty);
      a.status = DownloadStatus.completed;
      expect(await service.afterDownload(a), isTrue);
      expect(await service.afterDownload(a), isFalse);
      expect(calls.single.method, 'enqueue');
      expect(calls.single.arguments, {
        'source': a.localM3u8Path,
        'mode': 3,
        'targetHeight': 1080,
      });
      b.status = DownloadStatus.completed;
      expect(await service.afterDownload(b), isTrue);
      expect(calls.last.arguments['source'], b.localM3u8Path);
    },
  );

  testWidgets(
    'local variants are exclusive and failed switches retain selection',
    (tester) async {
      bool allow = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 410,
              height: 548,
              child: SuperResolutionDialog(
                mode: SuperResolutionMode.off,
                shader: SuperResolutionShader.fragment,
                versions: const [
                  EnhancementVersion(
                    id: 'efficient-1080',
                    mode: 2,
                    targetHeight: 1080,
                    path: '/enhancements/efficient.mp4',
                  ),
                  EnhancementVersion(
                    id: 'quality-1440',
                    mode: 3,
                    targetHeight: 1440,
                    path: '/enhancements/quality.mp4',
                  ),
                ],
                onLocal: (id) async => id == 'efficient-1080',
                onReturn: (_) async => allow,
                onChanged: (_) => fail('Unexpected live shader change'),
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('本地增强'));
      await tester.pumpAndSettle();
      expect(find.text('本地增强 · 1K · 效率'), findsOneWidget);
      await tester.tap(find.text('原生').last);
      await tester.pumpAndSettle();
      expect(find.text('本地增强 · 1K · 效率'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('本地增强 · 1K · 效率'), findsOneWidget);
      allow = true;
      await tester.tap(find.text('效率'));
      await tester.pumpAndSettle();
      expect(find.text('本地增强'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('download quality controls select optimization output settings', (
    tester,
  ) async {
    var height = 1080;
    var mode = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 620,
              child: DownloadQualityOptions(
                quality: height,
                mode: mode,
                onQualityChanged: (value) => height = value,
                onModeChanged: (value) => mode = value,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('优化输出'), findsOneWidget);
    expect(find.textContaining('不会改变下载源画质'), findsOneWidget);
    await tester.tap(find.text('2K'));
    await tester.pumpAndSettle();
    expect(height, 1440);
    await tester.tap(find.text('强'));
    await tester.pumpAndSettle();
    expect(mode, 3);
    expect(tester.takeException(), isNull);
  });
}
