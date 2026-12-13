import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../services/app_theme.dart';
import '../../services/reader_device.dart';
import '../../services/reader_highlight_rules.dart';
import '../../services/reader_preferences.dart';
import 'reader_configurable_tips.dart';
import 'reader_rule_rendering.dart';
import 'settings/reader_settings_widgets.dart';

Future<void> showReaderAdvancedStyleSheet(
  BuildContext context, {
  required ReaderPreferences preferences,
  required ValueChanged<ReaderPreferences> onChanged,
  required Future<ReaderBackgroundImage?> Function() onPickImage,
  required Future<ReaderFont?> Function() onPickFont,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  builder: (_) => _AdvancedStyleSheet(
    preferences: preferences,
    onChanged: onChanged,
    onPickImage: onPickImage,
    onPickFont: onPickFont,
  ),
);

class _AdvancedStyleSheet extends StatefulWidget {
  const _AdvancedStyleSheet({
    required this.preferences,
    required this.onChanged,
    required this.onPickImage,
    required this.onPickFont,
  });
  final ReaderPreferences preferences;
  final ValueChanged<ReaderPreferences> onChanged;
  final Future<ReaderBackgroundImage?> Function() onPickImage;
  final Future<ReaderFont?> Function() onPickFont;
  @override
  State<_AdvancedStyleSheet> createState() => _AdvancedStyleSheetState();
}

class _AdvancedStyleSheetState extends State<_AdvancedStyleSheet> {
  late ReaderPreferences _preferences = widget.preferences;
  final _store = ReaderHighlightRuleStore.instance;
  bool _loading = true;
  String? _loadError;

  ReaderThemePreset get _displayPreset {
    if (einkModeNotifier.value) return ReaderThemePreset.eink;
    if (oledActive()) return ReaderThemePreset.dark;
    return _preferences.themePreset;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      await _store.load();
    } catch (error) {
      _loadError = '$error';
    }
    if (mounted) setState(() => _loading = false);
  }

  void _apply(Map<String, dynamic> changes, {bool tips = false}) {
    setState(() {
      _preferences = _preferences.copyWith(
        style: _preferences.style.update({
          ...changes,
          if (tips) 'tipsConfigured': true,
        }),
      );
      if (tips && changes['headerMode'] == 1) {
        _preferences = _preferences.copyWith(showSystemStatusBar: false);
      }
    });
    widget.onChanged(_preferences);
  }

  void _message(Object value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$value')));
    }
  }

  @override
  Widget build(BuildContext context) => ReaderSettingsSheetFrame(
    preset: _displayPreset,
    title: 'Kiểu đọc nâng cao',
    closeTooltip: 'Đóng kiểu đọc nâng cao',
    scrollKey: const ValueKey('reader-advanced-style-scroll'),
    maxHeightFactor: .88,
    body: SizedBox(
      height: MediaQuery.sizeOf(context).height * .78,
      child: DefaultTabController(
        length: 4,
        child: Column(
          children: [
            const TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: 'Đầu trang'),
                Tab(text: 'Chân trang'),
                Tab(text: 'Gạch chân toàn dòng'),
                Tab(text: 'Quy tắc tô sáng'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _tips(true),
                  _tips(false),
                  _underline(),
                  _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _loadError != null
                      ? _list([
                          Text('Đọc quy tắc tô sáng thất bại: $_loadError'),
                          const SizedBox(height: 12),
                          const Text(
                            'File quy tắc hiện có đã được giữ lại. Hãy sửa file hoặc khôi phục bản sao lưu rồi thử lại.',
                          ),
                          OutlinedButton(
                            onPressed: _load,
                            child: const Text('Thử lại'),
                          ),
                        ])
                      : ListenableBuilder(
                          listenable: _store,
                          builder: (_, _) => _rules(),
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _panelRows(List<Widget> children) => [
    for (final child in children)
      if (child is ListTile ||
          child is SwitchListTile ||
          child is ReaderPanelDropdown<int>)
        child
      else if (child is Divider)
        const ReaderSettingsDivider()
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: child,
        ),
  ];

  Widget _list(List<Widget> children) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
    children: [ReaderPanelSections(children: _panelRows(children))],
  );

  Widget _tips(bool header) {
    final style = _preferences.style;
    final area = header ? 'header' : 'footer';
    final prefix = header ? 'tipHeader' : 'tipFooter';
    final enabled =
        style.integer('${area}Mode', header ? 2 : 0) == (header ? 1 : 0);
    return _list([
      SwitchListTile(
        title: const Text('Đầu trang và chân trang tùy chỉnh'),
        subtitle: const Text(
          'Sau khi đóng sử dụng thông tin đọc đơn giản / chi tiết ban đầu',
        ),
        value: readerHasConfiguredTips(style),
        onChanged: (on) => _apply({'tipsConfigured': on}),
      ),
      SwitchListTile(
        title: Text(
          'Hiển thị thông tin ${header ? 'Đầu trang' : 'Chân trang'}',
        ),
        value: enabled,
        onChanged: (on) => _apply({
          '${area}Mode': header ? (on ? 1 : 2) : (on ? 0 : 1),
        }, tips: true),
      ),
      if (header)
        SwitchListTile(
          title: const Text('Nút quay lại ở đầu trang'),
          value: style.flag('showHeaderBackButton'),
          onChanged: (on) => _apply({'showHeaderBackButton': on}, tips: true),
        ),
      for (final position in ['Left', 'Middle', 'Right'])
        _choice(
          {
            'Left': 'Nội dung bên trái',
            'Middle': 'Nội dung ở giữa',
            'Right': 'Nội dung bên phải',
          }[position]!,
          style.integer(
            '$prefix$position',
            position == 'Left'
                ? (header ? 2 : 1)
                : position == 'Right'
                ? (header ? 3 : 6)
                : 0,
          ),
          readerTipLabels,
          (value) => _assignSlot('$prefix$position', value),
        ),
      const Divider(),
      for (final edge in ['Top', 'Bottom', 'Left', 'Right'])
        _slider(
          {
            'Top': 'Lề trên',
            'Bottom': 'Lề dưới',
            'Left': 'Lề trái',
            'Right': 'Lề phải',
          }[edge]!,
          style.number(
            '${area}Padding$edge',
            edge == 'Left' || edge == 'Right'
                ? 16
                : header
                ? 0
                : 6,
          ),
          0,
          100,
          1,
          (v) => _apply({'${area}Padding$edge': v.round()}, tips: true),
        ),
      SwitchListTile(
        title: const Text('Hiển thị đường phân cách'),
        value: style.flag(
          header ? 'showHeaderLine' : 'showFooterLine',
          !header,
        ),
        onChanged: (on) => _apply({
          header ? 'showHeaderLine' : 'showFooterLine': on,
        }, tips: true),
      ),
      _colorTile(
        'Màu chữ thông tin (dùng chung cho đầu trang và chân trang)',
        style.values['tipColor'],
        (value) => _apply({'tipColor': value ?? 0}, tips: true),
        fallbackLabel: 'Theo nội dung chính',
        sentinelDefaults: true,
      ),
      _colorTile(
        'Màu đường phân cách (dùng chung cho đầu trang và chân trang)',
        style.values['tipDividerColor'],
        (value) => _apply({'tipDividerColor': value ?? -1}, tips: true),
        fallbackLabel: 'Đường phân cách mặc định',
        sentinelDefaults: true,
      ),
      const Divider(),
      ListTile(
        title: Text('Ảnh ${header ? 'Đầu trang' : 'Chân trang'}'),
        subtitle: Text(
          style.text('${area}Image').isEmpty
              ? 'Chưa chọn'
              : style.text('${area}Image').split(RegExp(r'[/\\]')).last,
        ),
        trailing: Wrap(
          children: [
            IconButton(
              tooltip: 'Chọn hình ảnh',
              icon: const Icon(Icons.image_outlined),
              onPressed: () => _pickTipImage(area),
            ),
            IconButton(
              tooltip: 'Gỡ ảnh',
              icon: const Icon(Icons.clear),
              onPressed: style.text('${area}Image').isEmpty
                  ? null
                  : () => _apply({
                      '${area}Image': '',
                      '${area}ImageEnabled': false,
                      '${area}ImageWidth': 0,
                      '${area}ImageHeight': 0,
                    }, tips: true),
            ),
          ],
        ),
      ),
      SwitchListTile(
        title: const Text('Hiển thị ảnh'),
        value: style.flag('${area}ImageEnabled'),
        onChanged: style.text('${area}Image').isEmpty
            ? null
            : (on) => _apply({'${area}ImageEnabled': on}, tips: true),
      ),
      for (final dimension in ['Width', 'Height'])
        ListTile(
          title: Text(
            dimension == 'Width'
                ? 'Chiều rộng gốc của ảnh'
                : 'Chiều cao gốc của ảnh',
          ),
          subtitle: Text('${style.integer('${area}Image$dimension')} px'),
          onTap: () async {
            final value = await _numberDialog(
              context,
              '${dimension == 'Width' ? 'Chiều rộng' : 'Chiều cao'} ảnh',
              style.number('${area}Image$dimension'),
              min: 0,
              max: 32768,
            );
            if (value != null) {
              _apply({'${area}Image$dimension': value.round()}, tips: true);
            }
          },
        ),
    ]);
  }

  void _assignSlot(String key, int value) {
    const defaults = {
      'tipHeaderLeft': 2,
      'tipHeaderMiddle': 0,
      'tipHeaderRight': 3,
      'tipFooterLeft': 1,
      'tipFooterMiddle': 0,
      'tipFooterRight': 6,
    };
    final changes = <String, dynamic>{key: value};
    if (value != 0) {
      for (final entry in defaults.entries) {
        if (entry.key != key &&
            _preferences.style.integer(entry.key, entry.value) == value) {
          changes[entry.key] = 0;
        }
      }
    }
    _apply(changes, tips: true);
  }

  Future<void> _pickTipImage(String area) async {
    try {
      final image = await widget.onPickImage();
      if (image == null || !mounted) return;
      final codec = await ui.instantiateImageCodec(
        await File(image.path).readAsBytes(),
      );
      final frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      if (mounted) {
        _apply({
          '${area}Image': image.path,
          '${area}ImageEnabled': true,
          '${area}ImageWidth': width,
          '${area}ImageHeight': height,
        }, tips: true);
      }
    } catch (error) {
      _message('Không thể đọc ảnh: $error');
    }
  }

  Widget _underline() {
    final style = _preferences.style;
    return _list([
      SwitchListTile(
        title: const Text('Bật gạch chân toàn dòng'),
        value: style.flag('underline'),
        onChanged: (value) => _apply({'underline': value}),
      ),
      _choice('Kiểu nét', style.flag('dottedLine') ? 1 : 0, const {
        0: 'Nét liền',
        1: 'Nét đứt',
      }, (value) => _apply({'dottedLine': value == 1})),
      _colorTile(
        'Màu ban ngày',
        style.values['underlineColor'] ?? '#3E3D3B',
        (value) => _apply({'underlineColor': value ?? '#3E3D3B'}),
      ),
      _colorTile(
        'Màu ban đêm',
        style.values['underlineColorNight'] ?? '#ADADAD',
        (value) => _apply({'underlineColorNight': value ?? '#ADADAD'}),
      ),
      _slider(
        'Độ rộng nét',
        style.number('underlineHeight', 1),
        1,
        20,
        1,
        (value) => _apply({'underlineHeight': value.round()}),
      ),
      _slider(
        'Khoảng cách di chuyển xuống',
        style.number('underlinePadding', 10),
        0,
        20,
        1,
        (value) => _apply({'underlinePadding': value.round()}),
      ),
      SwitchListTile(
        title: const Text('Kéo dài tới chiều rộng cả dòng'),
        value: style.flag('underlineExtend'),
        onChanged: (value) => _apply({'underlineExtend': value}),
      ),
      if (style.flag('dottedLine')) ...[
        _slider(
          'Độ dài nét đứt',
          style.number('dottedBase', 6),
          1,
          20,
          1,
          (value) => _apply({'dottedBase': value}),
        ),
        _slider(
          'Khoảng cách nét đứt',
          style.number('dottedRatio', 6),
          1,
          20,
          1,
          (value) => _apply({'dottedRatio': value}),
        ),
      ],
    ]);
  }

  Widget _rules() {
    final links = _preferences.style.strings('linkedHighlightRuleIds').toSet();
    final linkedOnly = _preferences.style.flag('useLinkedHighlightRules');
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: _store.rules.length + 1,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: index == 0
            ? ReaderPanelSections(
                children: _panelRows([
                  SwitchListTile(
                    title: const Text(
                      'Chỉ dùng các quy tắc liên kết với preset hiện tại',
                    ),
                    subtitle: const Text(
                      'Khi đóng sử dụng tất cả quy tắc đã bật; nội dung quy tắc dùng chung giữa các preset',
                    ),
                    value: linkedOnly,
                    onChanged: (value) =>
                        _apply({'useLinkedHighlightRules': value}),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _editRule(),
                        icon: const Icon(Icons.add),
                        label: const Text('Tạo quy tắc mới'),
                      ),
                      OutlinedButton(
                        onPressed: _importRules,
                        child: const Text('Dán để nhập'),
                      ),
                      OutlinedButton(
                        onPressed: _importFile,
                        child: const Text('Nhập tệp'),
                      ),
                      OutlinedButton(
                        onPressed: _exportRules,
                        child: const Text('Xuất quy tắc'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_store.assetErrors.isNotEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Một số tài nguyên quy tắc tải thất bại',
                            ),
                            const Text(
                              'Phông chữ dùng phông chữ đọc, ảnh nền tạm thời không vẽ, SVG tạm dùng nét liền. Chọn lại tài nguyên hợp lệ rồi lưu, hoặc thử tải lại.',
                            ),
                            for (final error in _store.assetErrors.values)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: SelectableText(error),
                              ),
                            TextButton(
                              onPressed: () async {
                                try {
                                  await _store.retryAssets();
                                } catch (error) {
                                  _message(error);
                                }
                              },
                              child: const Text('Thử tài nguyên lại'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_store.rules.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Chưa có quy tắc. Tạo biểu thức chính quy khớp văn bản, đặt màu, phông chữ, ảnh nền và gạch chân cho văn bản khớp.',
                      ),
                    ),
                ]),
              )
            : _ruleCard(index - 1, links),
      ),
    );
  }

  Widget _ruleCard(int i, Set<String> links) => ReaderPanelCard(
    preset: _displayPreset,
    child: Column(
      children: [
        ListTile(
          title: Text(
            _store.rules[i].name.isEmpty
                ? 'Quy tắc chưa đặt tên'
                : _store.rules[i].name,
          ),
          subtitle: Text(
            _store.rules[i].pattern,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _editRule(_store.rules[i]),
          trailing: Switch(
            value: _store.rules[i].enabled,
            onChanged: (value) =>
                _saveRule(_store.rules[i].copyWith({'enabled': value})),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: CheckboxListTile(
                dense: true,
                title: const Text('Liên kết với preset hiện tại'),
                value: links.contains(_store.rules[i].id),
                onChanged: (value) {
                  final next = {...links};
                  if (value == true) {
                    next.add(_store.rules[i].id);
                  } else {
                    next.remove(_store.rules[i].id);
                  }
                  _apply({'linkedHighlightRuleIds': next.toList()});
                },
              ),
            ),
            IconButton(
              tooltip: 'Di chuyển lên',
              onPressed: i == 0
                  ? null
                  : () => _store.move(_store.rules[i].id, -1),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: 'Di chuyển xuống',
              onPressed: i == _store.rules.length - 1
                  ? null
                  : () => _store.move(_store.rules[i].id, 1),
              icon: const Icon(Icons.arrow_downward),
            ),
            IconButton(
              tooltip: 'Xóa',
              onPressed: () => _deleteRule(_store.rules[i]),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _saveRule(ReaderHighlightRule rule) async {
    try {
      await _store.upsert(rule);
    } catch (error) {
      _message(error);
    }
  }

  Future<void> _editRule([ReaderHighlightRule? rule]) async {
    final preset = _displayPreset;
    final panelStyle = ReaderPanelStyle.of(context, preset);
    final panelTheme = panelStyle.theme(Theme.of(context));
    final saved = await showModalBottomSheet<ReaderHighlightRule>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: panelStyle.background,
      builder: (_) => ReaderSettingsTheme(
        preset: preset,
        child: Theme(
          data: panelTheme,
          child: Material(
            color: panelStyle.background,
            child: _RuleEditor(
              rule:
                  rule ??
                  ReaderHighlightRule({'id': ReaderHighlightRuleStore.newId()}),
              onPickImage: widget.onPickImage,
              onPickFont: widget.onPickFont,
            ),
          ),
        ),
      ),
    );
    if (saved != null) await _saveRule(saved);
  }

  Future<void> _deleteRule(ReaderHighlightRule rule) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Xóa quy tắc tô sáng'),
        content: Text('Xóa “${rule.name.isEmpty ? rule.pattern : rule.name}”?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await _store.delete(rule.id);
        final links = _preferences.style.strings('linkedHighlightRuleIds')
          ..remove(rule.id);
        if (mounted) _apply({'linkedHighlightRuleIds': links});
      } catch (error) {
        _message(error);
      }
    }
  }

  Future<void> _importRules() async {
    final source = await _textDialog(
      context,
      'Nhập JSON quy tắc tô sáng',
      '',
      multiline: true,
    );
    if (source == null) return;
    try {
      final count = await _store.importJson(source);
      _message('Đã nhập $count quy tắc');
    } catch (error) {
      _message('Nhập thất bại: $error');
    }
  }

  Future<void> _importFile() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'JSON',
            extensions: ['json'],
            uniformTypeIdentifiers: ['public.json'],
          ),
        ],
      );
      if (file == null) return;
      if (await file.length() > 4 * 1024 * 1024) {
        throw const FormatException('Tệp quy tắc không được vượt quá 4MB');
      }
      final count = await _store.importJson(await file.readAsString());
      _message('Đã nhập $count quy tắc');
    } catch (error) {
      _message('Nhập tệp thất bại, có thể dùng nhập bằng cách dán: $error');
    }
  }

  Future<void> _exportRules() async {
    final source = _store.exportJson();
    await Clipboard.setData(ClipboardData(text: source));
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Đã sao chép quy tắc'),
        content: Text(
          'Đã sao chép JSON của ${_store.rules.length} quy tắc, có thể dán sang thiết bị khác để nhập.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hoàn thành'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Lưu thành tệp'),
          ),
        ],
      ),
    );
    if (save != true) return;
    try {
      final location = await getSaveLocation(
        suggestedName: 'highlightRule.json',
        acceptedTypeGroups: [
          const XTypeGroup(label: 'JSON', extensions: ['json']),
        ],
      );
      if (location == null) return;
      await XFile.fromData(
        Uint8List.fromList(utf8.encode(source)),
        name: 'highlightRule.json',
        mimeType: 'application/json',
      ).saveTo(location.path);
      _message('Đã xuất quy tắc');
    } catch (error) {
      _message(
        'Nền tảng này không thể lưu tệp riêng, JSON đã được giữ trong bộ nhớ tạm: $error',
      );
    }
  }

  Widget _colorTile(
    String label,
    Object? color,
    ValueChanged<int?> onChanged, {
    String fallbackLabel = 'Theo nội dung chính',
    bool sentinelDefaults = false,
  }) => _readerColorTile(
    context,
    label,
    color,
    onChanged,
    fallbackLabel: fallbackLabel,
    sentinelDefaults: sentinelDefaults,
  );
}

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({
    required this.rule,
    required this.onPickImage,
    required this.onPickFont,
  });
  final ReaderHighlightRule rule;
  final Future<ReaderBackgroundImage?> Function() onPickImage;
  final Future<ReaderFont?> Function() onPickFont;
  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late ReaderHighlightRule _rule = widget.rule;
  bool _night = false;
  String? _error;
  void _change(Map<String, dynamic> changes) => setState(() {
    _rule = _rule.copyWith(changes);
    _error = null;
  });

  void _setNightFollowDay(bool follow) {
    final changes = <String, dynamic>{'nightFollowDay': follow};
    if (!follow) {
      for (final key in ['textColor', 'bgColor', 'underlineColor']) {
        if (_rule.nightColorMode(key) == 2) continue;
        final color =
            _rule.config.values['${key}Night'] ?? _rule.config.values[key];
        changes['${key}Night'] = color;
        changes['${key}NightMode'] = color == null ? 2 : 1;
      }
    }
    _change(changes);
  }

  void _setNightColorMode(String key, int mode) => _change({
    '${key}NightMode': mode,
    if (mode == 1)
      '${key}Night':
          _rule.config.values['${key}Night'] ??
          _rule.config.values[key] ??
          const Color(0xFF333333).toARGB32(),
  });

  @override
  Widget build(BuildContext context) {
    final config = _rule.config;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .92,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 16),
              const Expanded(
                child: Text(
                  'Chỉnh sửa quy tắc làm nổi bật',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(onPressed: _save, child: const Text('Lưu')),
              IconButton(
                tooltip: 'Đóng',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                MediaQuery.viewInsetsOf(context).bottom + 32,
              ),
              children: [
                _textField('Tên quy tắc', 'name'),
                _textField(
                  'Khớp biểu thức chính quy',
                  'pattern',
                  multiline: true,
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                SwitchListTile(
                  title: const Text('Bật quy tắc'),
                  value: _rule.enabled,
                  onChanged: (value) => _change({'enabled': value}),
                ),
                SwitchListTile(
                  title: const Text('Khớp xuyên đoạn'),
                  value: config.flag('matchAcrossParagraphs'),
                  onChanged: (value) =>
                      _change({'matchAcrossParagraphs': value}),
                ),
                _choice(
                  'Phạm vi tác dụng',
                  config.integer('targetScope'),
                  const {
                    0: 'Tiêu đề và nội dung',
                    1: 'Chỉ tiêu đề',
                    2: 'Chỉ nội dung',
                  },
                  (value) => _change({'targetScope': value}),
                ),
                _textField('Chữ kiểm tra', 'sampleText', multiline: true),
                if (config.text('sampleText').isNotEmpty) _sample(),
                const Divider(),
                _choice('Chỉnh sửa phối màu', _night ? 1 : 0, const {
                  0: 'Ban ngày',
                  1: 'Ban đêm',
                }, (value) => setState(() => _night = value == 1)),
                if (_night)
                  SwitchListTile(
                    title: const Text('Phối màu ban đêm theo ban ngày'),
                    value: _rule.followsDayAtNight,
                    onChanged: _setNightFollowDay,
                  ),
                for (final key in [
                  'textColor',
                  'bgColor',
                  'underlineColor',
                ]) ...[
                  if (_night && !_rule.followsDayAtNight)
                    _choice(
                      'Chế độ ${_colorName(key)}',
                      _rule.nightColorMode(key),
                      const {
                        0: 'Theo chế độ ban ngày',
                        1: 'Tùy chỉnh',
                        2: 'Không cài đặt',
                      },
                      (value) => _setNightColorMode(key, value),
                    ),
                  if (!_night ||
                      (!_rule.followsDayAtNight &&
                          _rule.nightColorMode(key) == 1))
                    _readerColorTile(
                      context,
                      _colorName(key),
                      config.values[_night ? '${key}Night' : key],
                      (value) => _change({
                        _night ? '${key}Night' : key: value,
                        if (_night) '${key}NightMode': value == null ? 2 : 1,
                      }),
                    ),
                ],
                const Divider(),
                _choice(
                  'Kiểu gạch chân',
                  config.integer('underlineMode'),
                  const {
                    0: 'Không',
                    1: 'Nét liền',
                    2: 'Nét đứt',
                    3: 'Đường lượn sóng',
                    4: 'Hai dòng',
                    5: 'Đường dẫn SVG',
                  },
                  (value) => _change({'underlineMode': value}),
                ),
                _slider(
                  'Độ rộng gạch chân',
                  config.number('underlineWidth', 1),
                  .1,
                  10,
                  .1,
                  (value) => _change({'underlineWidth': value}),
                ),
                _slider(
                  'Độ lệch gạch chân',
                  config.number('underlineOffset', 2),
                  0,
                  20,
                  .1,
                  (value) => _change({'underlineOffset': value}),
                ),
                if (config.integer('underlineMode') == 5)
                  _textField(
                    'SVG path (rộng 100 đơn vị, y=50 là đường cơ sở)',
                    'underlineSvgPath',
                    multiline: true,
                  ),
                const Divider(),
                ListTile(
                  title: const Text('Hình nền khu vực khớp'),
                  subtitle: Text(
                    config.text('bgImage').isEmpty
                        ? 'Chưa chọn'
                        : config.text('bgImage').split(RegExp(r'[/\\]')).last,
                  ),
                  trailing: Wrap(
                    children: [
                      IconButton(
                        tooltip: 'Chọn hình nền',
                        onPressed: () async {
                          try {
                            final image = await widget.onPickImage();
                            if (image != null && mounted) {
                              _change({'bgImage': image.path});
                            }
                          } catch (error) {
                            _showError(error);
                          }
                        },
                        icon: const Icon(Icons.image_outlined),
                      ),
                      IconButton(
                        tooltip: 'Xóa ảnh nền',
                        onPressed: () => _change({'bgImage': null}),
                        icon: const Icon(Icons.clear),
                      ),
                    ],
                  ),
                ),
                _choice(
                  'Cách lấp đầy ảnh nền',
                  config.integer('bgImageFit'),
                  const {
                    0: 'Lát kín',
                    1: 'Kéo giãn',
                    2: 'Ghi đè',
                    3: 'Nine-slice',
                  },
                  (value) => _change({'bgImageFit': value}),
                ),
                _slider(
                  'Thu phóng ảnh nền',
                  config.number('bgImageScale', 1),
                  .1,
                  5,
                  .1,
                  (value) => _change({'bgImageScale': value}),
                ),
                if (config.integer('bgImageFit') == 3)
                  for (final key in ['npLeft', 'npRight', 'npTop', 'npBottom'])
                    _slider(
                      {
                        'npLeft': 'Biên trái nine-slice',
                        'npRight': 'Biên phải nine-slice',
                        'npTop': 'Biên trên nine-slice',
                        'npBottom': 'Biên dưới nine-slice',
                      }[key]!,
                      config.number(key, .1),
                      0,
                      .5,
                      .01,
                      (value) => _change({key: value}),
                    ),
                const Divider(),
                ListTile(
                  title: const Text('Phông chữ quy tắc'),
                  subtitle: Text(
                    config.text('fontPath').isEmpty
                        ? 'Theo phông chữ đọc'
                        : config.text('fontPath').split(RegExp(r'[/\\]')).last,
                  ),
                  trailing: Wrap(
                    children: [
                      IconButton(
                        tooltip: 'Chọn phông chữ',
                        onPressed: () async {
                          try {
                            final font = await widget.onPickFont();
                            if (font != null && mounted) {
                              _change({'fontPath': font.path});
                            }
                          } catch (error) {
                            _showError(error);
                          }
                        },
                        icon: const Icon(Icons.font_download_outlined),
                      ),
                      IconButton(
                        tooltip: 'Khôi phục phông chữ đọc',
                        onPressed: () => _change({'fontPath': null}),
                        icon: const Icon(Icons.clear),
                      ),
                    ],
                  ),
                ),
                _slider(
                  'Độ đậm chữ',
                  config.number('fontWeight', 400),
                  100,
                  900,
                  100,
                  (value) => _change({'fontWeight': value.round()}),
                ),
                SwitchListTile(
                  title: const Text('Chữ nghiêng'),
                  value: config.flag('isItalic'),
                  onChanged: (value) => _change({'isItalic': value}),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _colorName(String key) => {
    'textColor': 'Màu chữ',
    'bgColor': 'Màu nền',
    'underlineColor': 'Màu gạch chân',
  }[key]!;

  Widget _textField(String label, String key, {bool multiline = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: TextFormField(
          key: ValueKey(key),
          initialValue: _rule.config.text(key),
          minLines: multiline ? 2 : 1,
          maxLines: multiline ? 5 : 1,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
          onChanged: (value) => _change({key: value}),
        ),
      );

  Widget _sample() {
    final source = _rule.config.text('sampleText');
    final error = _rule.validationError;
    if (error != null) {
      return Text(
        error,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    final matches = _rule.expression
        .allMatches(source)
        .where((match) => match.end > match.start)
        .toList();
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final match in matches) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: source.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: source.substring(match.start, match.end),
          style: TextStyle(
            color: _rule.color('textColor', _night) == null
                ? null
                : Color(_rule.color('textColor', _night)!),
            backgroundColor: _rule.color('bgColor', _night) == null
                ? null
                : Color(_rule.color('bgColor', _night)!),
            fontWeight:
                FontWeight.values[(_rule.config.integer('fontWeight', 400) ~/
                            100 -
                        1)
                    .clamp(0, 8)],
            fontStyle: _rule.config.flag('isItalic')
                ? FontStyle.italic
                : FontStyle.normal,
            decoration: _rule.config.integer('underlineMode') == 0
                ? null
                : TextDecoration.underline,
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < source.length) {
      spans.add(TextSpan(text: source.substring(cursor)));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Khớp ${matches.length} chỗ'),
            const SizedBox(height: 8),
            Text.rich(TextSpan(children: spans)),
          ],
        ),
      ),
    );
  }

  void _showError(Object error) {
    if (mounted) setState(() => _error = '$error');
  }

  void _save() {
    final error = _rule.validationError;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, _rule.normalized());
  }
}

Widget _choice(
  String label,
  int value,
  Map<int, String> options,
  ValueChanged<int> onChanged,
) => ReaderPanelDropdown<int>(
  label: label,
  value: options.containsKey(value) ? value : options.keys.first,
  items: options.entries
      .map(
        (entry) => DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      )
      .toList(),
  onChanged: (value) {
    if (value != null) onChanged(value);
  },
);

Widget _slider(
  String label,
  double value,
  double min,
  double max,
  double step,
  ValueChanged<double> onChanged,
) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Row(
      children: [
        Expanded(child: Text(label)),
        Text(value.toStringAsFixed(step < 1 ? (step < .1 ? 2 : 1) : 0)),
      ],
    ),
    Slider(
      value: value.clamp(min, max),
      min: min,
      max: max,
      divisions: ((max - min) / step).round(),
      onChanged: (value) => onChanged((value / step).round() * step),
    ),
  ],
);

Widget _readerColorTile(
  BuildContext context,
  String label,
  Object? raw,
  ValueChanged<int?> onChanged, {
  String fallbackLabel = 'Theo nội dung chính',
  bool sentinelDefaults = false,
}) {
  final color = readerRuleColor(raw, Theme.of(context).colorScheme.onSurface);
  final inherited =
      raw == null || (sentinelDefaults && (raw == 0 || raw == -1));
  return ListTile(
    contentPadding: ReaderPanelStyle.rowPadding,
    title: Text(label),
    subtitle: Text(
      inherited
          ? fallbackLabel
          : '#${color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: Theme.of(context).dividerColor),
            shape: BoxShape.circle,
          ),
        ),
        IconButton(
          tooltip: 'Khôi phục mặc định',
          onPressed: () => onChanged(null),
          icon: const Icon(Icons.restart_alt),
        ),
      ],
    ),
    onTap: () async {
      final text = await _textDialog(
        context,
        '$label · Hệ thập lục phân RGB / ARGB',
        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
        validator: (value) =>
            RegExp(r'^#?(?:[a-fA-F0-9]{6}|[a-fA-F0-9]{8})$')
                .hasMatch(value.trim())
            ? null
            : 'Hãy nhập giá trị màu RGB 6 ký tự hoặc ARGB 8 ký tự',
      );
      if (text != null) {
        onChanged(readerRuleColor(text.trim(), color).toARGB32());
      }
    },
  );
}

Future<String?> _textDialog(
  BuildContext context,
  String title,
  String value, {
  bool multiline = false,
  String? Function(String)? validator,
}) async {
  final controller = TextEditingController(text: value);
  String? error;
  try {
    return await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 480,
            child: TextField(
              controller: controller,
              autofocus: true,
              minLines: multiline ? 6 : 1,
              maxLines: multiline ? 12 : 1,
              decoration: InputDecoration(errorText: error),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Hủy'),
            ),
            TextButton(
              onPressed: () {
                error = validator?.call(controller.text);
                if (error == null) {
                  Navigator.pop(context, controller.text);
                } else {
                  setState(() {});
                }
              },
              child: const Text('Xác nhận'),
            ),
          ],
        ),
      ),
    );
  } finally {
    controller.dispose();
  }
}

Future<double?> _numberDialog(
  BuildContext context,
  String title,
  double value, {
  required double min,
  required double max,
}) async {
  final source = await _textDialog(
    context,
    title,
    value.round().toString(),
    validator: (source) {
      final number = double.tryParse(source);
      return number == null || !number.isFinite || number < min || number > max
          ? 'Hãy nhập giá trị từ $min đến $max'
          : null;
    },
  );
  return source == null ? null : double.parse(source);
}
