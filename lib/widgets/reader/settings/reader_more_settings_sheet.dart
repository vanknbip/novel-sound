import '../../../services/drama_feature_preferences.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../services/linux_platform.dart';
import '../../../services/reader_preferences.dart';
import '../../app_ui/app_ui_scope.dart';
import '../reader_tap_zone_sheet.dart';
import '../reader_theme.dart';
import 'reader_settings_state.dart';
import 'reader_typography_settings.dart';
import 'reader_settings_widgets.dart';

/// Actions that close both settings sheets before opening their destination.
enum ReaderMoreSettingsResult { textReplacement, listeningSource }

enum ReaderBehaviorCategory { all, page, theme, turn, operations, listening }

/// 打开「更多设置」。
///
/// 单独一层约 75% 高的面板，而不是首屏内翻页：改动行距 / 字距时页面还露在
/// 上方，能直接看到实时预览；高度低于首屏，正文不会被完全盖住。
Future<ReaderMoreSettingsResult?> showReaderMoreSettings({
  required BuildContext context,
  required ReaderPreferences initialValue,
  required ValueChanged<ReaderPreferences> onChanged,
  required bool einkOverride,
  required bool oledOverride,
  required bool backgroundLocked,
  bool showListeningSource = false,
}) {
  return showModalBottomSheet<ReaderMoreSettingsResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppUiScope.isClassic(context) ? null : Colors.transparent,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) => ReaderMoreSettingsSheet(
      initialValue: initialValue,
      onChanged: onChanged,
      einkOverride: einkOverride,
      oledOverride: oledOverride,
      backgroundLocked: backgroundLocked,
      showListeningSource: showListeningSource,
    ),
  );
}

class ReaderMoreSettingsSheet extends StatefulWidget {
  const ReaderMoreSettingsSheet({
    super.key,
    required this.initialValue,
    required this.onChanged,
    this.einkOverride = false,
    this.oledOverride = false,
    this.backgroundLocked = false,
    this.showListeningSource = false,
    this.category = ReaderBehaviorCategory.all,
    this.embedded = false,
    this.onAction,
  });

  final ReaderPreferences initialValue;
  final ValueChanged<ReaderPreferences> onChanged;

  /// 全局墨水屏 / OLED 接管背景时，恢复默认不能悄悄改掉保存的预设。
  final bool einkOverride;
  final bool oledOverride;
  final bool backgroundLocked;
  final bool showListeningSource;
  final ReaderBehaviorCategory category;
  final bool embedded;
  final ValueChanged<ReaderMoreSettingsResult>? onAction;

  @override
  State<ReaderMoreSettingsSheet> createState() =>
      _ReaderMoreSettingsSheetState();
}

class _ReaderMoreSettingsSheetState
    extends ReaderSettingsState<ReaderMoreSettingsSheet> {
  @override
  ReaderPreferences get initialPreferences => widget.initialValue;

  @override
  ValueChanged<ReaderPreferences> get onPreferencesChanged => widget.onChanged;

  ReaderThemePreset get _displayPreset {
    if (widget.einkOverride) return ReaderThemePreset.eink;
    if (widget.oledOverride) return ReaderThemePreset.dark;
    return value.themePreset;
  }

  void _apply(ReaderPreferences Function(ReaderPreferences) change) =>
      commitPreferences(change(value));

  @override
  void commitPreferences(ReaderPreferences next) {
    if (!mounted) return;
    if (!widget.embedded) {
      super.commitPreferences(next);
      return;
    }
    // The category host owns the debounce and final flush. Do not leave a
    // second timer in a child that can disappear during navigation.
    adoptPreferences(next);
    widget.onChanged(next.normalized());
  }

  bool get _noAnimation =>
      value.pageTurnStyle == ReaderPageTurnStyle.none || value.instantSwipeTurn;

  void _setNoAnimation(bool enabled) {
    commitPreferences(
      value.copyWith(
        pageTurnStyle: enabled
            ? ReaderPageTurnStyle.none
            : ReaderPageTurnStyle.slide,
        instantSwipeTurn: enabled,
      ),
    );
  }

  /// 恢复默认排版：保留亮度与跟随系统；背景被全局模式接管时，也保留用户
  /// 已保存的预设，关闭全局模式后仍回到原来那套背景。
  Future<void> _editTapZones() async {
    flushPreferences();
    final zones = await showReaderTapZoneEditor(
      context: context,
      initialZones: value.tapZones,
      preset: _displayPreset,
    );
    if (zones != null && mounted) {
      _apply((current) => current.copyWith(tapZones: zones));
    }
  }

  @override
  void didUpdateWidget(ReaderMoreSettingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue) {
      adoptPreferences(widget.initialValue);
    }
  }

  void _action(ReaderMoreSettingsResult action) {
    flushPreferences();
    if (widget.onAction case final callback?) {
      callback(action);
    } else {
      Navigator.pop(context, action);
    }
  }

  bool _shows(ReaderBehaviorCategory category) =>
      widget.category == ReaderBehaviorCategory.all ||
      widget.category == category;

  bool get _compactForm =>
      AppUiScope.isClassic(context) &&
      widget.category == ReaderBehaviorCategory.all &&
      !widget.embedded;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      if (widget.category == ReaderBehaviorCategory.all) ...[
        if (!_compactForm) const ReaderSettingsSectionHeader(title: 'Bố cục'),
        ReaderTypographySettings(
          value: value,
          onChanged: commitPreferences,
          backgroundLocked: widget.backgroundLocked,
        ),
        const ReaderSettingsDivider(),
      ],
      if (_shows(ReaderBehaviorCategory.operations)) ...[
        const ReaderSettingsSectionHeader(title: 'Thao tác'),
        ReaderSettingsNavRow(label: 'Vùng nhấn', onTap: _editTapZones),
        if (!isLinuxDesktop)
          ReaderSettingsSwitchRow(
            label: 'Lật trang bằng phím âm lượng',
            value: value.volumeKeyTurn,
            onChanged: (on) => _apply((p) => p.copyWith(volumeKeyTurn: on)),
          ),
      ],
      if (_shows(ReaderBehaviorCategory.turn) ||
          widget.category == ReaderBehaviorCategory.operations) ...[
        ReaderSettingsSwitchRow(
          label: 'Đọc liên tục',
          value: value.continuousReading,
          onChanged: (on) => _apply((p) => p.copyWith(continuousReading: on)),
        ),
        ReaderSettingsSwitchRow(
          label: 'Lật trang không hiệu ứng động',
          value: _noAnimation,
          onChanged: _setNoAnimation,
        ),
      ],
      if (_shows(ReaderBehaviorCategory.page)) ...[
        if (_compactForm) const ReaderSettingsDivider(),
        const ReaderSettingsSectionHeader(title: 'Hiển thị'),
        _columnModeRow(),
        _infoModeRow(),
        ReaderSettingsSwitchRow(
          label: 'Thanh trạng thái hệ thống',
          value: value.showSystemStatusBar,
          onChanged: (on) => _apply((p) => p.copyWith(showSystemStatusBar: on)),
        ),
        ReaderSettingsSwitchRow(
          label: 'Thanh điều hướng dưới',
          value: value.showSystemNavigationBar,
          onChanged: (on) =>
              _apply((p) => p.copyWith(showSystemNavigationBar: on)),
        ),
        ReaderSettingsSwitchRow(
          label: 'Bong bóng bình luận đoạn',
          value: value.showParagraphBubbles,
          onChanged: (on) =>
              _apply((p) => p.copyWith(showParagraphBubbles: on)),
        ),
        ReaderSettingsSwitchRow(
          key: const ValueKey('reader-dialogue-highlight'),
          label: 'Tô sáng hội thoại nội dung',
          value: value.dialogueHighlight,
          onChanged: (on) => _apply((p) => p.copyWith(dialogueHighlight: on)),
        ),
        if (value.dialogueHighlight) _dialogueStyleRow(),
        ReaderSettingsSwitchRow(
          label: 'Luôn sáng màn hình',
          value: value.keepScreenOn,
          onChanged: (on) => _apply((p) => p.copyWith(keepScreenOn: on)),
        ),
      ],
      if (_shows(ReaderBehaviorCategory.theme) &&
          (widget.einkOverride || value.themePreset == ReaderThemePreset.eink))
        _einkRefreshRow(),
      if (_shows(ReaderBehaviorCategory.listening)) ...[
        if (_compactForm) const ReaderSettingsDivider(),
        _listeningSection(),
      ],
      if (_shows(ReaderBehaviorCategory.operations)) ...[
        if (!isLinuxDesktop && DramaFeaturePreferences.visible) ...[
          const ReaderSettingsDivider(),
          ..._videoSettings(),
        ],
        const ReaderSettingsDivider(),
        ReaderSettingsNavRow(
          label: 'Thay thế nội dung',
          icon: LucideIcons.replace,
          onTap: () => _action(ReaderMoreSettingsResult.textReplacement),
        ),
      ],
    ];
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return ReaderSettingsFormLayout(
      compact: _compactForm,
      child: ReaderSettingsSheetFrame(
        preset: _displayPreset,
        title: 'Thêm cài đặt',
        closeTooltip: 'Đóng cài đặt thêm',
        scrollKey: const ValueKey('reader-more-settings-scroll'),
        maxHeightFactor: 0.75,
        onClose: flushPreferences,
        children: children,
      ),
    );
  }

  Widget _dialogueStyleRow() => ReaderSettingsRow(
    label: 'Kiểu đối thoại',
    child: ReaderSettingsChipRow(
      children: [
        for (final style in ReaderDialogueHighlightStyle.values)
          ReaderSettingsChip(
            key: ValueKey('reader-dialogue-style-${style.name}'),
            label: switch (style) {
              ReaderDialogueHighlightStyle.automatic => 'Tự động',
              ReaderDialogueHighlightStyle.background => 'Nền',
              ReaderDialogueHighlightStyle.underline => 'Gạch chân',
            },
            selected: value.dialogueHighlightStyle == style,
            onTap: () => _apply(
              (current) => current.copyWith(dialogueHighlightStyle: style),
            ),
          ),
      ],
    ),
  );

  List<Widget> _videoSettings() => [
    const ReaderSettingsSectionHeader(title: 'Phim chuyển thể'),
    ReaderSettingsSwitchRow(
      label: 'Trình đọc hiển thị bóng nổi 「Xem」',
      value: value.showVideoButton,
      onChanged: (on) =>
          _apply((current) => current.copyWith(showVideoButton: on)),
    ),
    ReaderSettingsSwitchRow(
      label: 'Phát phim chuyển thể theo chương đang đọc',
      value: value.videoChapterSync,
      onChanged: (on) =>
          _apply((current) => current.copyWith(videoChapterSync: on)),
    ),
  ];

  Widget _listeningSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const ReaderSettingsSectionHeader(title: 'Nghe sách'),
      if (widget.showListeningSource)
        ReaderSettingsNavRow(
          label: 'Cách nghe sách',
          icon: LucideIcons.headphones,
          onTap: () => _action(ReaderMoreSettingsResult.listeningSource),
        ),
      ReaderSettingsSwitchRow(
        label: 'Theo lật trang',
        value: value.listeningFollow,
        onChanged: (on) =>
            _apply((current) => current.copyWith(listeningFollow: on)),
      ),
      ReaderSettingsSwitchRow(
        label: 'Tô sáng câu đang đọc thành tiếng',
        value: value.narrationHighlight,
        onChanged: (on) =>
            _apply((current) => current.copyWith(narrationHighlight: on)),
      ),
      // 高亮样式：背景色块 / 文字下划线，或「自动」（墨水屏下划线、其余背景）。
      // 高亮色板：第一枚「自动」跟随当前背景派生（背景同色系深一档），
      // 后面是可选的固定色。关掉高亮时不必展示。
      if (value.narrationHighlight) ...[
        ReaderSettingsRow(
          label: 'Kiểu tô sáng',
          child: _highlightStylePicker(),
        ),
        ReaderSettingsRow(label: 'Màu tô sáng', child: _highlightColorPicker()),
      ],
    ],
  );

  /// 高亮样式选择：null = 自动（墨水屏下划线，其余背景色块）。
  Widget _highlightStylePicker() {
    final preset = ReaderSettingsTheme.of(context);
    final selected = value.narrationHighlightStyle;
    if (_compactForm) {
      return ReaderSettingsChipRow(
        children: [
          for (final (style, label) in const <(int?, String)>[
            (null, 'Tự động'),
            (ReaderPreferences.narrationHighlightStyleWash, 'Nền'),
            (ReaderPreferences.narrationHighlightStyleUnderline, 'Gạch chân'),
          ])
            ReaderSettingsChip(
              key: ValueKey('reader-narration-style-${style ?? 'auto'}'),
              label: label,
              selected: selected == style,
              onTap: () => _apply(
                (current) => style == null
                    ? current.copyWith(autoNarrationHighlightStyle: true)
                    : current.copyWith(narrationHighlightStyle: style),
              ),
            ),
        ],
      );
    }

    Widget chip(int? style, String label) {
      final active = selected == style;
      return Padding(
        padding: const EdgeInsets.only(right: 10),
        child: InkWell(
          key: ValueKey('reader-narration-style-${style ?? 'auto'}'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => _apply(
            (current) => style == null
                ? current.copyWith(autoNarrationHighlightStyle: true)
                : current.copyWith(narrationHighlightStyle: style),
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: active
                    ? preset.paletteOf(context).textColor
                    : preset
                          .paletteOf(context)
                          .textColor
                          .withValues(alpha: 0.25),
                width: active ? 2 : 1,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: preset.paletteOf(context).textColor,
                fontSize: 13,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(
      children: [
        chip(null, 'Tự động'),
        chip(ReaderPreferences.narrationHighlightStyleWash, 'Nền'),
        chip(ReaderPreferences.narrationHighlightStyleUnderline, 'Gạch chân'),
      ],
    );
  }

  /// 高亮底色选择：null = 自动（跟随背景派生），其余为
  /// [ReaderPreferences.narrationHighlightPresets] 里的固定色。
  Widget _highlightColorPicker() {
    final preset = ReaderSettingsTheme.of(context);
    final selected = value.narrationHighlightColor;

    Widget dot(int? argb) {
      final active = selected == argb;
      final color = argb == null
          ? Color.alphaBlend(
              preset.paletteOf(context).textColor.withValues(alpha: 0.10),
              preset.paletteOf(context).panelColor,
            )
          : Color(argb);
      final swatch = Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: active
                ? preset.paletteOf(context).textColor
                : preset.paletteOf(context).textColor.withValues(alpha: 0.25),
            width: active ? 2 : 1,
          ),
        ),
        child: argb == null
            ? Icon(
                Icons.auto_awesome,
                size: 13,
                color: preset.paletteOf(context).textColor,
              )
            : null,
      );
      final target = InkWell(
        key: ValueKey('reader-narration-color-${argb ?? 'auto'}'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => _apply(
          (current) => argb == null
              ? current.copyWith(autoNarrationHighlightColor: true)
              : current.copyWith(narrationHighlightColor: argb),
        ),
        child: _compactForm
            ? SizedBox(width: 48, height: 48, child: Center(child: swatch))
            : swatch,
      );
      return Padding(
        padding: EdgeInsets.only(right: _compactForm ? 0 : 10),
        child: _compactForm
            ? Semantics(
                button: true,
                selected: active,
                label: argb == null
                    ? 'Màu làm nổi bật tự động'
                    : 'Màu tô sáng ${ReaderPreferences.narrationHighlightPresets.indexOf(argb) + 1}',
                child: target,
              )
            : target,
      );
    }

    return Wrap(
      children: [
        dot(null),
        for (final argb in ReaderPreferences.narrationHighlightPresets)
          dot(argb),
      ],
    );
  }

  Widget _columnModeRow() => ReaderSettingsRow(
    label: 'Chia cột trang',
    child: ReaderSettingsChipRow(
      children: [
        for (final mode in ReaderColumnMode.values)
          ReaderSettingsChip(
            key: ValueKey('reader-column-${mode.name}'),
            label: switch (mode) {
              ReaderColumnMode.auto => 'Tự động',
              ReaderColumnMode.single => 'Một cột',
              ReaderColumnMode.dual => 'Hai cột',
            },
            selected: value.columnMode == mode,
            onTap: () => _apply(
              (current) => current.copyWith(
                columnMode: mode,
                pageMode: mode == ReaderColumnMode.dual
                    ? ReaderPageMode.paged
                    : null,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _infoModeRow() => ReaderSettingsRow(
    label: 'Thông tin đọc',
    child: ReaderSettingsChipRow(
      children: [
        for (final mode in ReaderInfoMode.values)
          ReaderSettingsChip(
            key: ValueKey('reader-info-${mode.name}'),
            label: switch (mode) {
              ReaderInfoMode.hidden => 'Đóng',
              ReaderInfoMode.compact => 'Tối giản',
              ReaderInfoMode.detailed => 'Chi tiết',
            },
            selected: value.readingInfoMode == mode,
            onTap: () =>
                _apply((current) => current.copyWith(readingInfoMode: mode)),
          ),
      ],
    ),
  );

  Widget _einkRefreshRow() => ReaderSettingsRow(
    label: 'Làm mới toàn màn hình',
    child: ReaderSettingsStepper(
      key: const ValueKey('einkRefreshInterval'),
      value: value.einkRefreshInterval == 0
          ? 'Đóng'
          : '${value.einkRefreshInterval} trang',
      decreaseTooltip: 'Giảm khoảng thời gian làm mới',
      increaseTooltip: 'Tăng khoảng thời gian làm mới',
      onDecrease: value.einkRefreshInterval > 0
          ? () => _apply(
              (current) => current.copyWith(
                einkRefreshInterval: current.einkRefreshInterval - 1,
              ),
            )
          : null,
      onIncrease: value.einkRefreshInterval < 100
          ? () => _apply(
              (current) => current.copyWith(
                einkRefreshInterval: current.einkRefreshInterval + 1,
              ),
            )
          : null,
    ),
  );
}
