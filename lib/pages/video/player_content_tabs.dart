import 'package:flutter/material.dart';

import 'package:kazumi/bean/widget/connected_tabs.dart';
import 'package:kazumi/pages/video/player_panel_layout.dart';

class PlayerContentTabs extends StatelessWidget {
  const PlayerContentTabs({
    super.key,
    required this.controller,
    required this.onEpisodesSelected,
    this.onClose,
  });

  final TabController controller;
  final VoidCallback onEpisodesSelected;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasClose = onClose != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final gutter = playerPanelGutter(constraints.maxWidth);
        return Material(
          color: colors.surface,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              12,
              hasClose ? 12 : gutter,
              8,
            ),
            child: Row(
              children: [
                Expanded(
                  child: ConnectedTabs(
                    controller: controller,
                    labels: const ['选集', '评论'],
                    onSelected: (index) {
                      if (index == 0) onEpisodesSelected();
                    },
                  ),
                ),
                if (hasClose) ...[
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: '关闭面板',
                    onPressed: onClose,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(40, 40),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      backgroundColor: colors.surfaceContainer,
                      foregroundColor: colors.onSurfaceVariant,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Both pages stay mounted for the lifetime of the Quest window, including
/// when the first page is visible and the comments request is still pending.
class QuestEpisodePages extends StatefulWidget {
  const QuestEpisodePages({
    super.key,
    required this.controller,
    required this.children,
  });

  final TabController controller;
  final List<Widget> children;

  @override
  State<QuestEpisodePages> createState() => _QuestEpisodePagesState();
}

class _QuestEpisodePagesState extends State<QuestEpisodePages> {
  late final _pages = PageController(
    initialPage: widget.controller.index,
    keepPage: false,
  );

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_selectPage);
  }

  @override
  void didUpdateWidget(QuestEpisodePages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_selectPage);
    widget.controller.addListener(_selectPage);
    if (_pages.hasClients) _pages.jumpToPage(widget.controller.index);
  }

  void _selectPage() {
    final tabs = widget.controller;
    if (!tabs.indexIsChanging || !_pages.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(tabs.index);
    } else {
      _pages.animateToPage(
        tabs.index,
        duration: tabs.animationDuration,
        curve: Curves.ease,
      );
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_selectPage);
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView(
    controller: _pages,
    allowImplicitScrolling: true,
    onPageChanged: (index) {
      if (!widget.controller.indexIsChanging) widget.controller.index = index;
    },
    children: widget.children,
  );
}
