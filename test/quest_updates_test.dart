import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazumi/services/quest_updates.dart';

void main() {
  test(
    'stable release selection ignores previews, drafts and invalid tags',
    () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode([
            for (final tag in [
              'V0.0.2-pre',
              'v0.1.0',
              'V0.10.0',
              'V0.2.0',
              'junk',
              '9.0.0',
              '10.0.0',
            ])
              {
                'tag_name': tag,
                'draft': tag == '9.0.0',
                'prerelease': tag == '10.0.0',
              },
          ]),
          200,
        ),
      );
      final latest = await QuestUpdates.fetch(client, QuestUpdates.vr);
      expect(latest!.tag, 'V0.10.0');
      expect(latest.newerThan('pre0.0.2-dev'), isTrue);
      expect(latest.newerThan('pre0.10.0'), isTrue);
      expect(latest.newerThan('0.10.0'), isFalse);
      expect(latest.newerThan('2.5.0'), isFalse);
    },
  );

  test('empty release list and rate limiting are distinct', () async {
    expect(
      await QuestUpdates.fetch(
        MockClient((_) async => http.Response('[]', 200)),
        QuestUpdates.vr,
      ),
      isNull,
    );
    for (final code in [403, 429]) {
      await expectLater(
        QuestUpdates.fetch(
          MockClient((_) async => http.Response('', code)),
          QuestUpdates.original,
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'VR takes priority and upstream alerts advance once per release',
    () async {
      final calls = <String>[];
      var vrAvailable = true;
      final client = MockClient((request) async {
        calls.add(request.url.path);
        final vr = request.url.path.contains(QuestUpdates.vr);
        return http.Response(
          jsonEncode([
            if (!vr || vrAvailable)
              {
                'tag_name': vr ? '99.0.0' : 'v99.1.0',
                'draft': false,
                'prerelease': false,
              },
          ]),
          200,
        );
      });
      expect((await QuestUpdates.lookup(client, ''))?.repo, QuestUpdates.vr);
      expect(calls, hasLength(1));
      vrAvailable = false;
      expect(
        (await QuestUpdates.lookup(client, ''))?.repo,
        QuestUpdates.original,
      );
      expect(await QuestUpdates.lookup(client, '99.1.0'), isNull);
      expect(await QuestUpdates.lookup(client, '99.2.0'), isNull);
      expect(
        await QuestUpdates.lookup(client, '', active: () => false),
        isNull,
      );
      expect(calls, hasLength(8));
    },
  );
}
