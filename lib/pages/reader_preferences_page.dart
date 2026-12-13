import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/linux_platform.dart' show isLinuxDesktop;
import '../services/reader_device.dart';
import '../services/reader_preferences.dart';
import '../services/reader_style_store.dart';
import '../widgets/home/home_design.dart';
import '../widgets/reader/reader_tap_zone_sheet.dart';
import '../widgets/reader/reader_theme.dart';
import '../widgets/reader/reader_value_slider.dart';
import '../widgets/reader/settings/reader_font_picker_sheet.dart';
import '../widgets/reader/settings/reader_settings_widgets.dart';
import '../widgets/reader/settings/reader_text_color_picker.dart';
import '../widgets/reader/settings/reader_turn_preview.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/wenku/wenku_ui.dart';

class ReaderPreferencesPage extends StatefulWidget {
  const ReaderPreferencesPage({super.key});

  @override
  State<ReaderPreferencesPage> createState() => _ReaderPreferencesPageState();
}

class _ReaderPreferencesPageState extends State<ReaderPreferencesPage>
    with WidgetsBindingObserver {
  ReaderPreferences _value = const ReaderPreferences();
  final ReaderDevice _device = ReaderDevice();
  final _brightnessListenable = ValueNotifier<ReaderDeviceStatus?>(null);
  bool _deviceAvailable = false;
  StreamSubscription<ReaderDeviceStatus>? _deviceSubscription;
  int _deviceGeneration = 0;
  bool _appActive = true;
  Timer? _saveTimer;
  bool _loading = true;
  bool _loadFailed = false;
  bool _dirty = false;
  bool _saveFailed = false;
  String? _fontFamily;
  int _fontGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      var value = await ReaderPreferences.load();
      try {
        value = await ReaderStyleStore.instance.resolveActivePreset(value);
      } catch (_) {
        // Preset store relies on path_provider; keep SharedPreferences fallback.
      }
      String? fontFamily;
      if (value.fontPath.isNotEmpty) {
        try {
          fontFamily = await ReaderFonts.load(value.fontPath);
        } catch (_) {
          // A missing or stale imported font must not block the settings page.
          // The preview falls back to the app font until another font is picked.
        }
      }
      if (!mounted) return;
      setState(() {
        _value = value;
        _fontFamily = fontFamily;
        _loadFailed = false;
      });
      await _startDevice();
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startDevice() async {
    if (!_appActive) return;
    final generation = ++_deviceGeneration;
    final status = await _device.start(
      followSystem: _value.followSystemBrightness,
      brightness: _value.brightness,
    );
    if (!mounted || !_appActive || generation != _deviceGeneration) return;
    setState(() => _deviceAvailable = status != null && !isLinuxDesktop);
    _brightnessListenable.value = status;
    if (status != null) {
      _deviceSubscription ??= _device.changes.listen((status) {
        if (mounted && _appActive) _brightnessListenable.value = status;
      }, onError: (Object _) {});
    }
    await _device.keepScreenOn(_value.keepScreenOn);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (_appActive) {
      if (!_loading && !_loadFailed) unawaited(_startDevice());
    } else {
      ++_deviceGeneration;
      unawaited(_save());
      unawaited(_device.keepScreenOn(false));
      unawaited(_device.suspend());
    }
  }

  void _apply(ReaderPreferences Function(ReaderPreferences) change) {
    if (!mounted || _loading || _loadFailed) return;
    final previous = _value;
    final next = change(_value).normalized();
    setState(() => _value = next);
    _dirty = true;
    _saveFailed = false;
    if (previous.brightness != next.brightness ||
        previous.followSystemBrightness != next.followSystemBrightness) {
      unawaited(
        _device
            .setBrightness(
              followSystem: next.followSystemBrightness,
              brightness: next.brightness,
            )
            .then((applied) {
              if (!applied && mounted && !isLinuxDesktop) {
                _showMessage(
                  'Tạm thời không thể điều chỉnh độ sáng, vui lòng vào lại trang này',
                );
              }
            }),
      );
    }
    if (previous.keepScreenOn != next.keepScreenOn) {
      unawaited(_device.keepScreenOn(next.keepScreenOn));
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 220), _save);
  }

  Future<void> _save() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty) return;
    final snapshot = _value;
    _dirty = false;
    try {
      await snapshot.save();
      try {
        await ReaderStyleStore.instance.updateActivePreset(snapshot);
      } catch (_) {
        // Preset store may be unavailable in headless tests.
      }
    } catch (_) {
      _dirty = true;
      if (mounted && !_saveFailed) {
        _saveFailed = true;
        _showMessage('Lưu cài đặt đọc thất bại, vui lòng sửa lại sau');
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickFont() async {
    final selection = await showReaderFontPicker(
      context: context,
      preset: _value.themePreset,
      currentPath: _value.fontPath,
      currentName: _value.fontName,
      onPickFont: _device.pickFont,
      currentBuiltinSerif: _value.builtinSerifFont,
    );
    if (selection == null || !mounted) return;
    final generation = ++_fontGeneration;
    if (selection.builtinSerif) {
      setState(() => _fontFamily = null);
      _apply(
        (value) =>
            value.copyWith(fontPath: '', fontName: '', builtinSerifFont: true),
      );
      return;
    }
    if (selection.path.isNotEmpty) {
      try {
        final family = await ReaderFonts.load(selection.path);
        if (!mounted || generation != _fontGeneration) return;
        setState(() => _fontFamily = family);
      } on ReaderFontLimitException {
        _showMessage(
          'Đã nhập quá nhiều phông chữ, khởi động lại ứng dụng rồi có thể tiếp tục đổi phông chữ',
        );
        return;
      } catch (_) {
        _showMessage(
          'Không thể đọc phông chữ, vui lòng chọn tệp TTF, OTF hoặc TTC hợp lệ',
        );
        return;
      }
    } else {
      setState(() => _fontFamily = null);
    }
    _apply(
      (value) => value.copyWith(
        fontPath: selection.path,
        fontName: selection.name,
        builtinSerifFont: false,
      ),
    );
  }

  Future<void> _editTapZones() async {
    final zones = await showReaderTapZoneEditor(
      context: context,
      initialZones: _value.tapZones,
      preset: _value.themePreset,
    );
    if (zones != null && mounted) {
      _apply((value) => value.copyWith(tapZones: zones));
    }
  }

  Future<void> _editCustomBackground() async {
    if (_backgroundLocked) return;
    var hex = _paperHex;
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Màu giấy tùy chỉnh'),
        scrollable: true,
        content: Form(
          key: formKey,
          child: TextFormField(
            initialValue: hex,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
              LengthLimitingTextInputFormatter(7),
            ],
            onChanged: (value) => hex = value,
            validator: (value) =>
                RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(value ?? '')
                ? null
                : 'Hãy nhập giá trị màu 6 ký tự, ví dụ #F3E4C2',
            decoration: const InputDecoration(
              labelText: 'HEX',
              hintText: '#F3E4C2',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() != true) return;
              final raw = hex.replaceFirst('#', '');
              Navigator.pop(context, int.parse('FF$raw', radix: 16));
            },
            child: const Text('Sử dụng'),
          ),
        ],
      ),
    );
    if (result != null && mounted) {
      _apply(
        (preferences) => preferences.copyWith(
          customBackgroundColor: result,
          themePreset: Color(result).computeLuminance() <= 0.179
              ? ReaderThemePreset.dark
              : ReaderThemePreset.light,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ++_fontGeneration;
    ++_deviceGeneration;
    _saveTimer?.cancel();
    unawaited(_save());
    unawaited(_deviceSubscription?.cancel());
    unawaited(_device.keepScreenOn(false));
    unawaited(_device.close());
    _brightnessListenable.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppFeaturePage(
      title: 'Trình đọc truyện',
      code: 'READING / APPEARANCE',
      child: ReaderSettingsTheme(
        preset: _settingsPreset,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Đọc cài đặt đọc thất bại'),
                    TextButton(
                      onPressed: () {
                        setState(() => _loading = true);
                        unawaited(_load());
                      },
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              )
            : _buildPage(context),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          key: const PageStorageKey('reader-preferences-page'),
          padding: featurePadding(context),
          children: [
            _card([
              _heading(
                'Giao diện đọc',
                'Màu giấy, lật trang và phông chữ',
                icon: LucideIcons.book_open,
              ),
              _themeChoices(),
              _readingPreview(),
              if (_backgroundLocked)
                const ReaderSettingsSectionHeader(
                  title: 'Chế độ hiển thị toàn cục đã tiếp quản màu giấy đọc',
                ),
              if (_value.customBackgroundColor != null)
                _navRow(
                  label: 'Khôi phục màu giấy preset',
                  onTap: () => _apply(
                    (value) => value.copyWith(clearCustomBackground: true),
                  ),
                ),
              _choiceRow(
                label: 'Cách đọc',
                choices: [
                  _Choice(
                    'Cuộn lên xuống',
                    _value.pageMode == ReaderPageMode.scroll,
                  ),
                  _Choice(
                    'Lật trang trái phải',
                    _value.pageMode == ReaderPageMode.paged,
                  ),
                ],
                onSelected: (index) => _apply(
                  (value) => value.copyWith(
                    pageMode: index == 0
                        ? ReaderPageMode.scroll
                        : ReaderPageMode.paged,
                  ),
                ),
              ),
              _navRow(
                label: 'Màu giấy tùy chỉnh',
                value: _paperHex,
                leading: _paperSwatch,
                enabled: !_backgroundLocked,
                onTap: _editCustomBackground,
              ),
              ReaderTextColorRow(
                value: _value,
                modeSuffix: _settingsPreset.isEink
                    ? 'EInk'
                    : _settingsPreset.isDark
                    ? 'Night'
                    : '',
                previewBackground: _backgroundLocked
                    ? _settingsPreset.backgroundColor
                    : null,
                compact: true,
                onChanged: (next) => _apply((_) => next),
              ),
              if (_value.pageMode == ReaderPageMode.paged)
                _choiceRow(
                  label: 'Hiệu ứng lật trang',
                  choices: [
                    for (final style in const [
                      ReaderPageTurnStyle.slide,
                      ReaderPageTurnStyle.cover,
                      ReaderPageTurnStyle.curl,
                      ReaderPageTurnStyle.none,
                      ...ReaderPageTurnStyle.shaderStyles,
                    ])
                      _Choice(style.label, _value.pageTurnStyle == style),
                  ],
                  onSelected: (index) => _apply(
                    (value) => value.copyWith(
                      pageTurnStyle: const [
                        ReaderPageTurnStyle.slide,
                        ReaderPageTurnStyle.cover,
                        ReaderPageTurnStyle.curl,
                        ReaderPageTurnStyle.none,
                        ...ReaderPageTurnStyle.shaderStyles,
                      ][index],
                      instantSwipeTurn: false,
                    ),
                  ),
                ),
              if (_value.pageMode == ReaderPageMode.paged)
                ReaderTurnPreview(
                  value: _value,
                  eink: _settingsPreset.isEink,
                  backgroundColor: _backgroundLocked
                      ? _settingsPreset.backgroundColor
                      : null,
                  textColor: _backgroundLocked
                      ? _value
                            .copyWith(themePreset: _settingsPreset)
                            .effectiveTextColor
                      : null,
                  fontFamily: _fontFamily,
                ),
              if (_value.pageMode == ReaderPageMode.paged)
                _choiceRow(
                  label: 'Chế độ hai trang',
                  choices: [
                    for (final mode in const {
                      0: 'Một trang',
                      1: 'Hai trang',
                      2: 'Hai trang ngang màn hình',
                      3: 'Máy tính bảng hoặc màn hình ngang',
                    }.entries)
                      _Choice(
                        mode.value,
                        _value.style.integer(
                              'doubleHorizontalPage',
                              _value.columnMode == ReaderColumnMode.single
                                  ? 0
                                  : _value.columnMode == ReaderColumnMode.dual
                                  ? 1
                                  : 3,
                            ) ==
                            mode.key,
                      ),
                  ],
                  onSelected: (index) => _apply(
                    (p) => p.copyWith(
                      style: p.style.update({'doubleHorizontalPage': index}),
                    ),
                  ),
                ),
              _navRow(label: 'Phông chữ', value: _fontLabel, onTap: _pickFont),
              _switchRow(
                'Thụt lề đầu đoạn',
                _value.firstLineIndent,
                (enabled) =>
                    _apply((value) => value.copyWith(firstLineIndent: enabled)),
              ),
              _switchRow(
                'Căn đều hai bên',
                _value.justifyText,
                (enabled) =>
                    _apply((value) => value.copyWith(justifyText: enabled)),
              ),
              if (_value.pageMode == ReaderPageMode.scroll)
                _choiceRow(
                  label: 'Cuộn qua chương',
                  choices: [
                    _Choice(
                      'Ghép bằng đường phân cách',
                      _value.scrollChapterMode ==
                          ReaderScrollChapterMode.joined,
                    ),
                    _Choice(
                      'Chuyển trực tiếp',
                      _value.scrollChapterMode ==
                          ReaderScrollChapterMode.replace,
                    ),
                  ],
                  onSelected: (index) => _apply(
                    (value) => value.copyWith(
                      scrollChapterMode: index == 0
                          ? ReaderScrollChapterMode.joined
                          : ReaderScrollChapterMode.replace,
                    ),
                  ),
                ),
              _switchRow(
                'Đọc liên tục',
                _value.continuousReading,
                (enabled) => _apply(
                  (value) => value.copyWith(continuousReading: enabled),
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _card([
              _heading(
                'Hiển thị trên máy này',
                'Chỉ lưu trên thiết bị này',
                icon: LucideIcons.smartphone,
              ),
              ValueListenableBuilder<ReaderDeviceStatus?>(
                valueListenable: _brightnessListenable,
                builder: (context, status, _) => Column(
                  children: [
                    _sliderRow(
                      label: 'Độ sáng đọc',
                      value: _value.followSystemBrightness
                          ? status?.systemBrightness ?? _value.brightness
                          : _value.brightness,
                      min: 0.02,
                      max: 1,
                      divisions: 49,
                      format: (value) => '${(value * 100).round()}%',
                      onChanged: _deviceAvailable
                          ? (value) => _apply(
                              (preferences) => preferences.copyWith(
                                brightness: value,
                                followSystemBrightness: false,
                              ),
                            )
                          : null,
                    ),
                    if (!_loading && !_deviceAvailable)
                      const ReaderSettingsRow(
                        label: 'Độ sáng thiết bị',
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            'Nền tảng hiện tại không khả dụng',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              _switchRow(
                'Theo độ sáng hệ thống',
                _value.followSystemBrightness,
                _deviceAvailable
                    ? (enabled) => _apply(
                        (value) =>
                            value.copyWith(followSystemBrightness: enabled),
                      )
                    : null,
              ),
              _switchRow(
                'Giữ màn hình luôn sáng khi đọc',
                _value.keepScreenOn,
                (enabled) =>
                    _apply((value) => value.copyWith(keepScreenOn: enabled)),
              ),
              _switchRow(
                'Thanh trạng thái hệ thống',
                _value.showSystemStatusBar,
                (enabled) => _apply(
                  (value) => value.copyWith(showSystemStatusBar: enabled),
                ),
              ),
              _switchRow(
                'Thanh điều hướng dưới',
                _value.showSystemNavigationBar,
                (enabled) => _apply(
                  (value) => value.copyWith(showSystemNavigationBar: enabled),
                ),
              ),
            ]),
            const SizedBox(height: 14),
            _card([
              _heading(
                'Bố cục và thao tác',
                'Cỡ chữ, khoảng cách và cử chỉ lật trang',
                icon: LucideIcons.sliders_horizontal,
              ),
              _sliderRow(
                label: 'Cỡ chữ',
                // 官方滑条走档位表下标（每格一档），存盘仍是字号本身。
                value: ReaderPreferences.fontSizeIndex(_value.fontSize)
                    .toDouble(),
                min: 0,
                max: (ReaderPreferences.fontSizes.length - 1).toDouble(),
                divisions: ReaderPreferences.fontSizes.length - 1,
                format: (value) =>
                    '${ReaderPreferences.fontSizeAt(value.round()).round()}',
                onChanged: (value) => _apply(
                  (preferences) => preferences.copyWith(
                    fontSize: ReaderPreferences.fontSizeAt(value.round()),
                  ),
                ),
              ),
              _choiceRow(
                label: 'Độ đậm chữ',
                choices: [
                  for (final entry in const {
                    100: '100',
                    200: '200',
                    300: '300',
                    400: '400',
                    500: '500',
                    600: '600',
                    700: '700',
                    800: '800',
                    900: '900',
                  }.entries)
                    _Choice(entry.value, _value.fontWeight == entry.key),
                ],
                onSelected: (index) => _apply(
                  (value) => value.copyWith(fontWeight: (index + 1) * 100),
                ),
              ),
              _sliderRow(
                label: 'Khoảng cách dòng',
                value: _value.lineHeight - 1,
                min: -1,
                max: 1,
                divisions: 20,
                format: (value) => value.toStringAsFixed(1),
                onChanged: (value) => _apply(
                  (preferences) => preferences.copyWith(lineHeight: value + 1),
                ),
              ),
              _sliderRow(
                label: 'Khoảng cách đoạn',
                value: _value.paragraphSpacing / 10,
                min: 0,
                max: 2,
                divisions: 20,
                format: (value) => 'Chiều cao chữ ${value.toStringAsFixed(1)}',
                onChanged: (value) => _apply(
                  (preferences) =>
                      preferences.copyWith(paragraphSpacing: value * 10),
                ),
              ),
              _sliderRow(
                label: 'Khoảng cách chữ',
                value: _value.letterSpacing,
                min: -0.5,
                max: .5,
                divisions: 100,
                format: (value) => '${value.toStringAsFixed(2)} em',
                onChanged: (value) => _apply(
                  (preferences) => preferences.copyWith(letterSpacing: value),
                ),
              ),
              for (final entry in const {
                'paddingLeft': 'Lề trái',
                'paddingRight': 'Lề phải',
                'paddingTop': 'Lề trên',
                'paddingBottom': 'Lề dưới',
              }.entries)
                _sliderRow(
                  label: entry.value,
                  value: switch (entry.key) {
                    'paddingLeft' => _value.paddingLeft,
                    'paddingRight' => _value.paddingRight,
                    'paddingTop' => _value.paddingTop,
                    _ => _value.paddingBottom,
                  },
                  min: 0,
                  max: entry.key == 'paddingTop' ? 200 : 100,
                  divisions: entry.key == 'paddingTop' ? 200 : 100,
                  format: (n) => n.round().toString(),
                  onChanged: (n) => _apply(
                    (p) => p.copyWith(style: p.style.update({entry.key: n})),
                  ),
                ),
              _stepperRow(
                label: 'Cỡ chữ tiêu đề',
                value: (_value.titleSize - _value.fontSize).round(),
                min: 0,
                max: 20,
                onChanged: (value) => _apply(
                  (preferences) => preferences.copyWith(
                    titleSize: preferences.fontSize + value,
                  ),
                ),
              ),
              _choiceRow(
                label: 'Căn chỉnh tên chương',
                choices: [
                  _Choice(
                    'Căn trái',
                    _value.titleAlignment == ReaderTitleAlignment.start,
                  ),
                  _Choice(
                    'Căn giữa',
                    _value.titleAlignment == ReaderTitleAlignment.center,
                  ),
                  _Choice(
                    'Ẩn',
                    _value.titleAlignment == ReaderTitleAlignment.hidden,
                  ),
                ],
                onSelected: (index) => _apply(
                  (value) => value.copyWith(
                    titleAlignment: ReaderTitleAlignment.values[index],
                  ),
                ),
              ),
              _switchRow(
                'Lật trang bằng phím âm lượng',
                _value.volumeKeyTurn,
                (enabled) =>
                    _apply((value) => value.copyWith(volumeKeyTurn: enabled)),
              ),
              _choiceRow(
                label: 'Thông tin đọc',
                choices: [
                  _Choice(
                    'Ẩn',
                    _value.readingInfoMode == ReaderInfoMode.hidden,
                  ),
                  _Choice(
                    'Tối giản',
                    _value.readingInfoMode == ReaderInfoMode.compact,
                  ),
                  _Choice(
                    'Chi tiết',
                    _value.readingInfoMode == ReaderInfoMode.detailed,
                  ),
                ],
                onSelected: (index) => _apply(
                  (value) => value.copyWith(
                    readingInfoMode: ReaderInfoMode.values[index],
                  ),
                ),
              ),
              _switchRow(
                'Hiển thị bình luận đoạn',
                _value.showParagraphBubbles,
                (enabled) => _apply(
                  (value) => value.copyWith(showParagraphBubbles: enabled),
                ),
              ),
              _stepperRow(
                label: 'Số lượng tải trước bình luận đoạn',
                value: _value.paragraphCommentCount,
                min: 1,
                max: 50,
                suffix: ' mục',
                onChanged: (count) => _apply(
                  (value) => value.copyWith(paragraphCommentCount: count),
                ),
              ),
              _stepperRow(
                label: 'Số mục mở rộng mỗi lần trả lời',
                value: _value.commentReplyBatchCount,
                min: 1,
                max: 50,
                suffix: ' mục',
                onChanged: (count) => _apply(
                  (value) => value.copyWith(commentReplyBatchCount: count),
                ),
              ),
              _navRow(label: 'Vùng nhấn', onTap: _editTapZones),
            ]),
          ],
        ),
      ),
    );
  }

  String get _fontLabel {
    if (_value.builtinSerifFont) return 'Songti';
    if (_value.fontName.isNotEmpty) return _value.fontName;
    return 'Phông chữ hệ thống';
  }

  String get _paperHex {
    final color = _backgroundLocked
        ? _selectedPreset.backgroundColor.toARGB32()
        : _value.customBackgroundColor ??
              _value.themePreset.backgroundColor.toARGB32();
    return '#${color.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
  }

  Widget get _paperSwatch => Container(
    width: 20,
    height: 20,
    decoration: BoxDecoration(
      color: _backgroundLocked
          ? _selectedPreset.backgroundColor
          : _value.effectiveBackgroundColor,
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: _settingsPreset.borderColor),
    ),
  );

  ReaderThemePreset get _settingsPreset {
    final palette = HomePalette.of(context);
    if (palette.eink) return ReaderThemePreset.eink;
    return palette.dark ? ReaderThemePreset.dark : ReaderThemePreset.light;
  }

  bool get _backgroundLocked {
    final palette = HomePalette.of(context);
    return palette.eink || (palette.dark && palette.oled);
  }

  ReaderThemePreset get _selectedPreset =>
      _backgroundLocked ? _settingsPreset : _value.themePreset;

  Widget _card(List<Widget> children) => SurfacePanel(
    ink: true,
    padding: const EdgeInsets.symmetric(vertical: 6),
    radius: 16,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _heading(String title, String subtitle, {required IconData icon}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Row(
          children: [
            Icon(icon, size: 19, color: _settingsPreset.accentColor),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _themeChoices() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
    child: LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
        final columns = (6 / scale).floor().clamp(2, 6);
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final preset in ReaderThemePreset.values)
              Semantics(
                button: !_backgroundLocked,
                enabled: !_backgroundLocked,
                selected:
                    (_backgroundLocked ||
                        _value.customBackgroundColor == null) &&
                    _selectedPreset == preset,
                label: 'Nền đọc ${preset.label}',
                child: InkWell(
                  onTap: _backgroundLocked
                      ? null
                      : () => _apply((value) {
                          final suffix = preset.isEink
                              ? 'EInk'
                              : preset.isDark
                              ? 'Night'
                              : '';
                          return value.copyWith(
                            themePreset: preset,
                            clearCustomBackground: true,
                            useCustomImage: false,
                            style: value.style
                                .remove(['textColor$suffix'])
                                .update({
                                  'bgType$suffix': 0,
                                  'bgStr$suffix': formatReaderHexColor(
                                    preset.backgroundColor,
                                  ),
                                  'textAccentColor$suffix':
                                      formatReaderHexColor(preset.accentColor),
                                }),
                          );
                        }),
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: width,
                    height: 44,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: preset.backgroundColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color:
                              (_backgroundLocked ||
                                      _value.customBackgroundColor == null) &&
                                  _selectedPreset == preset
                              ? preset.accentColor
                              : preset.borderColor,
                          width:
                              (_backgroundLocked ||
                                      _value.customBackgroundColor == null) &&
                                  _selectedPreset == preset
                              ? 1.5
                              : 0.8,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          preset.label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: preset.textColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _readingPreview() {
    final preset = _backgroundLocked ? _settingsPreset : _value.themePreset;
    final background = _backgroundLocked
        ? preset.backgroundColor
        : _value.effectiveBackgroundColor;
    final text = _backgroundLocked
        ? _value.copyWith(themePreset: preset).effectiveTextColor
        : _value.effectiveTextColor;
    final fontFamily = _value.builtinSerifFont ? 'Home Serif' : _fontFamily;
    final fontName = _value.builtinSerifFont
        ? 'Songti'
        : _value.fontName.isNotEmpty
        ? _value.fontName
        : 'Phông chữ hệ thống';
    final titleAlign = _value.titleAlignment == ReaderTitleAlignment.center
        ? TextAlign.center
        : TextAlign.start;
    final bodyAlign = _value.justifyText ? TextAlign.justify : TextAlign.start;
    final indent = '　' * _value.paragraphIndentCount;
    final fontWeight = FontWeight.values[_value.fontWeight ~/ 100 - 1];
    final backgroundName =
        _value.customBackgroundColor != null &&
            !_backgroundLocked &&
            !preset.isEink &&
            !preset.isOled
        ? 'Nền tùy chỉnh'
        : 'Nền ${preset.label}';
    final semantics = [
      'Xem trước hiệu ứng đọc',
      backgroundName,
      fontName,
      'Cỡ chữ ${_value.fontSize.round()}',
      _value.firstLineIndent ? 'Thụt lề đầu đoạn' : 'Không thụt đầu đoạn',
      _value.justifyText ? 'Căn đều hai bên' : 'Căn trái',
    ].join('，');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Semantics(
        container: true,
        label: semantics,
        child: ExcludeSemantics(
          child: Container(
            key: const ValueKey('reader-preview-paper'),
            constraints: const BoxConstraints(minHeight: 132),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: text.withValues(alpha: 0.14)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Xem trước hiệu ứng',
                        style: TextStyle(
                          color: text.withValues(alpha: 0.64),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    Icon(
                      LucideIcons.eye,
                      size: 13,
                      color: text.withValues(alpha: 0.5),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_value.titleAlignment != ReaderTitleAlignment.hidden)
                  Text(
                    'Chương một Gió đến từ giữa trang giấy',
                    key: const ValueKey('reader-preview-title'),
                    textAlign: titleAlign,
                    style: TextStyle(
                      color: text,
                      fontFamily: fontFamily,
                      fontSize: _value.titleSize,
                      fontWeight:
                          FontWeight.values[((_value.style.integer(
                                                'titleBold',
                                                400,
                                              ) ==
                                              0
                                          ? 400
                                          : _value.style.integer(
                                              'titleBold',
                                              400,
                                            )) ~/
                                      100 -
                                  1)
                              .clamp(0, 8)],
                      height:
                          _value.style.number('titleLineSpacingExtra', 12) / 10,
                      letterSpacing: _value.letterSpacing * _value.titleSize,
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  '$indent Mưa núi vừa tạnh, ánh sáng ngoài cửa sổ rơi trên trang sách.',
                  key: const ValueKey('reader-preview-body'),
                  textAlign: bodyAlign,
                  style: TextStyle(
                    color: text,
                    fontFamily: fontFamily,
                    fontSize: _value.fontSize,
                    fontWeight: fontWeight,
                    height: _value.lineHeight,
                    letterSpacing: _value.letterSpacing * _value.fontSize,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _choiceRow({
    required String label,
    required List<_Choice> choices,
    required ValueChanged<int> onSelected,
  }) => ReaderSettingsRow(
    label: label,
    child: ReaderSettingsChipRow(
      children: [
        for (var index = 0; index < choices.length; index++)
          ReaderSettingsChip(
            key: ValueKey('reader-pref-${label.hashCode}-$index'),
            label: choices[index].label,
            selected: choices[index].selected,
            onTap: () => onSelected(index),
          ),
      ],
    ),
  );

  Widget _switchRow(String label, bool value, ValueChanged<bool>? onChanged) =>
      onChanged == null
      ? ReaderSettingsRow(
          label: label,
          child: const Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Nền tảng hiện tại không khả dụng',
              style: TextStyle(fontSize: 12),
            ),
          ),
        )
      : ReaderSettingsSwitchRow(
          key: ValueKey('reader-pref-switch-${label.hashCode}'),
          label: label,
          value: value,
          onChanged: onChanged,
        );

  Widget _sliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String Function(double) format,
    required ValueChanged<double>? onChanged,
  }) => ReaderSettingsRow(
    label: label,
    child: ReaderValueSlider(
      sliderKey: ValueKey('reader-pref-slider-${label.hashCode}'),
      label: label,
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      format: format,
      onCommitted: onChanged,
      inline: true,
      leading: const SizedBox.shrink(),
      preset: _settingsPreset,
    ),
  );

  Widget _stepperRow({
    required String label,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
    String suffix = '',
  }) => ReaderSettingsRow(
    label: label,
    child: ReaderSettingsStepper(
      value: '$value$suffix',
      decreaseTooltip: 'Giảm $label',
      increaseTooltip: 'Tăng $label',
      onDecrease: value > min ? () => onChanged(value - 1) : null,
      onIncrease: value < max ? () => onChanged(value + 1) : null,
    ),
  );

  Widget _navRow({
    required String label,
    String? value,
    required VoidCallback onTap,
    Widget? leading,
    bool enabled = true,
  }) => InkWell(
    onTap: enabled ? onTap : null,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 10)],
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: enabled ? null : Theme.of(context).disabledColor,
              ),
            ),
          ),
          if (value != null) ...[
            Flexible(
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Icon(
            LucideIcons.chevron_right,
            size: 18,
            color: enabled ? null : Theme.of(context).disabledColor,
          ),
        ],
      ),
    ),
  );
}

class _Choice {
  const _Choice(this.label, this.selected);

  final String label;
  final bool selected;
}
