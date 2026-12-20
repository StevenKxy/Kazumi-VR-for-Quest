import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/pages/settings/update_settings.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final old = PathProviderPlatform.instance;
    final root = await Directory.systemTemp.createTemp('quest-updates-');
    addTearDown(() async {
      PathProviderPlatform.instance = old;
      await Hive.close();
      await root.delete(recursive: true);
    });
    PathProviderPlatform.instance = _Paths(root.path);
    Hive.init(root.path);
    await Hive.openBox<dynamic>('setting', bytes: Uint8List(0));
    await GStorage.init();
  });

  testWidgets('Beta opt-in persists independently of automatic checks', (
    tester,
  ) async {
    const app = MaterialApp(home: UpdateSettingsPage());
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app);
    expect(GStorage.getSetting(SettingsKeys.includeQuestBeta), isFalse);
    expect(find.textContaining('稳定性难以保证'), findsOneWidget);
    await tester.tap(find.text('应用更新'));
    await tester.pumpAndSettle();
    final toggle = find.text('检查测试版更新');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(GStorage.getSetting(SettingsKeys.autoQuestUpdates), isFalse);
    expect(GStorage.getSetting(SettingsKeys.includeQuestBeta), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(GStorage.getSetting(SettingsKeys.includeQuestBeta), isFalse);
  });
}
