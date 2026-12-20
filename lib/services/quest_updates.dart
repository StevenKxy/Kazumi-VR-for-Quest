import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:kazumi/pages/about/about_widgets.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/version.dart';

class QuestRelease {
  const QuestRelease(this.repo, this.tag, this.notes);
  final String repo, tag, notes;
  String get url =>
      'https://github.com/$repo/releases/tag/${Uri.encodeComponent(tag)}';

  static String? stable(String value) => RegExp(
    r'^[vV]?(\d+\.\d+\.\d+)(?:\+[\w.-]+)?$',
  ).firstMatch(value.trim())?.group(1);

  static final _version = RegExp(
    r'^(?:pre\s*|[vV])?(\d+\.\d+\.\d+)(-beta)?(?:-dev)?(?:\+[\w.-]+)?$',
  );
  static final _betaTag = RegExp(r'^[vV]?\d+\.\d+\.\d+-beta$');
  bool get beta => repo == QuestUpdates.vr && _betaTag.hasMatch(tag);

  bool newerThan(String current) {
    final next = beta ? _version.firstMatch(tag)?.group(1) : stable(tag);
    final match = _version.firstMatch(current.trim());
    if (next == null || match == null) return false;
    final local = match.group(1)!;
    if (next != local) return needUpdate(local, next);
    // Same numeric build: a stable release supersedes its beta.
    return !beta && (match.group(2) != null || current.startsWith('pre'));
  }
}

class QuestUpdates {
  static const vr = 'StevenKxy/Kazumi-VR-for-Quest';
  static const original = 'Predidit/Kazumi';
  static bool _started = false;
  static int _generation = 0;

  static Future<QuestRelease?> fetch(
    http.Client client,
    String repo, {
    bool includeBeta = false,
  }) async {
    final response = await client
        .get(
          Uri.https('api.github.com', '/repos/$repo/releases', {
            'per_page': '100',
          }),
          headers: {
            'User-Agent': 'Kazumi-VR',
            'Accept': 'application/vnd.github+json',
          },
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const FormatException('GitHub 请求受限，请稍后重试。');
    }
    if (response.statusCode != 200)
      throw const FormatException('无法读取 GitHub 发布记录。');
    QuestRelease? best;
    for (final release in jsonDecode(utf8.decode(response.bodyBytes)) as List) {
      if (release['draft'] != false) continue;
      final tag = release['tag_name'];
      if (tag is! String) continue;
      final candidate = QuestRelease(
        repo,
        tag,
        (release['body'] as String? ?? '').trim(),
      );
      if (candidate.beta) {
        if (!includeBeta) continue;
      } else if (release['prerelease'] != false ||
          QuestRelease.stable(tag) == null) {
        continue;
      }
      if (best == null || candidate.newerThan(best.tag)) best = candidate;
    }
    return best;
  }

  static String baseline(String stored) {
    final base = ApiEndpoints.upstreamVersion;
    return QuestRelease(original, stored, '').newerThan(base) ? stored : base;
  }

  static Future<QuestRelease?> lookup(
    http.Client client,
    String previous, {
    bool includeBeta = false,
    bool Function()? active,
  }) async {
    final own = await fetch(client, vr, includeBeta: includeBeta);
    if (own?.newerThan(ApiEndpoints.version) == true) return own;
    if (active?.call() == false) return null;
    final upstream = await fetch(client, original);
    return upstream?.newerThan(baseline(previous)) == true ? upstream : null;
  }

  static Future<void> check(BuildContext context, {bool manual = false}) async {
    bool enabled() =>
        manual || GStorage.getSetting(SettingsKeys.autoQuestUpdates);
    if (!enabled() || (!manual && _started)) return;
    _started = true;
    final ticket = ++_generation;
    final includeBeta = GStorage.getSetting(SettingsKeys.includeQuestBeta);
    bool active() =>
        ticket == _generation &&
        context.mounted &&
        enabled() &&
        includeBeta == GStorage.getSetting(SettingsKeys.includeQuestBeta);
    final stored = GStorage.getSetting(SettingsKeys.lastUpstream);
    final previous = baseline(
      stored.isEmpty
          ? GStorage.getSetting(SettingsKeys.ignoredUpstream)
          : stored,
    );
    if (previous != stored)
      await GStorage.putSetting(SettingsKeys.lastUpstream, previous);
    if (!context.mounted || !active()) return;
    final client = http.Client();
    String? failure;
    Future<QuestRelease?> read() async {
      try {
        return await lookup(
          client,
          manual ? ApiEndpoints.upstreamVersion : previous,
          includeBeta: includeBeta,
          active: active,
        );
      } on TimeoutException {
        failure = '连接 GitHub 超时，请稍后重试。';
      } on FormatException catch (e) {
        failure = e.message.startsWith('GitHub')
            ? e.message
            : '无法读取 GitHub 发布记录。';
      } catch (_) {
        failure = '检查更新失败，请检查网络连接。';
      }
      return null;
    }

    if (manual)
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('正在检查更新…'),
          duration: Duration(seconds: 1),
        ),
      );
    final release = await read().whenComplete(client.close);
    if (!context.mounted ||
        !active() ||
        (!manual && ModalRoute.of(context)?.isCurrent == false))
      return;
    if (release == null) {
      if (manual)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              failure ??
                  (includeBeta
                      ? 'Kazumi VR 暂无新的正式版或测试版，原版 Kazumi 暂无新的正式版。'
                      : 'Kazumi VR 和原版 Kazumi 均无新的正式版本。'),
            ),
          ),
        );
      return;
    }
    final hasVr = release.repo == vr;
    final dialogResult = showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          release.beta
              ? 'Kazumi VR 有测试版更新'
              : hasVr
              ? 'Kazumi VR 有更新'
              : '原版 Kazumi 有更新',
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前${hasVr ? "版本" : "基于"} ${hasVr ? ApiEndpoints.version : ApiEndpoints.upstreamVersion}  →  最新 ${release.tag}',
                ),
                const SizedBox(height: 12),
                if (hasVr)
                  Text(
                    release.notes.isEmpty
                        ? '前往 GitHub 查看详情并下载 APK。'
                        : release.notes,
                  )
                else ...[
                  const Text(
                    '原版 Kazumi 有更新，但是 Kazumi VR 暂无更新，Kazumi VR 作者随缘更新，如果你认为本次有重大更新需要及时跟进，可以去 GitHub push VR 版作者速速更新～',
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(hasVr ? '前往 GitHub' : '查看原版更新'),
          ),
        ],
      ),
    );
    if (!hasVr && release.newerThan(previous)) {
      await GStorage.putSetting(
        SettingsKeys.lastUpstream,
        QuestRelease.stable(release.tag)!,
      );
    }
    final open = await dialogResult;
    if (open == true && context.mounted)
      await openAboutLink(context, release.url);
  }
}
