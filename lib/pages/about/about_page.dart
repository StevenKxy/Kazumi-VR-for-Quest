import 'package:kazumi/services/quest_updates.dart';
import 'package:flutter/material.dart';

import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/pages/about/about_widgets.dart';
import 'package:kazumi/request/config/api_endpoints.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
    title: const Text('关于'),
    body: AboutContent(
      children: [
        const _ProjectHeader(),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, constraints) {
            final sections = [
              ContentSection.group(
                title: '项目',
                children: const [
                  _ProjectLinks('源代码', ''),
                  _ProjectLinks('问题反馈', '/issues'),
                  AboutLinkTile(
                    icon: Icons.language_rounded,
                    title: '原版 Kazumi 主页',
                    url: ApiEndpoints.projectUrl,
                  ),
                  AboutLinkTile(
                    icon: Icons.forum_rounded,
                    title: '原版 Kazumi Telegram',
                    url: ApiEndpoints.telegramGroup,
                  ),
                ],
              ),
              ContentSection.group(
                title: '开源',
                children: [
                  const AboutLinkTile(
                    icon: Icons.handshake_outlined,
                    title: '原版 Kazumi 贡献指南',
                    url:
                        '${ApiEndpoints.sourceUrl}/blob/main/static/doc/CONTRIBUTING.md',
                  ),
                  const AboutLinkTile.route(
                    icon: Icons.favorite_outline_rounded,
                    title: '致谢',
                    route: '/settings/about/credits',
                  ),
                  const AboutLinkTile(
                    icon: Icons.balance_rounded,
                    title: 'GPL-3.0 许可证',
                    url: '${ApiEndpoints.sourceUrl}/blob/main/LICENSE',
                  ),
                  const AboutLinkTile.route(
                    icon: Icons.description_outlined,
                    title: '第三方许可证',
                    route: '/settings/about/license',
                  ),
                ],
              ),
            ];
            if (constraints.maxWidth >= 640 &&
                MediaQuery.textScalerOf(context).scale(14) < 21) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: sections[0]),
                  const SizedBox(width: 16),
                  Expanded(child: sections[1]),
                ],
              );
            }
            return Column(
              children: [sections[0], const SizedBox(height: 24), sections[1]],
            );
          },
        ),
      ],
    ),
  );
}

class _ProjectLinks extends StatelessWidget {
  const _ProjectLinks(this.title, this.suffix);

  final String title;
  final String suffix;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.tonal(
              onPressed: () => openAboutLink(
                context,
                'https://github.com/StevenKxy/Kazumi-VR-for-Quest$suffix',
              ),
              child: const Text('Quest 版'),
            ),
            OutlinedButton(
              onPressed: () =>
                  openAboutLink(context, '${ApiEndpoints.sourceUrl}$suffix'),
              child: const Text('原版 Kazumi'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _ProjectHeader extends StatelessWidget {
  const _ProjectHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Kazumi VR for Quest',
              style: theme.textTheme.displayMedium?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${ApiEndpoints.version} · 基于 Kazumi ${ApiEndpoints.upstreamVersion}',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '针对 Meta Quest 的空间窗口、手柄操作和沉浸式观影进行适配。',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.system_update_alt),
                label: const Text('检查更新'),
                onPressed: () => QuestUpdates.check(context, manual: true),
              ),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => openAboutLink(
                  context,
                  '${ApiEndpoints.sourceUrl}/releases',
                ),
                child: const Text('原版 Kazumi 更新日志'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
