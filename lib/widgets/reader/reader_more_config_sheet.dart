import 'package:material_ui/material_ui.dart';

import '../../services/reader_menu_settings.dart';
import '../../services/reader_preferences.dart';
import 'reader_menu_settings_sheet.dart';
import 'settings/reader_settings_widgets.dart';

Future<void> showReaderMoreConfigSheet({
  required BuildContext context,
  required ReaderThemePreset preset,
  required ReaderMenuSettings settings,
  required ValueChanged<ReaderMenuSettings> onChanged,
  required ValueChanged<ReaderBottomTool> onToolSelected,
  required VoidCallback onPageTurning,
}) => showReaderMenuSheet(
  context: context,
  preset: preset,
  title: 'Thêm cài đặt',
  builder: (context) => _ReaderMoreConfigEditor(
    preset: preset,
    settings: settings,
    onChanged: onChanged,
    onToolSelected: onToolSelected,
    onPageTurning: onPageTurning,
  ),
);

Future<void> showReaderPageTurningSettingsSheet({
  required BuildContext context,
  required ReaderThemePreset preset,
  required ReaderMenuSettings settings,
  required ValueChanged<ReaderMenuSettings> onChanged,
  required Widget pageSettings,
}) => showReaderMenuSheet(
  context: context,
  preset: preset,
  title: 'Cài đặt lật trang',
  builder: (context) => _ReaderMoreConfigEditor(
    preset: preset,
    settings: settings,
    onChanged: onChanged,
    onToolSelected: (_) {},
    onPageTurning: () {},
    pageSettings: pageSettings,
    pageTurningOnly: true,
  ),
);

class _ReaderMoreConfigEditor extends StatefulWidget {
  const _ReaderMoreConfigEditor({
    required this.preset,
    required this.settings,
    required this.onChanged,
    required this.onToolSelected,
    required this.onPageTurning,
    this.pageTurningOnly = false,
    this.pageSettings,
  });
  final ReaderThemePreset preset;
  final ReaderMenuSettings settings;
  final ValueChanged<ReaderMenuSettings> onChanged;
  final ValueChanged<ReaderBottomTool> onToolSelected;
  final VoidCallback onPageTurning;
  final bool pageTurningOnly;
  final Widget? pageSettings;

  @override
  State<_ReaderMoreConfigEditor> createState() =>
      _ReaderMoreConfigEditorState();
}

class _ReaderMoreConfigEditorState extends State<_ReaderMoreConfigEditor> {
  late ReaderMenuSettings _settings = widget.settings;

  void _commit(ReaderMenuSettings next) {
    setState(() => _settings = next);
    widget.onChanged(next);
  }

  void _update(String key, dynamic value) => _commit(
    _settings.update({
      key: value,
      if (value == true && key == 'readBodyToLh')
        'paddingDisplayCutouts': false,
      if (value == true && key == 'paddingDisplayCutouts')
        'readBodyToLh': false,
    }),
  );

  void _open(ReaderBottomTool tool) {
    Navigator.pop(context);
    widget.onToolSelected(tool);
  }

  Widget _flag(String label, String key) => SwitchListTile(
    contentPadding: ReaderPanelStyle.rowPadding,
    title: Text(label),
    value: _settings.flag(key),
    onChanged: (value) => _update(key, value),
  );

  Widget _choice(String label, String key, Map<String, String> options) =>
      ReaderMenuChoice(
        title: label,
        value: _settings.text(key),
        options: options,
        onChanged: (value) => _update(key, value),
      );

  Widget _number(String label, String key, int max) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: TextFormField(
      initialValue: '${_settings.integer(key)}',
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: label,
        helperText: '0 dùng mặc định hệ thống, phạm vi 0–$max pixel',
      ),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (text) {
        final value = int.tryParse(text ?? '');
        return value == null || value < 0 || value > max
            ? 'Hãy nhập số nguyên từ 0–$max'
            : null;
      },
      onChanged: (text) {
        final value = int.tryParse(text);
        if (value != null && value >= 0 && value <= max) _update(key, value);
      },
    ),
  );

  Widget _keys(String label, String key) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: TextFormField(
      initialValue: _settings.strings(key).join(', '),
      keyboardType: TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        helperText:
            'Mã phím cách nhau bằng dấu phẩy, để trống dùng phím mặc định',
      ),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (text) =>
          text == null ||
              text.trim().isEmpty ||
              text
                  .split(RegExp(r'[,，\s]+'))
                  .where((value) => value.isNotEmpty)
                  .every((value) => int.tryParse(value) != null)
          ? null
          : 'Hãy nhập mã phím số cách nhau bằng dấu phẩy',
      onChanged: (text) {
        final keys = text
            .split(RegExp(r'[,，\s]+'))
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList();
        if (keys.every((value) => int.tryParse(value) != null)) {
          _update(key, keys);
        }
      },
    ),
  );

  List<Widget> _pageSettings() => [
    if (widget.pageSettings != null) widget.pageSettings!,
    const ReaderSettingsSectionHeader(title: 'Bố cục trang'),
    _choice(
      'Ngang màn hình và chia cột máy tính bảng',
      'doubleHorizontalPage',
      const {
        '0': 'Luôn một trang',
        '1': 'Luôn hai trang',
        '2': 'Hai trang ngang màn hình',
        '3': 'Máy tính bảng hoặc màn hình ngang hai trang',
      },
    ),
    const ReaderSettingsSectionHeader(title: 'Nhấn phím lật trang'),
    _flag('Nhấn giữ phím để lật trang liên tục', 'keyPageOnLongPress'),
    _keys('Mã phím trang trước', 'prevKeyCodes'),
    _keys('Mã phím trang tiếp theo', 'nextKeyCodes'),
    const ReaderSettingsSectionHeader(title: 'Lật trang bằng chạm'),
    _number('Khoảng cách kích hoạt khi vuốt', 'pageTouchSlop', 9999),
    _number('Khoảng cách kích hoạt khi nhấn', 'pageTouchClick', 399),
  ];

  @override
  Widget build(BuildContext context) => ReaderPanelSections(
    children: widget.pageTurningOnly
        ? _pageSettings()
        : [
            ListTile(
              contentPadding: ReaderPanelStyle.rowPadding,
              title: const Text('Thanh công cụ dưới'),
              subtitle: Text(
                'Đã hiển thị ${_settings.bottomTools.length}/8 công cụ',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await showReaderMenuSettingsSheet(
                  context: context,
                  preset: widget.preset,
                  settings: _settings,
                  onChanged: _commit,
                );
              },
            ),
            if (_settings.hiddenShortcuts.isNotEmpty) ...[
              const ReaderSettingsSectionHeader(title: 'Lối tắt công cụ'),
              for (final tool in _settings.hiddenShortcuts)
                ListTile(
                  contentPadding: ReaderPanelStyle.rowPadding,
                  title: Text(tool.label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(tool),
                ),
            ],
            const ReaderSettingsDivider(),
            const ReaderSettingsSectionHeader(title: 'Giao diện'),
            _choice('Hướng màn hình', 'screenOrientation', const {
              '0': 'Theo hệ thống',
              '1': 'Màn hình dọc',
              '2': 'Ngang màn hình',
              '3': 'Theo cảm biến',
              '4': 'Dọc ngược',
              '5': 'Ngang ngược',
            }),
            _choice('Luôn sáng màn hình', 'keep_light', const {
              '0': 'Theo hệ thống',
              '60': '1 phút',
              '300': '5 phút',
              '600': '10 phút',
              '-1': 'Luôn sáng màn hình',
            }),
            _choice('Chủ đề giao diện đọc', 'readThemeMode.v1', const {
              'follow': 'Theo hệ thống',
              'day': 'Ban ngày',
              'night': 'Ban đêm',
            }),
            _flag('Nội dung kéo dài đến thanh trạng thái', 'readBodyToLh'),
            _flag('Tránh tai thỏ và lỗ camera', 'paddingDisplayCutouts'),
            ListTile(
              contentPadding: ReaderPanelStyle.rowPadding,
              title: const Text('Lật trang và vùng chạm'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.pop(context);
                widget.onPageTurning();
              },
            ),
            ..._pageSettings(),
            const ReaderSettingsDivider(),
            const ReaderSettingsSectionHeader(title: 'Tất cả sách'),
            _choice('Nhấn vào ảnh', 'clickImgWay', const {
              '0': 'Hành vi mặc định',
              '1': 'Xem trước ảnh',
              '2': 'Tương thích phiên bản cũ',
              '3': 'Tắt thao tác nhấn',
              '4': 'Nhấn đúp để có hiệu lực',
            }),
          ],
  );
}
