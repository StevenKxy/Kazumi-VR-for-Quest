import 'dart:ui';
import 'package:kazumi/pages/player/episode_comments_sheet.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/card/user_comments_card.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/connected_tabs.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/error_widget.dart';
import 'package:kazumi/modules/character/character_full_item.dart';
import 'package:kazumi/modules/characters/character_item.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/pages/info/character_info_view.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:skeletonizer/skeletonizer.dart';

WindowBinding characterBinding(CharacterItem item) => WindowBinding(
  QuestPanelKind.character,
  () => {
    'id': item.id,
    'name': item.name,
    'relation': item.relation,
    'actors': item.actorList
        .map((a) => a.name.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList(),
  },
  (cmd) async {
    if (cmd['op'] == 'profile') {
      final c = await BangumiApi.getCharacterByCharacterID(item.id);
      return {
        'id': c.id,
        'name': c.name,
        'name_cn': c.nameCn,
        'summary': c.summary,
        'images': {'large': c.image},
        'infobox': [
          for (final field in c.infobox)
            {'key': field.key, 'value': field.value},
        ],
        'info': c.unstructuredInfo,
      };
    }
    final response = await BangumiApi.getCharacterCommentsByCharacterID(
      item.id,
    );
    return [
      for (final c in response.commentList)
        {
          ...c.comment.toJson(),
          'replies': c.replies.map((r) => r.toJson()).toList(),
        },
    ];
  },
);

class CharacterPage extends StatefulWidget {
  const CharacterPage({
    super.key,
    required this.characterID,
    required this.characterName,
    required this.characterRelation,
    this.actorNames = const [],
    this.onClose,
    this.request,
  });

  factory CharacterPage.fromItem(CharacterItem item, {VoidCallback? onClose}) =>
      CharacterPage(
        characterID: item.id,
        characterName: item.name,
        characterRelation: item.relation,
        actorNames: item.actorList
            .map((a) => a.name.trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList(),
        onClose: onClose,
      );

  final Future<dynamic> Function(WindowData)? request;
  final VoidCallback? onClose;
  final int characterID;
  final String characterName;
  final String characterRelation;
  final List<String> actorNames;

  @override
  State<CharacterPage> createState() => _CharacterPageState();
}

class _CharacterPageState extends State<CharacterPage> {
  CharacterFullItem? _character;
  List<CharacterCommentItem> _comments = [];
  bool _loadingComments = true;
  bool _commentsError = false;

  Future<void> _loadCharacter() async {
    setState(() {
      _character = null;
    });
    final character = widget.request != null
        ? CharacterFullItem.fromJson(await widget.request!({'op': 'profile'}))
        : await BangumiApi.getCharacterByCharacterID(widget.characterID);
    if (mounted) {
      setState(() {
        _character = character;
      });
    }
  }

  Future<void> _loadComments() async {
    setState(() {
      _loadingComments = true;
      _commentsError = false;
    });
    try {
      final comments = (await BangumiApi.getCharacterCommentsByCharacterID(
        widget.characterID,
      )).commentList;
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loadingComments = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _commentsError = true;
        _loadingComments = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadCharacter();
      if (widget.request == null) _loadComments();
    });
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    if (request != null) {
      return QuestDiscussionPanel(
        labels: const ['资料', '吐槽'],
        onClose: widget.onClose!,
        content: _characterInfoBody,
        discussion: EpisodeCommentsSheet.character(
          characterId: widget.characterID,
          loadComments: () async {
            // Both APIs return the same user/content/createdAt/replies schema.
            final rows = await request({'op': 'comments'}) as List;
            return rows
                .cast<WindowData>()
                .map(EpisodeCommentItem.fromJson)
                .toList();
          },
        ),
      );
    }
    final name = widget.characterName.trim();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Column(
          children: [
            MaterialBottomSheetHeader(
              title: name.isEmpty ? '人物' : name,
              onClose: widget.onClose ?? () => Navigator.of(context).pop(),
            ),
            const ConnectedTabs(
              padding: materialBottomSheetTabsPadding,
              labels: ['资料', '吐槽'],
            ),
            Expanded(
              child: TabBarView(
                children: [_characterInfoBody, _characterCommentsBody],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget get _characterInfoBody {
    final character = _character;
    if (character != null && character.id == 0) {
      return GeneralErrorWidget(
        title: '人物资料加载失败',
        errMsg: '请检查网络连接后重试。',
        onRetry: _loadCharacter,
      );
    }

    if (character == null) {
      return const SingleChildScrollView(
        padding: materialBottomSheetContentPadding,
        child: Skeletonizer.zone(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Bone(height: 300, width: double.infinity, uniRadius: 28),
              SizedBox(height: 24),
              Bone.multiText(lines: 5),
            ],
          ),
        ),
      );
    }
    return CharacterInfoView(
      character: character,
      characterName: widget.characterName,
      characterRelation: widget.characterRelation,
      actorNames: widget.actorNames,
    );
  }

  Widget get _characterCommentsBody {
    return CustomScrollView(
      primary: false,
      key: PageStorageKey(widget.characterID),
      scrollBehavior: const ScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: {PointerDeviceKind.mouse, PointerDeviceKind.touch},
      ),
      slivers: [
        SliverPadding(
          padding: materialBottomSheetContentPadding,
          sliver: _commentsSliver,
        ),
      ],
    );
  }

  Widget get _commentsSliver {
    if (_loadingComments) {
      return SliverList.builder(
        itemCount: 3,
        itemBuilder: (context, _) => const UserCommentsCardBone(),
      );
    }
    if (_commentsError) {
      return SliverFillRemaining(
        child: GeneralErrorWidget(
          title: '人物吐槽加载失败',
          errMsg: '请检查网络连接后重试。',
          onRetry: _loadComments,
        ),
      );
    }
    if (_comments.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: GeneralEmptyState(
          icon: Icons.chat_bubble_outline_rounded,
          title: '还没有评论',
        ),
      );
    }
    return SliverList.builder(
      itemCount: _comments.length,
      itemBuilder: (_, index) => UserCommentsCard.character(_comments[index]),
    );
  }
}
