import 'package:kazumi/pages/info/info_window.dart';
import 'package:kazumi/pages/info/character_page.dart';
import 'dart:async';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/media_error_widget.dart';
import 'package:kazumi/modules/bangumi/episode_item.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/navigation.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/download/download_episode_sheet.dart';
import 'package:kazumi/pages/history/history_controller.dart';
import 'package:kazumi/pages/player/episode_comments_sheet.dart';
import 'package:kazumi/pages/player/player_controller.dart';
import 'package:kazumi/pages/player/player_item.dart';
import 'package:kazumi/pages/video/episode_selection_panel.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/pages/video/video_controller.dart';
import 'package:kazumi/pages/video/video_page_layout.dart';
import 'package:kazumi/pages/video/video_playback_args.dart';
import 'package:kazumi/pages/video/video_side_panel.dart';
import 'package:kazumi/pages/video/video_system_bars.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:kazumi/services/platform/quest_theater.dart';
import 'package:kazumi/services/player/timed_shutdown_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/device.dart';
import 'package:kazumi/utils/episode_url.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';

class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    required this.args,
    required this.playerController,
    required this.videoPageController,
    required this.historyController,
    required this.downloadController,
  });

  final VideoPlaybackArgs args;
  final PlayerController playerController;
  final VideoPageController videoPageController;
  final HistoryController historyController;
  final DownloadController downloadController;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage>
    with SingleTickerProviderStateMixin {
  PlayerController get playerController => widget.playerController;
  VideoPageController get videoPageController => widget.videoPageController;
  bool _didInitializePlayback = false;
  bool _isExiting = false;
  static int _nextPlaybackPage = 0;
  late final int _playbackPage = ++_nextPlaybackPage;
  final _questPanels = GlobalKey<QuestPanelGroupState>();
  HistoryController get historyController => widget.historyController;
  DownloadController get downloadController => widget.downloadController;
  late bool playResume;
  bool showDebugLog = false;
  List<String> webviewLogLines = [];
  StreamSubscription<String>? _logSubscription;
  final FocusNode keyboardFocus = FocusNode(
    debugLabel: 'Video player shortcut scope',
  );

  final _episodePanelKey = GlobalKey<EpisodeSelectionPanelState>();
  final _sidePanelKey = GlobalKey<VideoSidePanelState>();
  late TabController tabController;

  late final bool disableAnimations;

  StreamSubscription<SyncPlayChatMessage>? _syncChatSubscription;
  late ModalRoute<Object?> _route;

  static const Duration _offlinePlayerInitDelay = Duration(milliseconds: 400);

  @override
  void initState() {
    super.initState();
    if (QuestTheater.enabled) {
      unawaited(
        QuestTheater.channel.invokeMethod<void>('enterPlayback', _playbackPage),
      );
    }
    videoPageController.applyPlaybackArgs(widget.args);

    tabController = TabController(length: 2, vsync: this);

    playResume = GStorage.getSetting(SettingsKeys.playResume);
    disableAnimations = GStorage.getSetting(
      SettingsKeys.playerDisableAnimations,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitializePlayback) {
      return;
    }
    _didInitializePlayback = true;
    _route = ModalRoute.of(context)!;
    closeOnExternalNavigation(_route);
    videoPageController.fullscreen.attach(_route);
    _initializePlayback();
  }

  void _initializePlayback() {
    if (videoPageController.isOfflineMode) {
      _initOfflineMode();
    } else {
      _initOnlineMode();
    }

    _syncChatSubscription = playerController.syncplay.chatStream.listen((
      event,
    ) {
      final localUsername =
          playerController.syncplay.syncplayController?.username ?? '';
      final String displayText = '${event.username}：${event.message}';

      if (playerController.danmaku.danmakuOn &&
          event.username != localUsername &&
          event.fromRemote) {
        playerController.danmaku.canvasController.addDanmaku(
          DanmakuContentItem(
            displayText,
            color: Colors.orange,
            isColorful: true,
            type: DanmakuItemType.bottom,
            extra: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    });
  }

  void _initOfflineMode() {
    final identity = videoPageController.currentHistoryIdentity;
    videoPageController.historyOffset = identity == null
        ? 0
        : videoPageController.getHistoryOffsetFor(identity);
    _revealCurrentEpisode();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(_offlinePlayerInitDelay);
      if (!mounted) {
        return;
      }

      await changeEpisode(
        videoPageController.selectedEpisode.episode,
        currentRoad: videoPageController.selectedEpisode.road,
        offset: videoPageController.historyOffset,
      );
    });
  }

  void _initOnlineMode() {
    videoPageController.historyOffset = 0;

    var progress = historyController.lastWatching(
      videoPageController.bangumiItem,
      videoPageController.currentPlugin.name,
    );
    if (progress != null) {
      if (videoPageController.roadList.length > progress.road) {
        if (videoPageController.roadList[progress.road].data.length >=
            progress.episode) {
          videoPageController.resetEpisodeState(
            episode: progress.episode,
            road: progress.road,
          );
          if (playResume) {
            videoPageController.historyOffset = progress.progress.inSeconds;
          }
        }
      }
    }
    _revealCurrentEpisode();

    _logSubscription = videoPageController.logStream.listen((log) {
      if (mounted) {
        setState(() {
          webviewLogLines.add(log);
          if (webviewLogLines.length > 100) {
            webviewLogLines.removeAt(0);
          }
        });
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      changeEpisode(
        videoPageController.selectedEpisode.episode,
        currentRoad: videoPageController.selectedEpisode.road,
        offset: videoPageController.historyOffset,
      );
    });
  }

  @override
  void dispose() {
    if (QuestTheater.enabled) {
      unawaited(
        QuestTheater.channel.invokeMethod<void>('leavePlayback', _playbackPage),
      );
    }
    clearExternalNavigationMark(_route);
    try {
      _syncChatSubscription?.cancel();
    } catch (_) {}
    try {
      _logSubscription?.cancel();
    } catch (_) {}
    if (!QuestTheater.enabled && !isDesktop()) {
      try {
        ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
      } catch (_) {}
    }
    unawaited(videoPageController.fullscreen.close());
    keyboardFocus.dispose();
    tabController.dispose();
    TimedShutdownService().cancel();
    super.dispose();
  }

  void _toggleDebugConsole() {
    setState(() {
      showDebugLog = !showDebugLog;
    });
  }

  Future<void> changeEpisode(
    int episode, {
    int currentRoad = 0,
    int offset = 0,
  }) async {
    if (!mounted || _isExiting) {
      return;
    }
    setState(() {
      webviewLogLines.clear();
      showDebugLog = false;
    });
    await videoPageController.changeEpisode(
      episode,
      currentRoad: currentRoad,
      offset: offset,
      playerController: playerController,
    );
  }

  void _revealCurrentEpisode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _episodePanelKey.currentState?.revealCurrentEpisode();
    });
  }

  void _toggleSidePanel() {
    if (!QuestTheater.enabled) {
      _sidePanelKey.currentState?.toggle();
      return;
    }
    _questPanels.currentState?.open(_episodeBinding());
  }

  void _showInfo() {
    _questPanels.currentState?.open(
      infoWindowBinding(context, videoPageController.bangumiItem, (item) {
        _questPanels.currentState?.open(characterBinding(item));
      }),
    );
  }

  void _closeSidePanel() {
    _sidePanelKey.currentState?.close();
  }

  void _onBackPressed() {
    unawaited(Navigator.of(context).maybePop());
  }

  void pauseForTimedShutdown() {
    if (playerController.playback.playing) {
      playerController.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) {
          setState(() => _isExiting = true);
          playerController.beginShutdown();
        }
      },
      child: Observer(
        builder: (context) {
          final bool isPip = videoPageController.isPip;
          return VideoSystemBars(
            fullscreen: videoPageController.isFullscreen,
            isPip: isPip,
            child: Scaffold(
              body: VideoPageLayout(
                fullscreen:
                    QuestTheater.enabled || videoPageController.isFullscreen,
                isPip: isPip,
                playerBuilder: (context, layout) => ColoredBox(
                  color: Colors.black,
                  child: Focus(
                    focusNode: keyboardFocus,
                    autofocus: true,
                    // Cleanup resets loading while the route is still visible.
                    child: _isExiting
                        ? const SizedBox.expand()
                        : Observer(builder: (_) => _buildPlayerBody(layout)),
                  ),
                ),
                tabs: QuestTheater.enabled
                    ? const SizedBox.shrink()
                    : _buildTabBody(),
                sidePanel: QuestTheater.enabled
                    ? null
                    : VideoSidePanel(
                        key: _sidePanelKey,
                        fullscreen: videoPageController.isFullscreen,
                        disableAnimations: disableAnimations,
                        onOpened: _revealCurrentEpisode,
                        onClosed: keyboardFocus.requestFocus,
                        child: _buildTabBody(onClose: _closeSidePanel),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPlayerBody(VideoPlayerLayout layout) {
    final bool playerLoading = playerController.playback.loading;
    final waiting =
        videoPageController.loading ||
        playerLoading ||
        videoPageController.errorMessage != null;
    return Stack(
      children: [
        Positioned.fill(
          child: Stack(
            children: [
              if (waiting)
                Container(
                  color: Colors.black,
                  child: Observer(
                    builder: (context) {
                      final errorMessage = videoPageController.errorMessage;
                      if (errorMessage != null) {
                        return MediaErrorWidget(
                          title: '暂时无法播放',
                          errMsg: errorMessage,
                          icon: Icons.videocam_off_outlined,
                        );
                      }
                      return Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            LoadingIndicator(
                              color: Theme.of(
                                context,
                              ).colorScheme.tertiaryContainer,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              videoPageController.loading
                                  ? '视频资源解析中'
                                  : '视频资源解析成功, 播放器加载中',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              Visibility(
                visible:
                    (videoPageController.loading || playerLoading) &&
                    showDebugLog,
                child: Container(
                  color: Colors.black,
                  child: Align(
                    alignment: Alignment.center,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: webviewLogLines.length,
                      itemBuilder: (context, index) {
                        return Text(
                          webviewLogLines[index],
                          style: const TextStyle(color: Colors.white),
                          textAlign: TextAlign.center,
                        );
                      },
                    ),
                  ),
                ),
              ),
              if (!QuestTheater.enabled || waiting)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: _onBackPressed,
                      ),
                      const Expanded(child: SizedBox(height: 40)),
                      IconButton(
                        icon: const Icon(
                          Icons.refresh_outlined,
                          color: Colors.white,
                        ),
                        onPressed: () {
                          changeEpisode(
                            videoPageController.selectedEpisode.episode,
                            currentRoad:
                                videoPageController.selectedEpisode.road,
                          );
                        },
                      ),
                      if (layout.hasSidePanel || QuestTheater.enabled)
                        IconButton(
                          onPressed: _toggleSidePanel,
                          icon: const Icon(
                            Icons.menu_open_rounded,
                            color: Colors.white,
                          ),
                        ),
                      IconButton(
                        icon: Icon(
                          showDebugLog
                              ? Icons.bug_report
                              : Icons.bug_report_outlined,
                          color: Colors.white,
                        ),
                        onPressed: _toggleDebugConsole,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Positioned.fill(
          child: playerLoading || (QuestTheater.enabled && waiting)
              ? const SizedBox.shrink()
              : PlayerItem(
                  fillsWindow: layout.fillsWindow,
                  playerController: playerController,
                  videoPageController: videoPageController,
                  onShowInfo: QuestTheater.enabled ? _showInfo : null,
                  onToggleSidePanel:
                      (QuestTheater.enabled || layout.hasSidePanel)
                      ? _toggleSidePanel
                      : null,
                  changeEpisode: changeEpisode,
                  onBackPressed: _onBackPressed,
                  keyboardFocus: keyboardFocus,
                  disableAnimations: disableAnimations,
                  pauseForTimedShutdown: pauseForTimedShutdown,
                ),
        ),
        if (QuestTheater.enabled) QuestPanelGroup(key: _questPanels),
      ],
    );
  }

  WindowBinding _episodeBinding() {
    final controller = videoPageController;
    CancelToken? request;
    WindowData info(EpisodeInfo e) => {
      'id': e.id,
      'sort': e.episode,
      'type': e.type,
      'name': e.name,
      'name_cn': e.nameCn,
    };
    return WindowBinding(
      QuestPanelKind.episodes,
      () {
        final selection = controller.selectedEpisode;
        final playing = controller.playbackEpisode;
        return {
          'title': controller.title,
          'offline': controller.isOfflineMode,
          'disabled': disableAnimations,
          'road': selection.road,
          'episode': selection.episode,
          'comments': controller.commentsEpisode,
          'playing': [playing.road, playing.episode],
          'roads': [
            for (final r in controller.roadList) [r.name, r.data, r.identifier],
          ],
          'downloads': _downloads().map(
            (key, d) => MapEntry(key, [d.status, d.progressPercent]),
          ),
        };
      },
      (cmd) async {
        if (!mounted || _isExiting) return null;
        switch (cmd['op']) {
          case 'episodes':
            return (await BangumiApi.getBangumiEpisodesByID(
              controller.bangumiItem.id,
            )).map(info).toList();
          case 'comments':
            request?.cancel();
            final token = request = CancelToken();
            final result = await fetchEpisodeComments(
              controller.bangumiItem.id,
              cmd['episode'],
              isCurrent: () => mounted && !_isExiting && !token.isCancelled,
              cancelToken: token,
            );
            if (result == null) return null;
            return [
              info(result.$1),
              [
                for (final item in result.$2)
                  {
                    ...item.comment.toJson(),
                    'replies': item.replies.map((r) => r.toJson()).toList(),
                  },
              ],
            ];
          case 'select':
          case 'download':
            final road = cmd['road'] as int;
            if (road < 0 || road >= controller.roadList.length) return null;
            final urls = controller.roadList[road].data;
            final numbers = (cmd['numbers'] as List).cast<int>();
            if (numbers.isEmpty || numbers.any((n) => n < 1 || n > urls.length))
              return null;
            if (cmd['op'] == 'download') {
              if (!controller.isOfflineMode) {
                enqueueEpisodes(
                  controller,
                  downloadController,
                  road,
                  numbers,
                  cmd['enhance'] ?? 0,
                  cmd['targetHeight'] ?? 0,
                );
              }
            } else if (controller.selectedEpisode !=
                VideoEpisodeSelection(episode: numbers.first, road: road)) {
              await changeEpisode(numbers.first, currentRoad: road);
            }
        }
        return null;
      },
      cancel: () => request?.cancel(),
    );
  }

  Map<String, DownloadEpisode> _downloads() {
    final downloads = <String, DownloadEpisode>{};
    if (!videoPageController.isOfflineMode) {
      for (final record in downloadController.records) {
        if (record.bangumiId != videoPageController.bangumiItem.id ||
            record.pluginName != videoPageController.currentPlugin.name) {
          continue;
        }
        for (final episode in record.episodes.values) {
          if (episode.episodePageUrl.isNotEmpty) {
            downloads[episodeUrlKey(episode.episodePageUrl)] = episode;
          } else if (episode.road >= 0 &&
              episode.road < videoPageController.roadList.length) {
            // Older records have no URL; only match within their own road.
            final urls = videoPageController.roadList[episode.road].data;
            if (episode.episodeNumber > 0 &&
                episode.episodeNumber <= urls.length) {
              downloads[episodeUrlKey(urls[episode.episodeNumber - 1])] =
                  episode;
            }
          }
        }
      }
    }

    return downloads;
  }

  Widget get episodePanel => Observer(
    builder: (context) {
      final downloads = _downloads();
      return EpisodeSelectionPanel(
        key: _episodePanelKey,
        title: videoPageController.title,
        roads: videoPageController.roadList,
        selectedRoad: videoPageController.selectedEpisode.road,
        selectedEpisode: videoPageController.selectedEpisode.episode,
        downloads: downloads,
        isOffline: videoPageController.isOfflineMode,
        onEpisodeSelected: (episode, road) {
          if (episode == videoPageController.selectedEpisode.episode &&
              road == videoPageController.selectedEpisode.road) {
            return;
          }
          if (!QuestTheater.enabled) _closeSidePanel();
          changeEpisode(episode, currentRoad: road);
        },
        onDownload: (road) => showAdaptiveBottomSheet<void>(
          context: _episodePanelKey.currentContext ?? context,
          builder: (context) => DownloadEpisodeSheet(
            road: road,
            videoPageController: videoPageController,
          ),
        ),
      );
    },
  );

  Widget _buildTabBody({VoidCallback? onClose}) {
    final colors = Theme.of(context).colorScheme;
    final children = [
      episodePanel,
      EpisodeCommentsSheet(
        independent: QuestTheater.enabled,
        episode: videoPageController.commentsEpisode,
        selection: videoPageController.selectedEpisode,
        videoPageController: videoPageController,
      ),
    ];

    Widget body = ColoredBox(
      color: colors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlayerContentTabs(
            controller: tabController,
            onEpisodesSelected: _revealCurrentEpisode,
            onClose: onClose,
          ),
          Expanded(
            child: QuestTheater.enabled
                ? QuestEpisodePages(
                    controller: tabController,
                    children: children,
                  )
                : TabBarView(controller: tabController, children: children),
          ),
        ],
      ),
    );
    if (disableAnimations) {
      final child = body;
      body = Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child,
        ),
      );
    }
    return body;
  }
}
