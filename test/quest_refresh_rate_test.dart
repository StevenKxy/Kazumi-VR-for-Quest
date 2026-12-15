import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/pages/settings/displaymode_settings.dart';
import 'package:kazumi/services/platform/quest_theater.dart';

void main() {
  testWidgets(
    'Quest reports rejected rates and warns before requesting 120 Hz',
    (tester) async {
      final requests = <int>[];
      var actual = 90;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        QuestTheater.channel,
        (call) async {
          if (call.method == 'getRate') return actual;
          expect(call.method, 'setRate');
          final requested = call.arguments as int;
          requests.add(requested);
          if (requested == 60) return false;
          if (requested == 120) actual = requested;
          return true;
        },
      );
      await tester.pumpWidget(const MaterialApp(home: SetDisplayMode()));
      await tester.pumpAndSettle();
      for (final rate in [60, 72, 90, 120]) {
        expect(find.text('$rate Hz'), findsOneWidget);
      }
      await tester.tap(find.text('60 Hz'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未接受 60 Hz'), findsOneWidget);
      await tester.tap(find.text('72 Hz'));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.textContaining('实际仍为 90 Hz'), findsOneWidget);
      await tester.tap(find.text('120 Hz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(requests, [60, 72]);
      await tester.tap(find.text('120 Hz'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      expect(requests, [60, 72, 120]);
      expect(find.text('当前刷新率 120 Hz'), findsOneWidget);
    },
  );
}
