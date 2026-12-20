import 'package:kazumi/pages/settings/danmaku/danmaku_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/pages/my/my_controller.dart';

class DanmakuShieldEditor extends StatefulWidget {
  const DanmakuShieldEditor({
    super.key,
    required this.controller,
    this.remote,
    this.padding = const EdgeInsets.fromLTRB(24, 0, 24, 24),
  });

  final MyController? controller;
  final DanmakuMirror? remote;
  final EdgeInsetsGeometry padding;

  @override
  State<DanmakuShieldEditor> createState() => _DanmakuShieldEditorState();
}

class _DanmakuShieldEditorState extends State<DanmakuShieldEditor> {
  final TextEditingController textEditingController = TextEditingController();

  @override
  void dispose() {
    textEditingController.dispose();
    super.dispose();
  }

  Future<void> _addRule() async {
    final rule = textEditingController.text.trim();
    if (rule.isEmpty) return;
    final added = widget.remote == null
        ? await widget.controller!.addShieldList(rule)
        : await widget.remote!.send({'op': 'add', 'rule': rule}) == true;
    if (mounted && added && textEditingController.text.trim() == rule) {
      textEditingController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: widget.padding,
      children: [
        ContentSection(
          title: '添加规则',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: textEditingController,
                decoration: InputDecoration(
                  hintText: '关键词或 /正则表达式/',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  suffixIcon: IconButton(
                    tooltip: '添加规则',
                    onPressed: _addRule,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ),
                onSubmitted: (_) => _addRule(),
              ),
              const SizedBox(height: 8),
              Text(
                '用 / / 包裹正则表达式',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Observer(
          builder: (context) {
            final rules =
                (widget.remote?.rules ?? widget.controller!.shieldList)
                    .toList();
            if (rules.isEmpty) {
              return const GeneralEmptyState(
                icon: Icons.filter_alt_off_rounded,
                title: '还没有屏蔽规则',
                compact: true,
              );
            }
            return ContentSection.group(
              title: '已添加 · ${rules.length}',
              children: [
                for (final rule in rules)
                  ListTile(
                    title: Text(rule),
                    subtitle: rule.startsWith('/') && rule.endsWith('/')
                        ? const Text('正则表达式')
                        : null,
                    trailing: IconButton(
                      tooltip: '删除规则',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => widget.remote == null
                          ? widget.controller!.removeShieldList(rule)
                          : widget.remote!.send({'op': 'remove', 'rule': rule}),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
