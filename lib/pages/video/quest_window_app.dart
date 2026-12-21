import 'package:kazumi/pages/info/info_window.dart';
import 'package:kazumi/pages/settings/danmaku/danmaku_settings_sheet.dart';
import 'package:kazumi/services/network/quest_window_images.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/bangumi/episode_item.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/navigation.dart';
import 'package:kazumi/pages/download/download_episode_sheet.dart';
import 'package:kazumi/pages/info/character_page.dart';
import 'package:kazumi/pages/info/source_sheet.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/pages/player/danmaku_source_sheet.dart';
import 'package:kazumi/pages/player/episode_comments_sheet.dart';
import 'package:kazumi/pages/player/quest_ambient_controls.dart';
import 'package:kazumi/pages/player/super_resolution_dialog.dart';
import 'package:kazumi/pages/player/syncplay_sheet.dart';
import 'package:kazumi/pages/player/video_details_sheet.dart';
import 'package:kazumi/pages/settings/recenter_settings.dart';
import 'package:kazumi/pages/video/episode_selection_panel.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/pages/video/quest_window.dart';
import 'package:kazumi/pages/video/video_controller.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/services/download/enhancements.dart';
import 'package:kazumi/utils/constants.dart';

const _channel = MethodChannel('com.kazumi.vr/window');

void runQuestWindow() {
  WidgetsFlutterBinding.ensureInitialized();
  QuestTheater.enabled = true;
  QuestTheater.windowEngine = true;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 16 << 20;
  final app = QuestWindowHost();
  _channel.setMethodCallHandler(app.receive);
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (details.library != 'image resource service') app.fail();
  };
  runApp(
    ValueListenableBuilder<int?>(
      valueListenable: app.active,
      builder: (_, id, _) =>
          id == null ? const SizedBox.shrink() : app.build(id),
    ),
  );
}

class QuestWindowHost {
  final active = ValueNotifier<int?>(null);
  final content = ValueNotifier<WindowData>({});
  final aspect = ValueNotifier(.75);
  var navigator = GlobalKey<NavigatorState>();
  String? previous;
  bool failed = false;

  void fail() {
    final id = active.value;
    if (id == null || failed) return;
    failed = true;
    scheduleMicrotask(() {
      if (active.value == id)
        unawaited(_channel.invokeMethod<void>('failed', {'id': id}));
    });
  }

  Future<void> receive(MethodCall call) async {
    final args = call.arguments;
    if (call.method == 'show') {
      final id = args[0] as int;
      final fresh = active.value != id;
      if (fresh) {
        navigator = GlobalKey<NavigatorState>();
        failed = false;
        QuestWindowImage.resolvePath = (url) async =>
            await send(id, {'op': 'image', 'url': url}) as String?;
        QuestTheater.openWindowLink = (url) =>
            send(id, {'op': 'link', 'url': url});
        active.value = id;
      }
      try {
        aspect.value = args[2];
        if (fresh || args[1] != previous) {
          previous = args[1];
          final data = jsonDecode(previous!) as WindowData;
          if (data['kind'] == 'ambient') {
            QuestTheater.ambient.value = data['enabled'];
            QuestTheater.lockVideoAspect.value = data['locked'];
            QuestTheater.ambientStrength.value = data['strength'];
            QuestTheater.featherWidth.value = data['width'];
          }
          content.value = data;
        }
        if (fresh)
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!failed && active.value == id)
              unawaited(_channel.invokeMethod<void>('painted', {'id': id}));
          });
      } catch (_) {
        fail();
      }
    } else if (args == active.value) {
      if (call.method == 'hide') {
        QuestWindowImage.resolvePath = null;
        QuestTheater.openWindowLink = null;
        active.value = null;
        previous = null;
        content.value = {};
        PaintingBinding.instance.imageCache.clear();
        // onStop may have disabled vsync already. Flush disposal of the
        // navigator, scroll tickers and text fields even without a surface.
        if (!WidgetsBinding.instance.framesEnabled)
          WidgetsBinding.instance.scheduleWarmUpFrame();
      } else if (call.method == 'back') {
        final popped = await navigator.currentState?.maybePop() ?? false;
        if (!popped && active.value == args) await send(args, {'op': 'close'});
      }
    }
  }

  Future<dynamic> send(int id, WindowData command) async {
    if (active.value != id) return null;
    final reply = await _channel.invokeMethod<String>('action', {
      'id': id,
      'body': jsonEncode(command),
    });
    return reply == null || active.value != id ? null : jsonDecode(reply);
  }

  Widget build(int id) {
    Future<dynamic> action(WindowData command) => send(id, command);
    void close() {
      action({'op': 'close'});
    }

    const locale = Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: 'Hans',
      countryCode: 'CN',
    );
    return MaterialApp(
      key: ValueKey(id),
      navigatorKey: navigator,
      navigatorObservers: [KazumiDialog.observer],
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: const [locale],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _theme(content.value),
      builder: (context, child) => ValueListenableBuilder<double>(
        valueListenable: aspect,
        builder: (_, ratio, _) => QuestWindow(
          aspectRatio: ratio,
          contentScale: .875,
          child: Material(child: child),
        ),
      ),
      home: ValueListenableBuilder<WindowData>(
        valueListenable: content,
        builder: (context, data, _) {
          if (active.value != id) return const SizedBox.shrink();
          return switch (QuestPanelKind.values.byName(data['kind'])) {
            QuestPanelKind.sources => sourceWindow(data, action, close),
            QuestPanelKind.details => WindowDetails(data, action, close),
            QuestPanelKind.info => infoWindowPage(data, action, close),
            QuestPanelKind.danmaku => DanmakuSettingsSheet.window(
              data,
              action,
              close,
            ),
            QuestPanelKind.danmakuSource => DanmakuSourceSheet(
              remote: data,
              action: action,
              bangumiId: data['id'],
              initialKeyword: data['keyword'],
              danmakuController: null,
              onBeforeApply: () {},
              onClose: close,
            ),
            QuestPanelKind.sync => remoteSync(data, action, close),
            QuestPanelKind.ambient => ambientControls(
              context,
              close,
              send: action,
            ),
            QuestPanelKind.resolution => SuperResolutionDialog(
              versions: [
                for (final version in (data['versions'] as List? ?? const []))
                  EnhancementVersion.fromMap(version as Map),
              ],
              local: data['local'],
              onLocal: (id) async =>
                  await action({'op': 'local', 'id': id}) == true,
              onReturn: (selection) async =>
                  await action({
                    'op': 'apply',
                    'mode': selection.$1.storageValue,
                    'shader': selection.$2.storageValue,
                  }) ==
                  true,
              mode: SuperResolutionMode.fromStorageValue(data['mode']),
              shader: SuperResolutionShader.fromStorageValue(data['shader']),
              onChanged: (selection) => action({
                'op': 'apply',
                'mode': selection.$1.storageValue,
                'shader': selection.$2.storageValue,
              }),
              onClose: close,
            ),
            QuestPanelKind.recenter => RecenterControls(
              initial: List<double>.from(data['initial']),
              cancel: close,
              save: () => action({'op': 'save'}),
              preview: (values) => action({'op': 'preview', 'values': values}),
            ),
            QuestPanelKind.character => CharacterPage(
              characterID: data['id'],
              characterName: data['name'],
              characterRelation: data['relation'],
              actorNames: List<String>.from(data['actors']),
              onClose: close,
              request: action,
            ),
            QuestPanelKind.episodes => _Episodes(data, action, close),
          };
        },
      ),
    );
  }

  ThemeData _theme(WindowData data) {
    final c = (data['colors'] as List).cast<int>().map(Color.new).toList();
    return ThemeData(
      useMaterial3: true,
      fontFamily: data['font'],
      progressIndicatorTheme: progressIndicatorTheme2024,
      sliderTheme: sliderTheme2024,
      pageTransitionsTheme: pageTransitionsTheme2024,
      colorScheme: ColorScheme(
        brightness: data['dark'] ? Brightness.dark : Brightness.light,
        primary: c[0],
        onPrimary: c[1],
        primaryContainer: c[2],
        onPrimaryContainer: c[3],
        secondary: c[4],
        onSecondary: c[5],
        secondaryContainer: c[6],
        onSecondaryContainer: c[7],
        tertiary: c[8],
        onTertiary: c[9],
        tertiaryContainer: c[10],
        onTertiaryContainer: c[11],
        surface: c[12],
        onSurface: c[13],
        onSurfaceVariant: c[14],
        surfaceContainerLowest: c[15],
        surfaceContainerLow: c[16],
        surfaceContainer: c[17],
        surfaceContainerHigh: c[18],
        surfaceContainerHighest: c[19],
        outline: c[20],
        outlineVariant: c[21],
        error: c[22],
        onError: c[23],
        errorContainer: c[24],
        onErrorContainer: c[25],
        inverseSurface: c[26],
        onInverseSurface: c[27],
        inversePrimary: c[28],
      ),
    );
  }
}

class _Episodes extends StatefulWidget {
  const _Episodes(this.data, this.action, this.close);
  final WindowData data;
  final Future<dynamic> Function(WindowData) action;
  final VoidCallback close;
  @override
  State<_Episodes> createState() => _EpisodesState();
}

class _EpisodesState extends State<_Episodes> {
  final panel = GlobalKey<EpisodeSelectionPanelState>();
  void reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) panel.currentState?.revealCurrentEpisode();
  });
  @override
  void initState() {
    super.initState();
    reveal();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final action = widget.action;
    final roads = [
      for (final r in d['roads'])
        Road(
          name: r[0],
          data: List<String>.from(r[1]),
          identifier: List<String>.from(r[2]),
        ),
    ];
    final downloads = <String, DownloadEpisode>{
      for (final e in (d['downloads'] as WindowData).entries)
        e.key: DownloadEpisode(
          0,
          '',
          0,
          e.value[0],
          (e.value[1] as num).toDouble(),
          0,
          0,
          '',
          '',
          '',
          null,
          '',
          0,
          e.key,
        ),
    };
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: d['disabled']),
      child: QuestDiscussionPanel(
        labels: const ['选集', '评论'],
        onFirstSelected: reveal,
        onClose: widget.close,
        content: EpisodeSelectionPanel(
          key: panel,
          title: d['title'],
          roads: roads,
          selectedRoad: d['road'],
          selectedEpisode: d['episode'],
          downloads: downloads,
          isOffline: d['offline'],
          onEpisodeSelected: (n, road) => action({
            'op': 'select',
            'numbers': [n],
            'road': road,
          }),
          onDownload: (road) => showAdaptiveBottomSheet<void>(
            context: context,
            builder: (_) => DownloadEpisodeSheet(
              road: road,
              videoPageController: null,
              windowRoad: roads[road],
              playing: VideoEpisodeSelection(
                road: d['playing'][0],
                episode: d['playing'][1],
              ),
              downloaded: {
                for (final e in downloads.entries)
                  if (const [0, 2, 3].contains(e.value.status)) e.key,
              },
              submit: (numbers, mode, height) => action({
                'op': 'download',
                'numbers': numbers,
                'road': road,
                'enhance': mode,
                'targetHeight': height,
              }),
            ),
          ),
        ),
        discussion: EpisodeCommentsSheet(
          independent: true,
          videoPageController: null,
          episode: d['comments'],
          selection: VideoEpisodeSelection(
            episode: d['episode'],
            road: d['road'],
          ),
          loadList: () async {
            final rows = await action({'op': 'episodes'}) as List;
            return rows.cast<WindowData>().map(EpisodeInfo.fromJson).toList();
          },
          loadThread: (n) async {
            final reply = await action({'op': 'comments', 'episode': n});
            if (reply == null) return null;
            return (
              EpisodeInfo.fromJson(reply[0]),
              (reply[1] as List)
                  .cast<WindowData>()
                  .map(EpisodeCommentItem.fromJson)
                  .toList(),
            );
          },
        ),
      ),
    );
  }
}
