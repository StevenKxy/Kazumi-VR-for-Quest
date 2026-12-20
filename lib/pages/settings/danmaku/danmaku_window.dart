import 'dart:async';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/pages/my/my_controller.dart';
import 'package:kazumi/pages/video/quest_side_panel.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:mobx/mobx.dart';

final _keys = <SettingKey<Object?>>[
  SettingsKeys.danmakuBorderSize,
  SettingsKeys.danmakuDuration,
  SettingsKeys.danmakuBorder,
  SettingsKeys.danmakuFontWeight,
  SettingsKeys.danmakuFontSize,
  SettingsKeys.danmakuOpacity,
  SettingsKeys.danmakuArea,
  SettingsKeys.danmakuLineHeight,
  SettingsKeys.danmakuScroll,
  SettingsKeys.danmakuTop,
  SettingsKeys.danmakuBottom,
  SettingsKeys.danmakuFollowSpeed,
  SettingsKeys.danmakuTimeOffset,
  SettingsKeys.danmakuChConvert,
  SettingsKeys.questFloatingDanmaku,
  SettingsKeys.questDanmakuDepthPercent,
];

Object? _read(SettingKey<Object?> key) => switch (key) {
  SettingKey<bool> k => GStorage.getSetting<bool>(k),
  SettingKey<double> k => GStorage.getSetting<double>(k),
  SettingKey<int> k => GStorage.getSetting<int>(k),
  _ => throw UnsupportedError(key.name),
};

WindowData danmakuWindowState(
  DanmakuOption option,
  WindowData values,
  List<String> rules,
) => {
  'settings': values,
  'rules': rules,
  'option': {
    'fontSize': option.fontSize,
    'fontWeight': option.fontWeight,
    'opacity': option.opacity,
    'area': option.area,
    'lineHeight': option.lineHeight,
    'strokeWidth': option.strokeWidth,
    'hideTop': option.hideTop,
    'hideBottom': option.hideBottom,
    'hideScroll': option.hideScroll,
  },
};

WindowBinding danmakuSettingsBinding(
  DanmakuController Function() canvas,
  void Function() speed,
) {
  final owner = inject<MyController>();
  return WindowBinding(QuestPanelKind.danmaku,
    () => danmakuWindowState(canvas().option, {
      for (final key in _keys) key.name: _read(key),
    }, owner.shieldList.toList()),
    (c) async {
      switch (c['op']) {
        case 'add':
          return owner.addShieldList(c['rule']);
        case 'remove':
          return owner.removeShieldList(c['rule']);
        case 'setting':
          final key = _keys.singleWhere((k) => k.name == c['key']);
          final v = c['value'];
          final target = canvas();
          final o = target.option;
          // Patch only the edited field. Playback speed and other live options
          // may have changed on the player since the window opened.
          final next = switch (key) {
            SettingsKeys.danmakuBorder => o.copyWith(
              strokeWidth: v
                  ? GStorage.getSetting(SettingsKeys.danmakuBorderSize)
                  : 0.0,
            ),
            SettingsKeys.danmakuBorderSize => o.copyWith(strokeWidth: v),
            SettingsKeys.danmakuFontWeight => o.copyWith(fontWeight: v),
            _ when key == SettingsKeys.danmakuFontSize => o.copyWith(
              fontSize: v,
            ),
            SettingsKeys.danmakuOpacity => o.copyWith(opacity: v),
            SettingsKeys.danmakuArea => o.copyWith(area: v),
            SettingsKeys.danmakuLineHeight => o.copyWith(lineHeight: v),
            SettingsKeys.danmakuScroll => o.copyWith(hideScroll: !v),
            SettingsKeys.danmakuTop => o.copyWith(hideTop: !v),
            SettingsKeys.danmakuBottom => o.copyWith(hideBottom: !v),
            _ => null,
          };
          if (next != null) target.updateOption(next);
          final write = GStorage.putSetting(key, v);
          if (key == SettingsKeys.danmakuDuration ||
              key == SettingsKeys.danmakuFollowSpeed) {
            speed();
          }
          if (key == SettingsKeys.danmakuTimeOffset) target.clear();
          await write;
      }
      return null;
    },
  );
}

class DanmakuPreferences {
  const DanmakuPreferences() : _remote = null;
  const DanmakuPreferences.window(this._remote);
  final DanmakuMirror? _remote;
  T getSetting<T>(SettingKey<T> key) => _remote == null
      ? GStorage.getSetting(key)
      : _remote.values[key.name] as T;
  Future<void> putSetting<T>(SettingKey<T> key, T value) async {
    final remote = _remote;
    if (remote == null) return GStorage.putSetting(key, value);
    remote.values[key.name] = value;
    remote.changes.add(key.name);
    await remote.send({'op': 'setting', 'key': key.name, 'value': value});
  }

  Stream<void> watchSettings(Iterable<SettingKey<Object?>> keys) =>
      _remote?.changes.stream
          .where((name) => keys.any((k) => k.name == name))
          .map<void>((_) {}) ??
      GStorage.watchSettings(keys);
}

class DanmakuMirror {
  DanmakuMirror(WindowData data, this.send)
    : values = data['settings'],
      rules = ObservableList.of(List<String>.from(data['rules'])) {
    final o = data['option'];
    option = DanmakuOption(
      fontSize: o['fontSize'],
      fontWeight: o['fontWeight'],
      area: o['area'],
      opacity: o['opacity'],
      lineHeight: o['lineHeight'],
      strokeWidth: o['strokeWidth'],
      hideTop: o['hideTop'],
      hideBottom: o['hideBottom'],
      hideScroll: o['hideScroll'],
    );
  }
  final WindowData values;
  final Future<dynamic> Function(WindowData) send;
  final changes = StreamController<String>.broadcast();
  final ObservableList<String> rules;
  late DanmakuOption option;
  void syncRules(List rows) => runInAction(() {
    rules
      ..clear()
      ..addAll(rows.cast<String>());
  });
}
