import 'package:material_ui/material_ui.dart';

import '../../services/reader_config_values.dart';
import '../../services/reader_menu_settings.dart';
import '../../services/reader_preferences.dart';
import '../ai_reading/ai_ui.dart';
import 'reader_theme.dart';
import 'settings/reader_settings_widgets.dart';

Future<void> showReaderMenuSettingsSheet({
  required BuildContext context,
  required ReaderThemePreset preset,
  required ReaderMenuSettings settings,
  required ValueChanged<ReaderMenuSettings> onChanged,
}) => showReaderMenuSheet(
  context: context,
  preset: preset,
  title: 'Thanh công cụ dưới',
  builder: (context) =>
      ReaderBottomToolbarEditor(settings: settings, onChanged: onChanged),
);

Future<void> showReaderMenuSheet({
  required BuildContext context,
  required ReaderThemePreset preset,
  required String title,
  required WidgetBuilder builder,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  sheetAnimationStyle: preset.isEink || MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (context) => Theme(
    data: preset.theme(Theme.of(context)),
    child: ReaderSettingsSheetFrame(
      preset: preset,
      title: title,
      closeTooltip: 'Đóng$title',
      scrollKey: ValueKey('reader-menu-$title'),
      groupChildren: false,
      children: [builder(context)],
    ),
  ),
);

class ReaderBottomToolbarEditor extends StatefulWidget {
  const ReaderBottomToolbarEditor({
    super.key,
    required this.settings,
    required this.onChanged,
  });
  final ReaderMenuSettings settings;
  final ValueChanged<ReaderMenuSettings> onChanged;

  @override
  State<ReaderBottomToolbarEditor> createState() =>
      _ReaderBottomToolbarEditorState();
}

class _ReaderBottomToolbarEditorState extends State<ReaderBottomToolbarEditor> {
  late ReaderMenuSettings _settings = widget.settings;

  void _commit(ReaderMenuSettings next) {
    setState(() => _settings = next);
    widget.onChanged(next);
  }

  Future<void> _visibility(ReaderBottomTool tool, bool visible) async {
    if (visible && _settings.needsReplacement(tool)) {
      final removed = await showDialog<ReaderBottomTool>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Thay một công cụ bằng “${tool.label}”'),
          children: [
            for (final item in _settings.bottomTools)
              if (item != ReaderBottomTool.more)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, item),
                  child: Text(item.label),
                ),
          ],
        ),
      );
      if (!mounted || removed == null) return;
      _commit(_settings.replaceBottomTool(removed, tool));
    } else {
      _commit(_settings.setBottomToolVisible(tool, visible));
    }
  }

  void _move(int index, int delta) {
    final order = _settings.bottomOrder.toList();
    final target = index + delta;
    if (target < 0 || target >= order.length) return;
    order.insert(target, order.removeAt(index));
    _commit(
      _settings.update({
        'readBottomToolbarOrder': order.map((tool) => tool.key).toList(),
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final order = _settings.bottomOrder;
    return ReaderPanelSections(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Phía trên cố định bốn công cụ nhanh, phía dưới mỗi hàng bốn, tối đa tám. “Cài đặt” luôn được giữ; nhân vật và cuộn dùng chung một vị trí. Công cụ ẩn có thể mở từ “Cài đặt”.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: ReaderPanelStyle.rowPadding,
          child: Wrap(
            spacing: 8,
            children: [
              for (final tool in _settings.bottomTools)
                Chip(label: Text(tool.label)),
            ],
          ),
        ),
        for (var index = 0; index < order.length; index++)
          ListTile(
            key: ValueKey('reader-bottom-config-${order[index].key}'),
            contentPadding: ReaderPanelStyle.rowPadding,
            title: Text(order[index].label),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Di chuyển lên',
                  onPressed: index == 0 ? null : () => _move(index, -1),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  tooltip: 'Di chuyển xuống',
                  onPressed: index == order.length - 1
                      ? null
                      : () => _move(index, 1),
                  icon: const Icon(Icons.arrow_downward),
                ),
                Switch(
                  value: _settings.bottomTools.contains(order[index]),
                  onChanged: order[index] == ReaderBottomTool.more
                      ? null
                      : (visible) => _visibility(order[index], visible),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class ReaderMenuChoice extends StatelessWidget {
  const ReaderMenuChoice({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String title;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ReaderPanelDropdown<String>(
    key: ValueKey('$title-$value'),
    label: title,
    value: options.containsKey(value) ? value : options.keys.first,
    items: [
      for (final entry in options.entries)
        DropdownMenuItem(value: entry.key, child: Text(entry.value)),
    ],
    onChanged: (value) {
      if (value != null) onChanged(value);
    },
  );
}

class ReaderMenuNumber extends StatelessWidget {
  const ReaderMenuNumber({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.suffix = '',
  });
  final String title;
  final double value, min, max;
  final String suffix;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$title · ${value.round()}$suffix'),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: (max - min).round(),
          onChanged: onChanged,
        ),
      ],
    ),
  );
}

const readerFloatingColorOptions = <String, String>{
  'vibrant': 'Rực rỡ',
  'expressive': 'Thể hiện',
  'rainbow': 'Cầu vồng',
  'fruitSalad': 'Rực rỡ',
};

Future<void> showReaderFloatingSettingsSheet({
  required BuildContext context,
  required ReaderThemePreset preset,
  required ReaderMenuSettings settings,
  required ValueChanged<ReaderMenuSettings> onChanged,
  required ReaderConfigValues style,
  required ValueChanged<ReaderConfigValues> onStyleChanged,
}) => showReaderMenuSheet(
  context: context,
  preset: preset,
  title: 'Cài đặt nổi',
  builder: (context) => _ReaderFloatingEditor(
    settings: settings,
    onChanged: onChanged,
    style: style,
    onStyleChanged: onStyleChanged,
  ),
);

class _ReaderFloatingEditor extends StatefulWidget {
  const _ReaderFloatingEditor({
    required this.settings,
    required this.onChanged,
    required this.style,
    required this.onStyleChanged,
  });
  final ReaderMenuSettings settings;
  final ValueChanged<ReaderMenuSettings> onChanged;
  final ReaderConfigValues style;
  final ValueChanged<ReaderConfigValues> onStyleChanged;
  @override
  State<_ReaderFloatingEditor> createState() => _ReaderFloatingEditorState();
}

class _ReaderFloatingEditorState extends State<_ReaderFloatingEditor> {
  late ReaderMenuSettings _settings = widget.settings;
  late ReaderConfigValues _style = widget.style;

  void _commit(ReaderMenuSettings settings) {
    setState(() => _settings = settings);
    widget.onChanged(settings);
  }

  void _config(String key, dynamic value) =>
      _commit(_settings.update({key: value}));

  void _appearance(String key, dynamic value) {
    setState(() => _style = _style.update({key: value}));
    widget.onStyleChanged(_style);
  }

  void _moveFloating(int index, int delta) {
    final order = _settings.floatingOrder;
    final target = index + delta;
    if (target < 0 || target >= order.length) return;
    order.insert(target, order.removeAt(index));
    _config('readFloatingToolOrder', order.map((tool) => tool.key).toList());
  }

  Widget _flag(String title, String key) => SwitchListTile(
    contentPadding: ReaderPanelStyle.rowPadding,
    title: Text(title),
    value: _settings.flag(key),
    onChanged: (value) => _config(key, value),
  );

  Future<void> _pickSeed(String key, String title) async {
    final input = await showAiTextInputDialog(
      context,
      title: title,
      hint: 'Hệ thập lục phân ARGB, 00000000 theo ứng dụng, ví dụ FF6750A4',
      initial: _style
          .integer(key)
          .toRadixString(16)
          .padLeft(8, '0')
          .toUpperCase(),
      maxLines: 1,
    );
    if (!mounted || input == null) return;
    final hex = input.replaceAll('#', '').trim();
    final selected = RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(hex)
        ? int.tryParse(hex, radix: 16)
        : null;
    if (selected == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Hãy nhập màu thập lục phân ARGB 8 ký tự'),
        ),
      );
      return;
    }
    _appearance(key, selected);
  }

  @override
  Widget build(BuildContext context) {
    final order = _settings.floatingOrder;
    final followApp = _settings.flag('readFloatingFollowAppGlobally.v1');
    final styleKey = followApp
        ? 'readFloatingGlobalColorStyle.v1'
        : 'readFloatingColorStyle';
    return ReaderPanelSections(
      children: [
        const ReaderSettingsSectionHeader(title: 'Màu sắc và giao diện'),
        _flag(
          'Tất cả preset đọc theo phối màu ứng dụng',
          'readFloatingFollowAppGlobally.v1',
        ),
        _flag('Kính lỏng', 'readFloatingLiquidGlass.v1'),
        ReaderMenuChoice(
          title: 'Phong cách màu sắc',
          value: followApp
              ? _settings.text(styleKey)
              : _style.text(styleKey, 'vibrant'),
          options: readerFloatingColorOptions,
          onChanged: (value) => followApp
              ? _config(styleKey, value)
              : _appearance(styleKey, value),
        ),
        for (final entry in {
          'readFloatingSeed': 'Màu nổi ban ngày',
          'readFloatingSeedNight': 'Màu nổi ban đêm',
        }.entries)
          ListTile(
            contentPadding: ReaderPanelStyle.rowPadding,
            title: Text(entry.value),
            subtitle: Text(
              followApp
                  ? 'Do ứng dụng quản lý thống nhất'
                  : _style.integer(entry.key) == 0
                  ? 'Theo ứng dụng'
                  : '#${_style.integer(entry.key).toRadixString(16).padLeft(8, '0').toUpperCase()}',
            ),
            trailing: CircleAvatar(
              backgroundColor: _style.integer(entry.key) == 0
                  ? Theme.of(context).colorScheme.primary
                  : Color(_style.integer(entry.key)),
              radius: 14,
            ),
            onTap: followApp ? null : () => _pickSeed(entry.key, entry.value),
          ),
        ReaderMenuNumber(
          title: 'Độ trong suốt của cửa sổ nổi',
          value: _style.number('readFloatingTransparency'),
          min: 0,
          max: 100,
          suffix: '%',
          onChanged: (value) =>
              _appearance('readFloatingTransparency', value.round()),
        ),
        ReaderMenuNumber(
          title: 'Độ đậm màu chính',
          value: _style.number('readFloatingPrimaryStrength', 50),
          min: 0,
          max: 100,
          suffix: '%',
          onChanged: (value) =>
              _appearance('readFloatingPrimaryStrength', value.round()),
        ),
        const ReaderSettingsDivider(),
        const ReaderSettingsSectionHeader(title: 'Công cụ và tiến độ'),
        SwitchListTile(
          contentPadding: ReaderPanelStyle.rowPadding,
          title: const Text('Hiển thị thanh công cụ bên cạnh'),
          value: _settings.floatingRailVisible,
          onChanged: (value) => _commit(
            _settings.update({
              'showBrightnessView': value,
              'readFloatingRailOptIn.v2': value,
            }),
          ),
        ),
        _flag('Hiển thị tiến độ chương', 'readMenuShowChapterProgress'),
        ReaderMenuChoice(
          title: 'Kiểu mục lục',
          value: _settings.text('readCatalogStyle'),
          options: const {
            'card': 'Thẻ',
            'compactSide': 'Thanh bên gọn',
            'denseList': 'Danh sách dày',
          },
          onChanged: (value) => _config('readCatalogStyle', value),
        ),
        ReaderMenuChoice(
          title: 'Hành vi thanh tiến độ',
          value: _settings.text('progressBarBehavior'),
          options: const {
            'page': 'Số trang chương hiện tại',
            'chapter': 'Toàn bộ chương của sách',
          },
          onChanged: (value) => _config('progressBarBehavior', value),
        ),
        for (var index = 0; index < order.length; index++)
          ListTile(
            contentPadding: ReaderPanelStyle.rowPadding,
            title: Text(order[index].label),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Di chuyển lên',
                  onPressed: index == 0 ? null : () => _moveFloating(index, -1),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  tooltip: 'Di chuyển xuống',
                  onPressed: index == order.length - 1
                      ? null
                      : () => _moveFloating(index, 1),
                  icon: const Icon(Icons.arrow_downward),
                ),
                Switch(
                  value: _settings.floatingTools.contains(order[index]),
                  onChanged: (value) => _commit(
                    _settings.setFloatingToolVisible(order[index], value),
                  ),
                ),
              ],
            ),
          ),
        const ReaderSettingsDivider(),
        const ReaderSettingsSectionHeader(
          title: 'Thanh công cụ văn bản đã chọn',
        ),
        _flag('Hiển thị tên tính năng', 'textSelectionShowText'),
        _flag('Theo phối màu nổi', 'textSelectionFollowFloatingPalette'),
        _SelectionActionsEditor(settings: _settings, onChanged: _commit),
      ],
    );
  }
}

class _SelectionActionsEditor extends StatelessWidget {
  const _SelectionActionsEditor({
    required this.settings,
    required this.onChanged,
  });
  final ReaderMenuSettings settings;
  final ValueChanged<ReaderMenuSettings> onChanged;
  static const labels = <String, String>{
    'replace': 'Thay thế',
    'copy': 'Sao chép',
    'highlight': 'Gạch chân',
    'read_aloud': 'Đọc thành tiếng',
    'search': 'Tìm kiếm',
    'ai_purify': 'Làm sạch AI',
    'scene_illustration': 'Hình minh họa cảnh',
    'character_card': 'Thẻ nhân vật',
    'browser': 'Trình duyệt',
    'share': 'Chia sẻ',
    'edit': 'Chỉnh sửa',
  };

  @override
  Widget build(BuildContext context) {
    final order = {
      ...settings.strings('textSelectionActionOrder').where(labels.containsKey),
      ...labels.keys,
    }.toList();
    final disabled = settings.strings('textSelectionDisabledActions').toSet();
    void move(int index, int delta) {
      final target = index + delta;
      if (target < 0 || target >= order.length) return;
      order.insert(target, order.removeAt(index));
      onChanged(settings.update({'textSelectionActionOrder': order}));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < order.length; index++)
          ListTile(
            contentPadding: ReaderPanelStyle.rowPadding,
            title: Text(labels[order[index]]!),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Di chuyển lên',
                  onPressed: index == 0 ? null : () => move(index, -1),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  tooltip: 'Di chuyển xuống',
                  onPressed: index == order.length - 1
                      ? null
                      : () => move(index, 1),
                  icon: const Icon(Icons.arrow_downward),
                ),
                Switch(
                  value: !disabled.contains(order[index]),
                  onChanged: (visible) {
                    visible
                        ? disabled.remove(order[index])
                        : disabled.add(order[index]);
                    onChanged(
                      settings.update({
                        'textSelectionDisabledActions': disabled.toList(),
                      }),
                    );
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }
}
