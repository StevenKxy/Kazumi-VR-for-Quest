import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:media_kit/media_kit.dart';

class _Player extends Fake implements Player, PlayerStream {
  final params = StreamController<VideoParams>.broadcast();

  @override
  PlayerStream get stream => this;

  @override
  Stream<VideoParams> get videoParams => params.stream;
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<MethodCall> calls;
  late int active;

  setUp(() {
    calls = [];
    active = 0;
    messenger.setMockMethodCallHandler(QuestTheater.channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'acquire':
          return ++active;
        case 'aspect':
          return call.arguments['session'] == active;
        case 'release':
          return null;
        default:
          fail('Unexpected method ${call.method}');
      }
    });
  });

  tearDown(
    () => messenger.setMockMethodCallHandler(QuestTheater.channel, null),
  );

  test(
    'reopening the same size video binds and shows a fresh session',
    () async {
      for (var i = 1; i <= 2; i++) {
        final player = _Player();
        final display = QuestTheater();
        await display.attach(player);
        player.params.add(const VideoParams());
        player.params.add(const VideoParams(dw: 1920, dh: 1080));
        // Later stream format changes must not override a user-resized panel.
        player.params.add(const VideoParams(dw: 1280, dh: 960));
        await display.waitForDisplay();
        await Future<void>.delayed(Duration.zero);
        expect(calls.last.arguments, {'session': i, 'ratio': 16 / 9});
        await display.release();
        await player.params.close();
      }
      expect(calls.map((call) => call.method), [
        'acquire',
        'aspect',
        'release',
        'acquire',
        'aspect',
        'release',
      ]);
    },
  );

  test(
    'leaving during load cancels the wait and releases only the old session',
    () async {
      final first = QuestTheater();
      final second = QuestTheater();
      final oldPlayer = _Player();
      final newPlayer = _Player();
      await first.attach(oldPlayer);
      final cancelled = expectLater(first.waitForDisplay(), throwsStateError);
      await second.attach(newPlayer);
      await first.release();
      await cancelled;
      expect(calls.last.arguments, 1);
      oldPlayer.params.add(const VideoParams(dw: 800, dh: 600));
      newPlayer.params.add(const VideoParams(dw: 1920, dh: 1080, rotate: 90));
      await second.waitForDisplay();
      expect(calls.where((call) => call.method == 'aspect').single.arguments, {
        'session': 2,
        'ratio': 9 / 16,
      });
      await second.release();
      await oldPlayer.params.close();
      await newPlayer.params.close();
    },
  );
}
