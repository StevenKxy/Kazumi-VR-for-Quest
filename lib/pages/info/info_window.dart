import 'package:flutter/widgets.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/bangumi/bangumi_interest.dart';
import 'package:kazumi/modules/bangumi/bangumi_relation.dart';
import 'package:kazumi/modules/bangumi/bangumi_review.dart';
import 'package:kazumi/modules/characters/character_item.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/modules/staff/staff_item.dart';
import 'package:kazumi/pages/collect/collect_controller.dart';
import 'package:kazumi/pages/info/info_actions_menu.dart';
import 'package:kazumi/pages/info/info_controller.dart';
import 'package:kazumi/pages/info/info_page.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:mobx/mobx.dart';
import 'package:url_launcher/url_launcher.dart';

WindowData windowSubject(BangumiItem b) => {
  'id': b.id,
  'type': b.type,
  'name': b.name,
  'name_cn': b.nameCn,
  'summary': b.summary,
  'date': b.airDate,
  'images': b.images,
  'tags': b.tags.map((t) => t.toJson()).toList(),
  'rating': {
    'rank': b.rank,
    'score': b.ratingScore,
    'total': b.votes,
    'count': b.votesCount,
  },
  'infobox': [
    {'key': '别名', 'value': b.alias},
  ],
  'info': b.info,
  'metaTags': b.metaTags,
};

WindowData? _interest(BangumiInterest? i) =>
    i == null ? null : {...i.toJson(), 'id': i.id, 'user': i.user?.toJson()};

List<WindowData> _comments(InfoController c) => [
  for (final row in c.commentsList)
    {'user': row.user.toJson(), ...row.comment.toJson()},
];

WindowData _staff(StaffFullItem row) {
  final s = row.staff, image = s.images;
  return {
    'id': s.id,
    'name': s.name,
    'nameCN': s.nameCN,
    'relations': row.relations,
    if (image != null)
      'images': {
        'small': image.small,
        'medium': image.medium,
        'large': image.large,
        'grid': image.grid,
      },
  };
}

// Keep authenticated requests, review sessions, pagination and persistent
// changes on the player isolate. Each pushed route owns a separate cursor.
WindowBinding infoWindowBinding(
  BuildContext context,
  BangumiItem root,
  ValueChanged<CharacterItem> character,
) {
  final collection = inject<CollectController>();
  final pages = <int, InfoController>{};
  final submissions = <int, Future<bool> Function(BangumiReview)>{};
  var serial = 0;
  WindowData state(int page) {
    final c = pages[page]!;
    return {
      'page': page,
      'subject': windowSubject(c.bangumiItem),
      'type': c.collectionType,
      'reviews': c.reviewsEnabled,
      'rating': GStorage.getSetting(SettingsKeys.showRating),
      'interest': _interest(c.interest),
    };
  }

  WindowData open(BangumiItem item) {
    final page = ++serial;
    pages[page] = InfoController(collection)..bangumiItem = item;
    return state(page);
  }

  final initial = open(root);
  return WindowBinding(QuestPanelKind.info,
    () => initial,
    (cmd) async {
      final int page = cmd['page'];
      final c = pages[page];
      if (c == null) return null;
      final item = c.bangumiItem;
      final id = item.id;
      switch (cmd['op']) {
        case 'dispose':
          pages.remove(page);
          submissions.remove(page);
          return null;
        case 'refresh':
          await c.queryBangumiInfoByID(id, type: 'attach');
          break;
        case 'collect':
          await collection.addCollect(item, type: cmd['value']);
          break;
        case 'review':
          submissions[page] = c.reviewSubmitter(c.collectionType);
          await c.loadReview();
          break;
        case 'submit':
          final submit = submissions[page];
          if (submit == null) return null;
          final success = await submit(
            BangumiReview(
              score: cmd['score'],
              tags: List<String>.from(cmd['tags']),
              comment: cmd['comment'],
            ),
          );
          if (!pages.containsKey(page)) return null;
          return {...state(page), 'success': success, 'comments': _comments(c)};
        case 'profile':
          await c.fillInterestUserProfileIfNeeded();
          break;
        case 'comments':
          await c.queryBangumiCommentsByID(id, refresh: cmd['refresh']);
          return _comments(c);
        case 'characters':
          await c.queryBangumiCharactersByID(id);
          return c.characterList.map((e) => e.toJson()).toList();
        case 'staff':
          await c.queryBangumiStaffsByID(id);
          return c.staffList.map(_staff).toList();
        case 'relations':
          await c.queryBangumiRelationsByID(id);
          return [
            for (final r in c.relationList)
              {'relation': r.relation, 'subject': windowSubject(r.bangumiItem)},
          ];
        case 'year':
          return BangumiRelation.yearOf(
            (await BangumiApi.getBangumiInfoByID(cmd['id']))?.airDate ?? '',
          );
        case 'character':
          character(c.characterList.firstWhere((e) => e.id == cmd['id']));
          return null;
        case 'related':
          return open(
            c.relationList
                .firstWhere((e) => e.bangumiItem.id == cmd['id'])
                .bangumiItem,
          );
        case 'search':
          if (context.mounted) context.pushNamed('/search/${cmd['tag']}');
          return null;
        case 'external':
          return launchUrl(
            Uri.https('bangumi.tv', '/subject/$id'),
            mode: LaunchMode.externalApplication,
          );
        case 'cover':
          return saveWindowCover(item);
        default:
          throw UnsupportedError('Unknown info action');
      }
      return pages.containsKey(page) ? state(page) : null;
    },
    cancel: () {
      pages.clear();
      submissions.clear();
    },
  );
}

Widget infoWindowPage(
  WindowData data,
  Future<dynamic> Function(WindowData) send,
  VoidCallback close,
) {
  final controller = WindowInfoController(data, send);
  return InfoPage(
    inputBangumiItem: controller.bangumiItem,
    infoController: controller,
    pluginsController: null,
    onClose: close,
  );
}

class WindowInfoController extends InfoController {
  WindowInfoController(WindowData data, this.send)
    : page = data['page'],
      showRating = data['rating'],
      super.window() {
    _apply(data);
  }
  final Future<dynamic> Function(WindowData) send;
  final int page;
  final bool showRating;
  final _type = Observable(0);
  final _interestValue = Observable<BangumiInterest?>(null);
  @override
  int get collectionType => _type.value;
  @override
  BangumiInterest? get interest => _interestValue.value;
  @override
  late bool reviewsEnabled;
  Future<dynamic> call(String op, [WindowData args = const {}]) =>
      send({'op': op, 'page': page, ...args});
  void _apply(WindowData? data) {
    if (data == null) return;
    bangumiItem = BangumiItem.fromJson(data['subject']);
    reviewsEnabled = data['reviews'];
    final i = data['interest'];
    runInAction(() {
      _type.value = data['type'];
      _interestValue.value = i == null
          ? null
          : BangumiInterest.fromJson(i).copyWithUser(
              user: i['user'] == null ? null : User.fromJson(i['user']),
            );
    });
  }

  Future<void> collect(int type) async {
    _apply(await call('collect', {'value': type}));
  }

  @override
  Future<void> queryBangumiInfoByID(int id, {String type = 'init'}) async {
    isLoading = true;
    try {
      _apply(await call('refresh'));
    } finally {
      isLoading = false;
    }
  }

  @override
  Future<BangumiInterest?> loadReview() async {
    _apply(await call('review'));
    return interest;
  }

  @override
  Future<bool> fillInterestUserProfileIfNeeded() async {
    if (interest == null || interest!.hasUserProfile) return false;
    _apply(await call('profile'));
    return true;
  }

  @override
  Future<bool> Function(BangumiReview) reviewSubmitter(int localType) =>
      (review) async {
        final result = await call('submit', {
          'score': review.score,
          'tags': review.tags,
          'comment': review.comment,
        });
        if (result == null) return false;
        _apply(result);
        _setComments(result['comments']);
        return result['success'];
      };
  void _setComments(List rows) {
    commentsList = ObservableList.of(
      rows.cast<WindowData>().map(CommentItem.fromJson),
    );
  }

  @override
  Future<void> queryBangumiCommentsByID(int id, {bool refresh = true}) async {
    _setComments(await call('comments', {'refresh': refresh}) ?? []);
  }

  @override
  Future<void> queryBangumiCharactersByID(int id) async {
    final List rows = await call('characters') ?? [];
    characterList = ObservableList.of(
      rows.cast<WindowData>().map(CharacterItem.fromJson),
    );
  }

  @override
  Future<void> queryBangumiStaffsByID(int id) async {
    final List rows = await call('staff') ?? [];
    staffList = ObservableList.of([
      for (final r in rows)
        StaffFullItem(
          staff: Staff.fromJson(r),
          relations: List<String>.from(r['relations']),
        ),
    ]);
  }

  @override
  Future<void> queryBangumiRelationsByID(int id) async {
    if (relationsIsLoading) return;
    relationsIsLoading = true;
    relationsQueryTimeout = false;
    try {
      final List rows = await call('relations') ?? [];
      relationList = ObservableList.of([
        for (final r in rows)
          BangumiRelation(
            relation: r['relation'],
            bangumiItem: BangumiItem.fromJson(r['subject']),
          ),
      ]);
      relationsHasLoaded = true;
    } catch (_) {
      relationsQueryTimeout = true;
      rethrow;
    } finally {
      relationsIsLoading = false;
    }
  }
}
