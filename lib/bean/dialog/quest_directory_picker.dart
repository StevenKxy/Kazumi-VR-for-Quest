import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog.dart';
import 'package:path/path.dart' as path;

class QuestDirectoryPicker extends StatefulWidget {
  const QuestDirectoryPicker({
    super.key,
    required this.root,
    required this.initialDirectory,
    required this.title,
  });

  final String root;
  final String initialDirectory;
  final String title;

  static Future<String?> show({
    required String root,
    required String title,
    String? initialDirectory,
  }) async {
    var start = root;
    if (initialDirectory != null && path.isWithin(root, initialDirectory)) {
      try {
        final resolved = await Directory(
          initialDirectory,
        ).resolveSymbolicLinks();
        if (path.isWithin(root, resolved) &&
            await Directory(resolved).exists()) {
          start = resolved;
        }
      } on FileSystemException {
        // A previously selected folder may have moved or been deleted.
      }
    }
    return KazumiDialog.show<String>(
      clickMaskDismiss: false,
      builder: (_) => QuestDirectoryPicker(
        root: root,
        initialDirectory: start,
        title: title,
      ),
    );
  }

  @override
  State<QuestDirectoryPicker> createState() => _QuestDirectoryPickerState();
}

class _QuestDirectoryPickerState extends State<QuestDirectoryPicker> {
  late String _current = widget.initialDirectory;
  late Future<List<Directory>> _listing = _read(_current);

  Future<List<Directory>> _read(String location) async {
    final children = <Directory>[];
    await for (final entry in Directory(location).list(followLinks: false)) {
      if (entry is Directory) children.add(entry);
    }
    children.sort((a, b) => a.path.compareTo(b.path));
    return children;
  }

  void _open(String location) {
    setState(() {
      _current = location;
      _listing = _read(location);
    });
  }

  void _up() {
    if (_current != widget.root) _open(path.dirname(_current));
  }

  @override
  Widget build(BuildContext context) {
    final atRoot = _current == widget.root;
    final theme = Theme.of(context);
    return PopScope<String>(
      canPop: atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _up();
      },
      child: Dialog.fullscreen(
        child: FutureBuilder<List<Directory>>(
          future: _listing,
          builder: (context, snapshot) {
            final ready = snapshot.connectionState == ConnectionState.done;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
                  child: Row(
                    children: [
                      IconButton.filledTonal(
                        tooltip: '上一级',
                        icon: const Icon(Icons.arrow_upward_rounded),
                        onPressed: atRoot ? null : _up,
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(52),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge,
                            ),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              reverse: true,
                              child: Text(
                                atRoot
                                    ? '内部存储'
                                    : '内部存储 / ${path.relative(_current, from: widget.root)}',
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: _folders(snapshot, ready)),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(88, 48),
                        ),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        onPressed: ready && snapshot.hasData
                            ? () => Navigator.pop(context, _current)
                            : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(148, 48),
                        ),
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('选择此目录'),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _folders(AsyncSnapshot<List<Directory>> snapshot, bool ready) {
    if (!ready) return const Center(child: CircularProgressIndicator());
    if (snapshot.hasError) {
      return Center(
        child: TextButton.icon(
          onPressed: () => _open(_current),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('无法读取此目录，点击重试'),
        ),
      );
    }
    final folders = snapshot.requireData;
    if (folders.isEmpty) return const Center(child: Text('没有子文件夹'));
    return ListView.builder(
      key: ValueKey(_current),
      itemCount: folders.length,
      itemBuilder: (context, index) {
        final folder = folders[index];
        return ListTile(
          minTileHeight: 68,
          leading: Icon(
            Icons.folder_rounded,
            size: 32,
            color: Theme.of(context).colorScheme.primary,
          ),
          title: Text(
            path.basename(folder.path),
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _open(folder.path),
        );
      },
    );
  }
}
