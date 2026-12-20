import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazumi/services/quest_updates.dart';

void main() {
  test('Beta is opt-in for VR only and ignores unrelated previews', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode([
          for (final tag in [
            'V1.0.0',
            'V1.0.2-beta',
            'V1.0.10-beta',
            'V1.1.0-rc',
            'V1.0.11-beta',
            'V1.2.0',
            'V2.0.0-pre',
          ])
            {
              'tag_name': tag,
              'draft': tag == 'V1.0.11-beta',
              'prerelease': tag != 'V1.0.0' && tag != 'V1.0.2-beta',
            },
        ]),
        200,
      ),
    );
    expect((await QuestUpdates.fetch(client, QuestUpdates.vr))!.tag, 'V1.0.0');
    expect(
      (await QuestUpdates.fetch(
        client,
        QuestUpdates.original,
        includeBeta: true,
      ))!.tag,
      'V1.0.0',
    );
    final latest = await QuestUpdates.fetch(
      client,
      QuestUpdates.vr,
      includeBeta: true,
    );
    expect(latest!.tag, 'V1.0.10-beta');
    expect(latest.url, endsWith('/releases/tag/V1.0.10-beta'));
    expect(latest.newerThan('1.0.10-beta-dev'), isFalse);
    expect(latest.newerThan('1.0.10'), isFalse);
    expect(latest.newerThan('1.0.1-beta+20504'), isTrue);
    expect(latest.newerThan('1.1.0'), isFalse);
  });

  test('VR release supersedes its beta, including across minor versions', () {
    const stable = QuestRelease(QuestUpdates.vr, 'V1.3.4', '');
    const beta = QuestRelease(QuestUpdates.vr, 'V1.2.4-beta', '');
    expect(stable.newerThan(beta.tag), isTrue);
    expect(stable.newerThan('1.3.4-beta'), isTrue);
    expect(stable.newerThan('1.3.4-dev'), isFalse);
    expect(beta.newerThan('1.2.3'), isTrue);
    expect(beta.newerThan('1.2.4-beta'), isFalse);
    expect(beta.newerThan(stable.tag), isFalse);
  });

  test('channel choice applies before upstream fallback', () async {
    final client = MockClient((request) async {
      final vr = request.url.path.contains(QuestUpdates.vr);
      return http.Response(
        jsonEncode([
          {
            'tag_name': vr ? 'V99.0.1-beta' : 'v99.0.0',
            'draft': false,
            'prerelease': vr,
          },
        ]),
        200,
      );
    });
    expect(
      (await QuestUpdates.lookup(client, ''))!.repo,
      QuestUpdates.original,
    );
    expect(
      (await QuestUpdates.lookup(client, '', includeBeta: true))!.tag,
      'V99.0.1-beta',
    );
  });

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
