import 'dart:io';

import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/quest_directory_picker.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/file_system.dart';

class DownloadDirectoryException implements Exception {
  const DownloadDirectoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Manages the local download destination and shared storage on Quest.
class DownloadDirectoryService {
  static final DownloadDirectoryService _instance =
      DownloadDirectoryService._internal();
  factory DownloadDirectoryService() => _instance;
  DownloadDirectoryService._internal();

  static const _androidChannel = MethodChannel(
    'com.predidit.kazumi/download_directory',
  );

  /// Empty while the default directory is in use.
  String get customDirectory =>
      GStorage.getSetting(SettingsKeys.downloadDirectory).trim();

  Future<String> getDownloadDirectory() async {
    final directory = customDirectory;
    if (directory.isEmpty) return getDefaultDownloadDirectory();
    return directory;
  }

  /// Returns null when the user cancels. The directory is saved only after
  /// it proves writable and its access is persisted.
  Future<String?> selectDirectory() async {
    final current = customDirectory.isEmpty
        ? await getDefaultDownloadDirectory()
        : customDirectory;
    final selected = await pickDirectory(
      title: '选择下载位置',
      initialDirectory: await Directory(current).exists() ? current : null,
    );
    if (selected == null || selected.isEmpty) return null;
    await ensureDirectoryWritable(selected);
    await GStorage.putSetting(SettingsKeys.downloadDirectory, selected);
    return selected;
  }

  Future<void> resetDirectory() async {
    await GStorage.putSetting(SettingsKeys.downloadDirectory, '');
  }

  Future<String> sharedRoot() async {
    final granted = await _androidChannel.invokeMethod<bool>(
      'hasStorageAccess',
    );
    if (granted != true) {
      throw const DownloadDirectoryException('请点击「选择目录」授权访问原版 Kazumi 的下载文件夹');
    }
    return (await _androidChannel.invokeMethod<String>('sharedRoot'))!;
  }

  // Browsing another library must never switch the VR download destination.
  Future<String?> pickDirectory({
    required String title,
    String? initialDirectory,
  }) async {
    try {
      // A document tree grant alone does not allow direct file paths.
      final granted =
          await _androidChannel.invokeMethod<bool>('requestStorageAccess') ??
          false;
      if (!granted) {
        throw const DownloadDirectoryException('未授予存储访问权限，无法选择目录');
      }
      if (QuestTheater.enabled) {
        return await QuestDirectoryPicker.show(
          root: (await _androidChannel.invokeMethod<String>('sharedRoot'))!,
          initialDirectory: initialDirectory,
          title: title,
        );
      }
      return await _androidChannel.invokeMethod<String>('pickDirectory', {
        'initialDirectory': initialDirectory,
      });
    } on PlatformException catch (e) {
      throw DownloadDirectoryException(
        e.code == 'UNSUPPORTED_DIRECTORY'
            ? '请选择内部存储或 SD 卡中的本地文件夹'
            : '选择目录失败，请重试',
      );
    }
  }
}
