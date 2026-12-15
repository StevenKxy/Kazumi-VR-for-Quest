import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/pages/onboarding/onboarding_page.dart';
import 'package:kazumi/pages/onboarding/steps/mirror_settings_step.dart';
import 'package:kazumi/pages/settings/controller_guide.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final original = PathProviderPlatform.instance;
    final directory = await Directory.systemTemp.createTemp('kazumi-guide-');
    addTearDown(() async {
      PathProviderPlatform.instance = original;
      await Hive.close();
      await directory.delete(recursive: true);
    });
    PathProviderPlatform.instance = _Paths(directory.path);
    Hive.init(directory.path);
    await GStorage.init();
  });

  for (final skip in [true, false]) {
    testWidgets(
      'Quest onboarding can ${skip ? "skip" : "complete"} the guide',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(854, 480));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            home: OnboardingPage(pluginsController: PluginsController()),
          ),
        );
        Future<void> advance(String label) async {
          await tester.tap(find.text(label));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 450));
          await tester.pump(const Duration(milliseconds: 300));
        }

        await advance('同意并继续');
        expect(find.byType(ControllerGuide), findsOneWidget);
        if (!skip) {
          final animations = <String>{};
          for (var i = 0; i < 12; i++) {
            if (i < 11) {
              final image = tester.widget<Image>(find.byType(Image));
              final asset = (image.image as AssetImage).assetName;
              animations.add(asset);
              final data = await tester.runAsync(() => rootBundle.load(asset));
              expect(data!.lengthInBytes, greaterThan(0));
            }
            await tester.tap(find.byTooltip('下一项'));
            await tester.pump();
          }
          expect(animations, hasLength(11));
          expect(find.text('曲面与平面'), findsOneWidget);
        }
        await advance(skip ? '跳过指南并继续' : '继续');
        expect(find.byType(MirrorSettingsStep), findsOneWidget);
        expect(GStorage.getSetting(SettingsKeys.onboardingCompleted), isFalse);
      },
    );
  }
}
