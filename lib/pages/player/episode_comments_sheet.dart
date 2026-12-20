import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/bangumi/episode_item.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/pages/player/episode_comments_picker.dart';
import 'package:kazumi/pages/player/episode_comments_view.dart';
import 'package:kazumi/pages/video/video_controller.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';

class EpisodeCommentsSheet extends StatefulWidget {
  const EpisodeCommentsSheet({
    super.key,
    required this.videoPageController,
    required this.episode,
    required this.selection,
    this.independent = false,
    this.loadList,
    this.loadThread,
  }) : loadCharacterComments = null;

  EpisodeCommentsSheet.character({
    required int characterId,
    required Future<List<EpisodeCommentItem>> Function() loadComments,
  }) : loadCharacterComments = loadComments,
       independent = true,
       videoPageController = null,
       selection = null,
       episode = 0,
       loadList = null,
       loadThread = null,
       super(key: ValueKey('character-comments-$characterId'));

  final Future<List<EpisodeCommentItem>> Function()? loadCharacterComments;

  final VideoPageController? videoPageController;
  final Future<List<EpisodeInfo>> Function()? loadList;
  final Future<(EpisodeInfo, List<EpisodeCommentItem>)?> Function(int)?
  loadThread;
  final int episode;
  final VideoEpisodeSelection? selection;
  final bool independent;

  @override
  State<EpisodeCommentsSheet> createState() => _EpisodeCommentsSheetState();
}

class _EpisodeCommentsSheetState extends State<EpisodeCommentsSheet>
    with KazumiDialogOwner {
  VideoPageController get _controller => widget.videoPageController!;
  late int _selectedEpisode;
  bool _isLoading = false;
  bool _hasError = false;
  int _requestVersion = 0;
  final _commentsByEpisode = <int, List<EpisodeCommentItem>>{};
  CancelToken? _request;
  List<EpisodeCommentItem> get _windowComments =>
      _commentsByEpisode[_selectedEpisode] ?? const [];
  bool _ascending = false;
  final Map<int, EpisodeInfo> _episodeInfoByIndex = {};

  @override
  void initState() {
    super.initState();
    _resetAndScheduleRefresh();
  }

  @override
  void didUpdateWidget(covariant EpisodeCommentsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged =
        oldWidget.videoPageController != widget.videoPageController;
    if (controllerChanged) {
      _episodeInfoByIndex.clear();
      _commentsByEpisode.clear();
    }
    if (oldWidget.selection != widget.selection ||
        controllerChanged ||
        (oldWidget.episode != widget.episode &&
            widget.episode != _selectedEpisode)) {
      _resetAndScheduleRefresh();
    }
  }

  @override
  void dispose() {
    _requestVersion++;
    _request?.cancel();
    _commentsByEpisode.clear();
    _episodeInfoByIndex.clear();
    super.dispose();
  }

  void _resetAndScheduleRefresh() {
    dialogs.cancel();
    _request?.cancel();
    final version = ++_requestVersion;
    _selectedEpisode = widget.episode;
    _hasError = false;
    _isLoading = widget.independent
        ? !_commentsByEpisode.containsKey(_selectedEpisode)
        : _controller.commentsEpisode != _selectedEpisode ||
              _controller.episodeCommentsList.isEmpty;
    if (_isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && version == _requestVersion) {
          unawaited(_loadComments());
        }
      });
    }
  }

  Future<List<EpisodeInfo>> _loadEpisodesList() async {
    final list = widget.loadList != null
        ? await widget.loadList!()
        : await BangumiApi.getBangumiEpisodesByID(_controller.bangumiItem.id);
    if (mounted) {
      for (var index = 0; index < list.length; index++) {
        _rememberEpisodeInfo(index + 1, list[index]);
      }
    }
    return list;
  }

  Future<void> _loadComments() async {
    final version = ++_requestVersion;
    setState(() {
      _isLoading = true;
      _hasError = false;
    });
    try {
      if (widget.independent) {
        _request?.cancel();
        _request = CancelToken();
        final loadCharacter = widget.loadCharacterComments;
        final result = loadCharacter != null
            ? (null, await loadCharacter())
            : widget.loadThread != null
            ? await widget.loadThread!(_selectedEpisode)
            : await fetchEpisodeComments(
                _controller.bangumiItem.id,
                _selectedEpisode,
                isCurrent: () => mounted && version == _requestVersion,
                cancelToken: _request,
              );
        if (!mounted || version != _requestVersion || result == null) return;
        final (info, comments) = result;
        sortEpisodeComments(comments, _ascending);
        setState(() {
          if (info != null) _rememberEpisodeInfo(_selectedEpisode, info);
          _commentsByEpisode[_selectedEpisode] = comments;
          _isLoading = false;
        });
        return;
      }
      final applied = await _controller.queryBangumiEpisodeCommentsByID(
        _controller.bangumiItem.id,
        _selectedEpisode,
      );
      if (!mounted || version != _requestVersion || !applied) return;
      if (_controller.episodeInfo.id != 0) {
        _rememberEpisodeInfo(_selectedEpisode, _controller.episodeInfo);
      }
      setState(() => _isLoading = false);
    } catch (_) {
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _isLoading = false;
        _hasError = true;
      });
    }
  }

  void _rememberEpisodeInfo(int index, EpisodeInfo info) {
    // Playback resets the controller's EpisodeInfo in place when switching.
    _episodeInfoByIndex[index] = EpisodeInfo(
      id: info.id,
      episode: info.episode,
      type: info.type,
      name: info.name,
      nameCn: info.nameCn,
    );
  }

  Future<void> _showEpisodeSelection() async {
    if (dialogs.isRunning) return;
    await dialogs.run((task) async {
      final selected = await task.showSheet<int>(
        maxHeightFactor: 0.78,
        builder: (context) => EpisodeCommentsPicker(
          loadEpisodes: _loadEpisodesList,
          selectedEpisode: _selectedEpisode,
        ),
      );
      if (selected == _selectedEpisode) return;
      _selectedEpisode = selected;
      if (_commentsByEpisode.containsKey(selected)) {
        _requestVersion++;
        _request?.cancel();
        setState(() {
          _isLoading = false;
          _hasError = false;
        });
      } else {
        unawaited(_loadComments());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.independent) {
      return EpisodeCommentsView(
        episode: _selectedEpisode,
        episodeInfo: _episodeInfoByIndex[_selectedEpisode],
        comments: _windowComments,
        isLoading: _isLoading,
        hasError: _hasError,
        isAscending: _ascending,
        onToggleSort: () => setState(() {
          _ascending = !_ascending;
          for (final comments in _commentsByEpisode.values) {
            sortEpisodeComments(comments, _ascending);
          }
        }),
        onSelectEpisode: widget.loadCharacterComments == null
            ? _showEpisodeSelection
            : null,
        onRefresh: _loadComments,
      );
    }
    return Observer(
      builder: (context) {
        final matchesEpisode = _controller.commentsEpisode == _selectedEpisode;
        final comments = _controller.episodeCommentsList.toList();
        return EpisodeCommentsView(
          episode: _selectedEpisode,
          episodeInfo: matchesEpisode && _controller.episodeInfo.id != 0
              ? _controller.episodeInfo
              : _episodeInfoByIndex[_selectedEpisode],
          comments: matchesEpisode ? comments : const [],
          isLoading: _isLoading,
          hasError: _hasError,
          isAscending: _controller.isCommentsAscending,
          onToggleSort: _controller.toggleSortOrder,
          onSelectEpisode: _showEpisodeSelection,
          onRefresh: _loadComments,
        );
      },
    );
  }
}
