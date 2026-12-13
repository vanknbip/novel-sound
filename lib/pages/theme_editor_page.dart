import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/app_style_tokens.dart';
import '../services/app_theme.dart';
import '../services/app_theme_style.dart';
import '../services/theme_package.dart';
import '../services/theme_package_files.dart';
import '../widgets/shelf/shelf_cover_image.dart' show applyThemeCoverStyle;
import '../widgets/theme_backdrop.dart';
import '../widgets/theme_package_dock.dart';

class ThemeEditorPage extends StatefulWidget {
  const ThemeEditorPage({
    super.key,
    required this.store,
    required this.baseStyle,
    this.package,
  });

  final AppThemeStyleStore store;
  final AppThemeStyle baseStyle;
  final ThemePackage? package;

  @override
  State<ThemeEditorPage> createState() => _ThemeEditorPageState();
}

class _ThemeEditorPageState extends State<ThemeEditorPage> {
  late ThemePackage _draft;
  late ThemePresentation _presentation;
  late ThemeSeedSpec _seed;
  late final TextEditingController _name;
  late final TextEditingController _author;
  late final TextEditingController _version;
  late final TextEditingController _description;
  final _scrollController = ScrollController();
  final _form = GlobalKey<FormState>();
  Brightness _brightness = Brightness.light;
  bool _dirty = false;
  bool _saving = false;
  bool _saved = false;
  bool _picking = false;
  bool _showBackToPreview = false;
  bool _colorsExpanded = true;
  bool _backgroundExpanded = false;
  bool _dockExpanded = false;
  bool _otherExpanded = false;
  bool _metadataExpanded = false;
  String _containerSlot = 'detail';
  final _files = ThemePackageFiles();
  final _imagePaths = <String>{};

  Iterable<String?> _paths(ThemePackage theme) =>
      theme.presentation(Brightness.light).allAssetPaths;

  @override
  void initState() {
    super.initState();
    _draft =
        widget.package ??
        ThemePackage(
          id: 'custom.${DateTime.now().microsecondsSinceEpoch}',
          name: 'Chủ đề giao diện của tôi',
          baseStyle: widget.baseStyle,
          light: ThemeColors.fromTheme(
            AppTheme.createTheme(Brightness.light, style: widget.baseStyle),
          ),
          dark: ThemeColors.fromTheme(
            AppTheme.createTheme(Brightness.dark, style: widget.baseStyle),
          ),
          radius: AppStyleTokens.forStyle(widget.baseStyle).panelRadius,
        );
    _presentation = _draft.presentation(Brightness.light);
    _seed = _draft.seed;
    _imagePaths.addAll(_paths(_draft).whereType<String>());
    _name = TextEditingController(text: _draft.name);
    final meta = _draft.metadata;
    _author = TextEditingController(text: meta.author);
    _version = TextEditingController(text: meta.version);
    _description = TextEditingController(text: meta.description);
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.offset > 220;
    if (show != _showBackToPreview) {
      setState(() => _showBackToPreview = show);
    }
  }

  void _scrollToPreview() {
    if (!_scrollController.hasClients) return;
    unawaited(
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    unawaited(_cleanupImages());
    _name.dispose();
    _author.dispose();
    _version.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _cleanupImages() async {
    try {
      await _files.discardDraftBackgrounds(
        _imagePaths,
        retainedPackages: widget.store.themes,
      );
    } catch (_) {
      // A storage cleanup failure cannot discard or invalidate a saved theme.
    }
  }

  void _applySeed(ThemeSeedSpec nextSeed) {
    final seedColor = nextSeed.seedColor ?? _draft.light.accent;
    final resolved = nextSeed.copyWith(enabled: true, seedColor: seedColor);
    final light = ThemeColors.fromSeed(
      seed: seedColor,
      brightness: Brightness.light,
      variant: resolved.variant,
      contrastLevel: resolved.contrastLevel,
      pureBlack: false,
    );
    final dark = ThemeColors.fromSeed(
      seed: seedColor,
      brightness: Brightness.dark,
      variant: resolved.variant,
      contrastLevel: resolved.contrastLevel,
      pureBlack: resolved.pureBlack,
    );
    setState(() {
      _seed = resolved;
      _draft = _draft.copyWith(light: light, dark: dark).withSeed(resolved);
      _dirty = true;
    });
  }

  Future<void> _pickSeedColor() async {
    final initial = _seed.seedColor ?? _draft.light.accent;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ColorPicker(
        label: 'Màu hạt giống',
        color: initial,
        onChanged: (color) => _applySeed(_seed.copyWith(seedColor: color)),
      ),
    );
  }

  void _change(ThemePackage draft) => setState(() {
    _draft = draft;
    _dirty = true;
  });

  void _changePresentation(ThemePresentation presentation) => setState(() {
    _presentation = presentation;
    _draft = _draft.copyWith(
      extensions: presentation.mergeExtensions(_draft.extensions),
    );
    _dirty = true;
  });

  Future<void> _pickAssetWithFeedback(
    Future<void> Function() action, {
    required String fallbackError,
  }) async {
    if (_picking || _saving) return;
    setState(() => _picking = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FormatException
                  ? error.message.toString()
                  : fallbackError,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickContainerBackground(String slot) =>
      _pickAssetWithFeedback(() async {
        final path = await _files.pickImageAsset();
        if (path == null) return;
        _imagePaths.add(path);
        if (!mounted) {
          await _cleanupImages();
          return;
        }
        final prev = _presentation.containers.forSlot(slot);
        _changePresentation(
          _presentation.copyWith(
            containers: _presentation.containers.withSlot(
              slot,
              prev.copyWith(
                path: path,
                opacity: prev.opacity >= 0.99 ? 0.80 : prev.opacity,
              ),
            ),
          ),
        );
      }, fallbackError: 'Không thể chọn ảnh nền vùng chứa, vui lòng thử lại.');

  Future<void> _pickNavIcon(String slot) => _pickAssetWithFeedback(
    () async {
      final path = await _files.pickImageAsset();
      if (path == null) return;
      _imagePaths.add(path);
      if (!mounted) {
        await _cleanupImages();
        return;
      }
      final nextIcons = Map<String, String>.from(
        _presentation.navigation.customIcons,
      )..[slot] = path;
      _changePresentation(
        _presentation.copyWith(
          navigation: _presentation.navigation.copyWith(customIcons: nextIcons),
        ),
      );
    },
    fallbackError:
        'Không thể chọn ảnh biểu tượng điều hướng, vui lòng thử lại.',
  );

  Future<void> _pickDefaultCover() => _pickAssetWithFeedback(() async {
    final path = await _files.pickImageAsset();
    if (path == null) return;
    _imagePaths.add(path);
    if (!mounted) {
      await _cleanupImages();
      return;
    }
    _changePresentation(
      _presentation.copyWith(
        covers: _presentation.covers.copyWith(defaultCoverPath: path),
      ),
    );
  }, fallbackError: 'Không thể chọn ảnh bìa mặc định, vui lòng thử lại.');

  Future<void> _addCoverAlbumImage() => _pickAssetWithFeedback(() async {
    if (_presentation.covers.albumPaths.length >=
        ThemeCoverSpec.maxAlbumImages) {
      throw const FormatException('Bộ sưu tập bìa hỗ trợ tối đa 12 ảnh');
    }
    final path = await _files.pickImageAsset();
    if (path == null) return;
    _imagePaths.add(path);
    if (!mounted) {
      await _cleanupImages();
      return;
    }
    final nextAlbums = [..._presentation.covers.albumPaths, path];
    _changePresentation(
      _presentation.copyWith(
        covers: _presentation.covers.copyWith(
          albumPaths: nextAlbums,
          rotateAlbum: nextAlbums.length > 1
              ? true
              : _presentation.covers.rotateAlbum,
        ),
      ),
    );
  }, fallbackError: 'Không thể thêm ảnh vào bộ sưu tập bìa, vui lòng thử lại.');

  Future<void> _pickCustomFont() => _pickAssetWithFeedback(() async {
    final picked = await _files.pickFontAsset();
    if (picked == null) return;
    _imagePaths.add(picked.path);
    if (!mounted) {
      await _cleanupImages();
      return;
    }
    _changePresentation(
      _presentation.copyWith(
        typography: _presentation.typography.copyWith(
          customFontPath: picked.path,
          customFontFamily: picked.family,
        ),
      ),
    );
  }, fallbackError: 'Không thể tải tệp phông chữ đã chọn, vui lòng thử lại.');

  Future<void> _pickBackground() async {
    if (_picking || _saving) return;
    setState(() => _picking = true);
    final mode = _brightness;
    try {
      final next = await _files.pickBackground(_presentation.background(mode));
      if (next == null) return;
      if (next.path != null) _imagePaths.add(next.path!);
      if (!mounted) {
        await _cleanupImages();
        return;
      }
      _changePresentation(
        mode == Brightness.light
            ? _presentation.copyWith(dayBackground: next)
            : _presentation.copyWith(nightBackground: next),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FormatException
                  ? error.message.toString()
                  : 'Không thể chọn ảnh nền, vui lòng thử lại.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<bool> _discard() async {
    if (!_dirty || _saved) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Bỏ các thay đổi chưa lưu?'),
            content: const Text(
              'Chủ đề giao diện trong thư viện chủ đề sẽ không thay đổi.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Tiếp tục chỉnh sửa'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Bỏ thay đổi'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _jumpToContrastIssue(ThemeContrastIssue issue) async {
    setState(() {
      _brightness = issue.brightness;
      _colorsExpanded = true;
    });
    final colors = _draft.colors(issue.brightness);
    if (issue.textLabel == 'Nội dung chính') {
      await _editColor(
        'Nội dung chính',
        colors.text,
        (color) => _draft.colors(_brightness).copyWith(text: color),
      );
    } else {
      await _editColor(
        'Văn bản phụ',
        colors.muted,
        (color) => _draft.colors(_brightness).copyWith(muted: color),
      );
    }
  }

  Future<void> _save() async {
    if (_saving || _picking || !_form.currentState!.validate()) return;
    final draft = _draft
        .copyWith(name: _name.text.trim())
        .withMetadata(
          ThemeMetadata(
            author: _author.text.trim(),
            version: _version.text.trim(),
            description: _description.text.trim(),
          ),
        );
    final issues = draft.contrastIssues;
    if (issues.isNotEmpty) {
      final result = await showDialog<Object?>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Độ tương phản chữ hơi thấp'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Các tổ hợp sau thấp hơn mức khuyến nghị 4.5:1, có thể ảnh hưởng việc đọc. Chạm để quay lại màu tương ứng điều chỉnh, cũng có thể tiếp tục lưu.',
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < issues.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              issues[i].description,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          TextButton(
                            key: ValueKey('theme-contrast-jump-$i'),
                            onPressed: () => Navigator.pop(context, issues[i]),
                            child: const Text('Đến điều chỉnh'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Quay lại điều chỉnh'),
            ),
            FilledButton(
              key: const ValueKey('theme-contrast-continue'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Vẫn lưu'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (result is ThemeContrastIssue) {
        await _jumpToContrastIssue(result);
        return;
      }
      if (result != true) return;
    }
    setState(() => _saving = true);
    final selected = await widget.store.savePackage(draft, select: true);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = selected;
    });
    if (selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không lưu được chủ đề giao diện, vui lòng thử lại.'),
        ),
      );
    }
  }

  Future<void> _editColor(
    String label,
    Color color,
    ThemeColors Function(Color) update,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ColorPicker(
        label: label,
        color: color,
        onChanged: (color) {
          final colors = update(color);
          _change(
            _brightness == Brightness.light
                ? _draft.copyWith(light: colors)
                : _draft.copyWith(dark: colors),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = _draft.colors(_brightness);
    return PopScope(
      canPop: (!_dirty || _saved) && !_saving,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _saving) return;
        if (await _discard() && mounted) {
          setState(() => _saved = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.pop(context);
          });
        }
      },
      child: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(widget.package == null ? 'Chủ đề mới' : 'Sửa chủ đề'),
            actions: [
              TextButton(
                key: const ValueKey('theme-save'),
                onPressed: _saving || _picking ? null : _save,
                child: Text(_saving ? 'Đang lưu…' : 'Lưu và sử dụng'),
              ),
            ],
          ),
          floatingActionButton: _showBackToPreview
              ? FloatingActionButton.extended(
                  key: const ValueKey('theme-back-to-preview'),
                  onPressed: _scrollToPreview,
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                  label: const Text('Quay về xem trước'),
                )
              : null,
          body: Form(
            key: _form,
            child: ListView(
              controller: _scrollController,
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                MediaQuery.paddingOf(context).bottom + 72,
              ),
              children: [
                TextFormField(
                  key: const ValueKey('theme-name'),
                  controller: _name,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: 'Tên chủ đề giao diện',
                  ),
                  onChanged: (_) => setState(() => _dirty = true),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Vui lòng nhập tên chủ đề'
                      : null,
                ),
                Text(
                  'Dựa trên ${_draft.baseStyle.label} · Giữ nguyên bố cục ban đầu',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                SegmentedButton<Brightness>(
                  segments: const [
                    ButtonSegment(
                      value: Brightness.light,
                      icon: Icon(Icons.light_mode_outlined),
                      label: Text('Màu sáng'),
                    ),
                    ButtonSegment(
                      value: Brightness.dark,
                      icon: Icon(Icons.dark_mode_outlined),
                      label: Text('Màu tối'),
                    ),
                  ],
                  selected: {_brightness},
                  onSelectionChanged: (values) =>
                      setState(() => _brightness = values.first),
                ),
                const SizedBox(height: 16),
                Theme(
                  data: AppTheme.createTheme(_brightness, package: _draft),
                  child: ThemeBackdrop(
                    presentation: _presentation,
                    colors: colors,
                    brightness: _brightness,
                    child: _ThemePreview(
                      colors: colors,
                      radius: _draft.radius,
                      presentation: _presentation,
                      hasImage:
                          _presentation.background(_brightness).path != null,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                _EditorSection(
                  key: const ValueKey('theme-section-colors'),
                  title: 'Phối màu',
                  subtitle: 'Tạo màu hạt giống, cài đặt sẵn, tinh chỉnh năm màu và bo góc bảng',
                  expanded: _colorsExpanded,
                  onToggle: () =>
                      setState(() => _colorsExpanded = !_colorsExpanded),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tự động tạo từ màu hạt giống',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      ListTile(
                        key: const ValueKey('theme-seed-picker'),
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: _seed.seedColor ?? colors.accent,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: colors.line),
                          ),
                        ),
                        title: const Text('Chọn màu hạt giống'),
                        subtitle: Text(
                          _seed.enabled && _seed.seedColor != null
                              ? '${_hex(_seed.seedColor!)} · ${ThemeSeedSpec.paletteStyleLabel(_seed.paletteStyle)}'
                              : 'Chọn hoặc tùy chỉnh màu hạt giống, tự động tạo toàn bộ phối màu MD3',
                        ),
                        trailing: const Icon(Icons.palette_outlined),
                        onTap: _pickSeedColor,
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final swatch in const <Color>[
                            Color(0xFFEF5038),
                            Color(0xFF3E6A72),
                            Color(0xFF3A7D5C),
                            Color(0xFF4A6FA5),
                            Color(0xFF7B5EA7),
                            Color(0xFFB85D43),
                          ])
                            InkWell(
                              key: ValueKey(
                                'theme-seed-swatch-${swatch.toARGB32().toRadixString(16)}',
                              ),
                              onTap: () =>
                                  _applySeed(_seed.copyWith(seedColor: swatch)),
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: swatch,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color:
                                        _seed.enabled &&
                                            _seed.seedColor?.toARGB32() ==
                                                swatch.toARGB32()
                                        ? Theme.of(context)
                                              .colorScheme
                                              .onSurface
                                        : colors.line,
                                    width:
                                        _seed.enabled &&
                                            _seed.seedColor?.toARGB32() ==
                                                swatch.toARGB32()
                                        ? 2.2
                                        : 1,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (_seed.enabled) ...[
                        const SizedBox(height: 12),
                        Text(
                          'Phong cách bảng màu',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final style in ThemeSeedSpec.paletteStyles)
                              ChoiceChip(
                                key: ValueKey('theme-seed-style-$style'),
                                label: Text(
                                  ThemeSeedSpec.paletteStyleLabel(style),
                                ),
                                selected: _seed.paletteStyle == style,
                                onSelected: (_) => _applySeed(
                                  _seed.copyWith(paletteStyle: style),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Độ tương phản',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 6),
                        SegmentedButton<double>(
                          key: const ValueKey('theme-seed-contrast'),
                          segments: const [
                            ButtonSegment(value: -1.0, label: Text('Thấp')),
                            ButtonSegment(
                              value: 0.0,
                              label: Text('Tiêu chuẩn'),
                            ),
                            ButtonSegment(value: 0.5, label: Text('Giữa')),
                            ButtonSegment(value: 1.0, label: Text('Cao')),
                          ],
                          selected: {_seed.contrastLevel},
                          onSelectionChanged: (values) => _applySeed(
                            _seed.copyWith(contrastLevel: values.first),
                          ),
                        ),
                        SwitchListTile.adaptive(
                          key: const ValueKey('theme-seed-pure-black'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Đen tuyền chế độ tối (OLED)'),
                          subtitle: const Text(
                            'Nền chế độ tối dùng đen tuyền #000000',
                          ),
                          value: _seed.pureBlack,
                          onChanged: (value) =>
                              _applySeed(_seed.copyWith(pureBlack: value)),
                        ),
                      ],
                      const Divider(height: 24),
                      Text(
                        'Phối màu có sẵn',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          for (var i = 0; i < _presets.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(
                              child: _PresetCard(
                                key: ValueKey('theme-preset-${_presets[i].$1}'),
                                name: _presets[i].$1,
                                light: _presets[i].$2,
                                dark: _presets[i].$3,
                                brightness: _brightness,
                                onTap: () {
                                  final disabledSeed = _seed.copyWith(
                                    enabled: false,
                                  );
                                  setState(() {
                                    _seed = disabledSeed;
                                    _draft = _draft
                                        .copyWith(
                                          light: _presets[i].$2,
                                          dark: _presets[i].$3,
                                        )
                                        .withSeed(disabledSeed);
                                    _dirty = true;
                                  });
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (final entry
                          in <(String, Color, ThemeColors Function(Color))>[
                            (
                              'Màu nhấn',
                              colors.accent,
                              (color) => _draft
                                  .colors(_brightness)
                                  .withManualOverride(accent: color),
                            ),
                            (
                              'Nền',
                              colors.background,
                              (color) => _draft
                                  .colors(_brightness)
                                  .withManualOverride(background: color),
                            ),
                            (
                              'Thẻ',
                              colors.card,
                              (color) => _draft
                                  .colors(_brightness)
                                  .withManualOverride(card: color),
                            ),
                            (
                              'Nội dung chính',
                              colors.text,
                              (color) => _draft
                                  .colors(_brightness)
                                  .withManualOverride(text: color),
                            ),
                            (
                              'Văn bản phụ',
                              colors.muted,
                              (color) => _draft
                                  .colors(_brightness)
                                  .withManualOverride(muted: color),
                            ),
                          ])
                        ListTile(
                          key: ValueKey('theme-color-${entry.$1}'),
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: entry.$2,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: colors.line),
                            ),
                          ),
                          title: Text(entry.$1),
                          subtitle: Text(_hex(entry.$2)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _editColor(entry.$1, entry.$2, entry.$3),
                        ),
                      const SizedBox(height: 8),
                      Text('Bo góc bảng · ${_draft.radius.round()} dp'),
                      Slider(
                        key: const ValueKey('theme-radius'),
                        value: _draft.radius,
                        max: 32,
                        divisions: 32,
                        label: '${_draft.radius.round()} dp',
                        onChanged: (value) =>
                            _change(_draft.copyWith(radius: value)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _EditorSection(
                  key: const ValueKey('theme-section-background'),
                  title: 'Nền',
                  subtitle:
                      'Ảnh nền ngày đêm, làm mờ tối và hiệu ứng ánh sáng cảnh',
                  expanded: _backgroundExpanded,
                  onToggle: () => setState(
                    () => _backgroundExpanded = !_backgroundExpanded,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ảnh nền chủ đề giao diện',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _presentation.background(_brightness).path == null
                            ? 'Chưa đặt hình ảnh cho ${_brightness == Brightness.light ? 'Ban ngày' : 'Ban đêm'}'
                            : 'Đã đặt hình nền ${_brightness == Brightness.light ? 'Ban ngày' : 'Ban đêm'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.image_outlined),
                        title: Text(
                          _picking ? 'Đang xử lý ảnh…' : 'Chọn hình ảnh',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _picking || _saving ? null : _pickBackground,
                      ),
                      if (_presentation.background(_brightness).path != null)
                        TextButton.icon(
                          onPressed: _picking
                              ? null
                              : () {
                                  final old = _presentation.background(
                                    _brightness,
                                  );
                                  final next = ThemeBackgroundSpec(
                                    blur: old.blur,
                                    dim: old.dim,
                                  );
                                  _changePresentation(
                                    _brightness == Brightness.light
                                        ? _presentation.copyWith(
                                            dayBackground: next,
                                          )
                                        : _presentation.copyWith(
                                            nightBackground: next,
                                          ),
                                  );
                                },
                          icon: const Icon(Icons.image_not_supported_outlined),
                          label: const Text('Gỡ ảnh hiện tại'),
                        ),
                      Text(
                        'Làm mờ · ${_presentation.background(_brightness).blur.round()} dp',
                      ),
                      Slider(
                        value: _presentation.background(_brightness).blur,
                        max: 24,
                        divisions: 24,
                        label:
                            '${_presentation.background(_brightness).blur.round()} dp',
                        onChanged: (value) {
                          final old = _presentation.background(_brightness);
                          final next = ThemeBackgroundSpec(
                            path: old.path,
                            blur: value,
                            dim: old.dim,
                          );
                          _changePresentation(
                            _brightness == Brightness.light
                                ? _presentation.copyWith(dayBackground: next)
                                : _presentation.copyWith(nightBackground: next),
                          );
                        },
                      ),
                      Text(
                        'Làm tối · ${(_presentation.background(_brightness).dim * 100).round()}%',
                      ),
                      Slider(
                        value: _presentation.background(_brightness).dim,
                        max: .85,
                        divisions: 17,
                        label:
                            '${(_presentation.background(_brightness).dim * 100).round()}%',
                        onChanged: (value) {
                          final old = _presentation.background(_brightness);
                          final next = ThemeBackgroundSpec(
                            path: old.path,
                            blur: old.blur,
                            dim: value,
                          );
                          _changePresentation(
                            _brightness == Brightness.light
                                ? _presentation.copyWith(dayBackground: next)
                                : _presentation.copyWith(nightBackground: next),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Hiệu ứng nền',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        key: const ValueKey('theme-background-effect'),
                        segments: const [
                          ButtonSegment(value: 'none', label: Text('Không')),
                          ButtonSegment(
                            value: 'gradient',
                            label: Text('Dải chuyển màu'),
                          ),
                          ButtonSegment(
                            value: 'aurora',
                            label: Text('Cảnh sáng động'),
                          ),
                        ],
                        selected: {_presentation.effects.resolvedMode},
                        onSelectionChanged: (values) => _changePresentation(
                          _presentation.copyWith(
                            effects: ThemeEffectsSpec(
                              mode: values.first,
                              gradient: values.first != 'none',
                            ),
                          ),
                        ),
                      ),
                      const Divider(height: 24),
                      Text(
                        'Nền và hiệu ứng kính mờ cấp khung chứa',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        key: const ValueKey('theme-container-slot'),
                        segments: const [
                          ButtonSegment(
                            value: 'detail',
                            label: Text('Chi tiết sách'),
                          ),
                          ButtonSegment(value: 'panel', label: Text('Bảng')),
                          ButtonSegment(
                            value: 'search',
                            label: Text('Tìm kiếm'),
                          ),
                          ButtonSegment(
                            value: 'drawer',
                            label: Text('Ngăn kéo'),
                          ),
                        ],
                        selected: {_containerSlot},
                        onSelectionChanged: (values) =>
                            setState(() => _containerSlot = values.first),
                      ),
                      Builder(
                        builder: (context) {
                          final slotSpec = _presentation.containers.forSlot(
                            _containerSlot,
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ListTile(
                                key: const ValueKey('theme-container-pick'),
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.wallpaper_outlined),
                                title: Text(
                                  slotSpec.path == null
                                      ? 'Chọn hình nền vùng chứa'
                                      : 'Thay ảnh nền vùng chứa',
                                ),
                                subtitle: Text(
                                  slotSpec.path == null
                                      ? 'Chưa đặt hình ảnh'
                                      : 'Đã đặt hình nền riêng',
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: _picking || _saving
                                    ? null
                                    : () => _pickContainerBackground(
                                        _containerSlot,
                                      ),
                              ),
                              if (slotSpec.path != null)
                                TextButton.icon(
                                  onPressed: () => _changePresentation(
                                    _presentation.copyWith(
                                      containers: _presentation.containers
                                          .withSlot(
                                            _containerSlot,
                                            slotSpec.copyWith(clearPath: true),
                                          ),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.image_not_supported_outlined,
                                  ),
                                  label: const Text(
                                    'Gỡ ảnh vùng chứa hiện tại',
                                  ),
                                ),
                              Text(
                                'Làm mờ kính mờ · ${slotSpec.glassBlur.round()} dp',
                              ),
                              Slider(
                                key: const ValueKey('theme-container-blur'),
                                value: slotSpec.glassBlur,
                                max: 24,
                                divisions: 24,
                                label: '${slotSpec.glassBlur.round()} dp',
                                onChanged: (value) => _changePresentation(
                                  _presentation.copyWith(
                                    containers: _presentation.containers
                                        .withSlot(
                                          _containerSlot,
                                          slotSpec.copyWith(glassBlur: value),
                                        ),
                                  ),
                                ),
                              ),
                              Text(
                                'Độ mờ đục của khung chứa · ${(slotSpec.opacity * 100).round()}%',
                              ),
                              Slider(
                                key: const ValueKey('theme-container-opacity'),
                                value: slotSpec.opacity,
                                min: .25,
                                max: 1,
                                divisions: 15,
                                label: '${(slotSpec.opacity * 100).round()}%',
                                onChanged: (value) => _changePresentation(
                                  _presentation.copyWith(
                                    containers: _presentation.containers
                                        .withSlot(
                                          _containerSlot,
                                          slotSpec.copyWith(opacity: value),
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _EditorSection(
                  key: const ValueKey('theme-section-dock'),
                  title: 'Thanh dưới',
                  subtitle: 'Kiểu nổi, độ trong suốt và vị trí',
                  expanded: _dockExpanded,
                  onToggle: () =>
                      setState(() => _dockExpanded = !_dockExpanded),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Thanh dưới nổi'),
                        value: _presentation.dock.floating,
                        onChanged: (value) => _changePresentation(
                          _presentation.copyWith(
                            dock: ThemeDockSpec(
                              floating: value,
                              opacity: _presentation.dock.opacity,
                              position: _presentation.dock.position,
                              bottomInset: _presentation.dock.bottomInset,
                            ),
                          ),
                        ),
                      ),
                      Text(
                        'Độ trong suốt · ${(_presentation.dock.opacity * 100).round()}%',
                      ),
                      Slider(
                        value: _presentation.dock.opacity,
                        min: .25,
                        max: 1,
                        divisions: 15,
                        onChanged: (value) => _changePresentation(
                          _presentation.copyWith(
                            dock: ThemeDockSpec(
                              floating: _presentation.dock.floating,
                              opacity: value,
                              position: _presentation.dock.position,
                              bottomInset: _presentation.dock.bottomInset,
                            ),
                          ),
                        ),
                      ),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'left', label: Text('Trái')),
                          ButtonSegment(value: 'center', label: Text('Giữa')),
                          ButtonSegment(value: 'right', label: Text('Phải')),
                        ],
                        selected: {_presentation.dock.position},
                        onSelectionChanged: (values) => _changePresentation(
                          _presentation.copyWith(
                            dock: ThemeDockSpec(
                              floating: _presentation.dock.floating,
                              opacity: _presentation.dock.opacity,
                              position: values.first,
                              bottomInset: _presentation.dock.bottomInset,
                            ),
                          ),
                        ),
                      ),
                      Text(
                        'Khoảng cách dưới · ${_presentation.dock.bottomInset.round()} dp',
                      ),
                      Slider(
                        value: _presentation.dock.bottomInset,
                        max: 40,
                        divisions: 8,
                        onChanged: (value) => _changePresentation(
                          _presentation.copyWith(
                            dock: ThemeDockSpec(
                              floating: _presentation.dock.floating,
                              opacity: _presentation.dock.opacity,
                              position: _presentation.dock.position,
                              bottomInset: value,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _EditorSection(
                  key: const ValueKey('theme-section-other'),
                  title: 'Khác',
                  subtitle:
                      'Biểu tượng điều hướng, phông chữ giao diện và kiểu bìa',
                  expanded: _otherExpanded,
                  onToggle: () =>
                      setState(() => _otherExpanded = !_otherExpanded),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Biểu tượng điều hướng',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        key: const ValueKey('theme-navigation-icons'),
                        segments: const [
                          ButtonSegment(
                            value: 'outline',
                            label: Text('Khung nét'),
                          ),
                          ButtonSegment(value: 'filled', label: Text('Đặc')),
                          ButtonSegment(
                            value: 'rounded',
                            label: Text('Bo tròn'),
                          ),
                        ],
                        selected: {_presentation.navigation.iconSet},
                        onSelectionChanged: (values) => _changePresentation(
                          _presentation.copyWith(
                            navigation: _presentation.navigation.copyWith(
                              iconSet: values.first,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('theme-interface-font'),
                        initialValue: _presentation.typography.fontFamily,
                        decoration: const InputDecoration(
                          labelText: 'Phông chữ giao diện',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'system',
                            child: Text('Mặc định của hệ thống'),
                          ),
                          DropdownMenuItem(
                            value: 'serif',
                            child: Text('Serif hệ thống'),
                          ),
                          DropdownMenuItem(
                            value: 'Home Serif',
                            child: Text('Phông Songti tích hợp sẵn'),
                          ),
                          DropdownMenuItem(
                            value: 'monospace',
                            child: Text('Phông chữ đơn cách'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _changePresentation(
                            _presentation.copyWith(
                              typography: _presentation.typography.copyWith(
                                fontFamily: value,
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Kiểu bìa',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<String>(
                        key: const ValueKey('theme-cover-shape'),
                        segments: const [
                          ButtonSegment(
                            value: 'rounded',
                            label: Text('Bo góc'),
                          ),
                          ButtonSegment(
                            value: 'square',
                            label: Text('Hình vuông'),
                          ),
                          ButtonSegment(
                            value: 'oval',
                            label: Text('Hình bầu dục'),
                          ),
                        ],
                        selected: {_presentation.covers.shape},
                        onSelectionChanged: (values) => _changePresentation(
                          _presentation.copyWith(
                            covers: _presentation.covers.copyWith(
                              shape: values.first,
                            ),
                          ),
                        ),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Lớp phủ chuyển màu tiêu đề bìa'),
                        value: _presentation.covers.overlay,
                        onChanged: (value) => _changePresentation(
                          _presentation.copyWith(
                            covers: _presentation.covers.copyWith(
                              overlay: value,
                            ),
                          ),
                        ),
                      ),
                      const Divider(height: 20),
                      Text(
                        'Bộ sưu tập bìa và bìa mặc định',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      ListTile(
                        key: const ValueKey('theme-cover-default-pick'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.menu_book_outlined),
                        title: Text(
                          _presentation.covers.defaultCoverPath == null
                              ? 'Chọn hình bìa mặc định'
                              : 'Thay ảnh bìa mặc định',
                        ),
                        subtitle: Text(
                          _presentation.covers.defaultCoverPath == null
                              ? 'Chưa cài đặt'
                              : 'Đã đặt ảnh bìa mặc định',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _picking || _saving ? null : _pickDefaultCover,
                      ),
                      if (_presentation.covers.defaultCoverPath != null)
                        TextButton.icon(
                          key: const ValueKey('theme-cover-default-clear'),
                          onPressed: () => _changePresentation(
                            _presentation.copyWith(
                              covers: _presentation.covers.copyWith(
                                clearDefaultCover: true,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Gỡ ảnh bìa mặc định'),
                        ),
                      ListTile(
                        key: const ValueKey('theme-cover-album-add'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.collections_outlined),
                        title: const Text('Thêm ảnh vào bộ sưu tập bìa'),
                        subtitle: Text(
                          'Đã thêm ${_presentation.covers.albumPaths.length} / ${ThemeCoverSpec.maxAlbumImages} ảnh',
                        ),
                        trailing: const Icon(
                          Icons.add_photo_alternate_outlined,
                        ),
                        onTap: _picking || _saving ? null : _addCoverAlbumImage,
                      ),
                      if (_presentation.covers.albumPaths.isNotEmpty) ...[
                        SwitchListTile.adaptive(
                          key: const ValueKey('theme-cover-album-rotate'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Bìa luân phiên nhiều ảnh'),
                          value: _presentation.covers.rotateAlbum,
                          onChanged: (value) => _changePresentation(
                            _presentation.copyWith(
                              covers: _presentation.covers.copyWith(
                                rotateAlbum: value,
                              ),
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => _changePresentation(
                            _presentation.copyWith(
                              covers: _presentation.covers.copyWith(
                                albumPaths: const [],
                                rotateAlbum: false,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Xóa sạch bộ sưu tập bìa'),
                        ),
                      ],
                      const Divider(height: 20),
                      Text(
                        'Ảnh biểu tượng điều hướng tùy chỉnh',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final entry in const <(String, String)>[
                            ('home', 'Trang chủ'),
                            ('drama', 'Phim ngắn'),
                            ('shelf', 'Kệ sách'),
                            ('profile', 'Của tôi'),
                          ])
                            ActionChip(
                              key: ValueKey('theme-nav-icon-${entry.$1}'),
                              avatar: Icon(
                                _presentation.navigation.customIcons
                                        .containsKey(entry.$1)
                                    ? Icons.check_circle_outline
                                    : Icons.add_photo_alternate_outlined,
                                size: 16,
                              ),
                              label: Text(entry.$2),
                              onPressed: _picking || _saving
                                  ? null
                                  : () => _pickNavIcon(entry.$1),
                            ),
                        ],
                      ),
                      if (_presentation.navigation.customIcons.isNotEmpty)
                        TextButton.icon(
                          onPressed: () => _changePresentation(
                            _presentation.copyWith(
                              navigation: _presentation.navigation.copyWith(
                                customIcons: const {},
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.restore_outlined),
                          label: const Text(
                            'Khôi phục biểu tượng điều hướng tích hợp',
                          ),
                        ),
                      const Divider(height: 20),
                      Text(
                        'Biểu tượng trình khởi chạy',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        key: const ValueKey('theme-launcher-icon'),
                        segments: const [
                          ButtonSegment(
                            value: 'default',
                            label: Text('Mặc định'),
                          ),
                          ButtonSegment(value: 'archive', label: Text('Hồ sơ')),
                          ButtonSegment(
                            value: 'study',
                            label: Text('Thư phòng'),
                          ),
                          ButtonSegment(
                            value: 'minimal',
                            label: Text('Tối giản'),
                          ),
                        ],
                        selected: {_presentation.navigation.launcherIcon},
                        onSelectionChanged: (values) => _changePresentation(
                          _presentation.copyWith(
                            navigation: _presentation.navigation.copyWith(
                              launcherIcon: values.first,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Android và iOS sau khi lưu và dùng chủ đề giao diện sẽ tự động đổi biểu tượng màn hình chính; bản máy tính chỉ lưu tùy chọn và xuất kèm gói chủ đề.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Divider(height: 20),
                      Text(
                        'Tệp phông chữ của chủ đề tùy chỉnh (.ttf/.otf)',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      ListTile(
                        key: const ValueKey('theme-font-pick'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.font_download_outlined),
                        title: Text(
                          _presentation.typography.customFontPath == null
                              ? 'Nhập tệp phông chữ'
                              : 'Thay tệp phông chữ',
                        ),
                        subtitle: Text(
                          _presentation.typography.customFontPath == null
                              ? 'Chưa đóng gói phông chữ, dùng phông chữ tích hợp phía trên'
                              : 'Đã liên kết phông chữ tùy chỉnh (${_presentation.typography.customFontFamily ?? ''})',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _picking || _saving ? null : _pickCustomFont,
                      ),
                      if (_presentation.typography.customFontPath != null)
                        TextButton.icon(
                          onPressed: () => _changePresentation(
                            _presentation.copyWith(
                              typography: _presentation.typography.copyWith(
                                clearCustomFont: true,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Gỡ phông chữ tùy chỉnh'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _EditorSection(
                  key: const ValueKey('theme-section-metadata'),
                  title: 'Thông tin gói',
                  subtitle: 'Tác giả, số phiên bản và mô tả (kèm theo khi xuất gói chủ đề giao diện)',
                  expanded: _metadataExpanded,
                  onToggle: () =>
                      setState(() => _metadataExpanded = !_metadataExpanded),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        key: const ValueKey('theme-meta-author'),
                        controller: _author,
                        maxLength: 40,
                        decoration: const InputDecoration(
                          labelText: 'Tác giả (tùy chọn)',
                        ),
                        onChanged: (_) => setState(() => _dirty = true),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const ValueKey('theme-meta-version'),
                        controller: _version,
                        maxLength: 24,
                        decoration: const InputDecoration(
                          labelText: 'Số phiên bản (tùy chọn, ví dụ 1.0.0)',
                        ),
                        onChanged: (_) => setState(() => _dirty = true),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const ValueKey('theme-meta-description'),
                        controller: _description,
                        maxLength: 200,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Mô tả (tùy chọn)',
                        ),
                        onChanged: (_) => setState(() => _dirty = true),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Thay đổi sẽ hiển thị theo thời gian thực trong bản xem trước; sau khi lưu và sử dụng sẽ áp dụng toàn cục. Chế độ màn hình mực luôn sử dụng phối màu đen trắng.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';

class _EditorSection extends StatelessWidget {
  const _EditorSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: child,
            ),
          ],
        ],
      ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    super.key,
    required this.name,
    required this.light,
    required this.dark,
    required this.brightness,
    required this.onTap,
  });

  final String name;
  final ThemeColors light;
  final ThemeColors dark;
  final Brightness brightness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = brightness == Brightness.light ? light : dark;
    final swatches = [
      active.accent,
      active.background,
      active.card,
      active.text,
      active.muted,
    ];
    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Row(
                  children: [
                    for (final color in swatches)
                      Expanded(child: Container(height: 8, color: color)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: _PresetMiniPreview(colors: light, label: 'Sáng'),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: _PresetMiniPreview(colors: dark, label: 'Tối'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PresetMiniPreview extends StatelessWidget {
  const _PresetMiniPreview({required this.colors, required this.label});

  final ThemeColors colors;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
    decoration: BoxDecoration(
      color: colors.background,
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: colors.line, width: 0.75),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            color: colors.text,
          ),
        ),
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: colors.accent,
            shape: BoxShape.circle,
          ),
        ),
      ],
    ),
  );
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({
    required this.colors,
    required this.radius,
    required this.presentation,
    this.hasImage = false,
  });
  final ThemeColors colors;
  final double radius;
  final ThemePresentation presentation;
  final bool hasImage;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('theme-live-preview'),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: hasImage || presentation.effects.resolvedMode != 'none'
          ? Colors.transparent
          : colors.background,
      border: Border.all(color: colors.line),
      borderRadius: BorderRadius.circular(radius),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Xem trước thời gian thực',
              style: TextStyle(color: colors.text, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            Icon(Icons.book_outlined, color: colors.accent),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Thư từ miền núi',
                style: TextStyle(
                  color: colors.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Gió xuyên qua rừng cây, trang sách khẽ lật trong nắng sớm.',
                style: TextStyle(color: colors.text, height: 1.6),
              ),
              const SizedBox(height: 8),
              Text(
                'Đã đọc 32% · Chương mười hai',
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            applyThemeCoverStyle(
              context,
              SizedBox(
                width: 42,
                height: 58,
                child: () {
                  final previewCover = presentation.covers.resolveCoverPath(
                    'preview',
                  );
                  final fallbackBox = Container(
                    decoration: BoxDecoration(
                      color: colors.accent.withValues(alpha: .2),
                    ),
                    child: Icon(Icons.menu_book_outlined, color: colors.accent),
                  );
                  if (previewCover == null || previewCover.isEmpty) {
                    return fallbackBox;
                  }
                  return Image.file(
                    File(previewCover),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => fallbackBox,
                  );
                }(),
              ),
              radius: 8,
            ),
            const SizedBox(width: 10),
            Text(
              'Xem trước bìa · ${presentation.covers.shape}',
              style: TextStyle(color: colors.muted),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ThemePackageDock(
          spec: presentation.dock,
          navigation: presentation.navigation,
          selectedIndex: 2,
          onSelected: (_) {},
          showDrama: false,
          overVideo: false,
        ),
      ],
    ),
  );
}

class _ColorPicker extends StatefulWidget {
  const _ColorPicker({
    required this.label,
    required this.color,
    required this.onChanged,
  });
  final String label;
  final Color color;
  final ValueChanged<Color> onChanged;
  @override
  State<_ColorPicker> createState() => _ColorPickerState();
}

class _ColorPickerState extends State<_ColorPicker> {
  late Color _color = widget.color;
  late final TextEditingController _controller = TextEditingController(
    text: _hex(_color),
  );
  String? _error;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setColor(Color color) {
    setState(() {
      _color = color;
      _error = null;
      _controller.text = _hex(color);
    });
    widget.onChanged(color);
  }

  @override
  Widget build(BuildContext context) {
    final channels = [
      (_color.toARGB32() >> 16) & 255,
      (_color.toARGB32() >> 8) & 255,
      _color.toARGB32() & 255,
    ];
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            20,
            24,
            MediaQuery.viewInsetsOf(context).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Chỉnh sửa ${widget.label}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Hoàn thành'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                height: 44,
                decoration: BoxDecoration(
                  color: _color,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('theme-color-hex'),
                controller: _controller,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: '#RRGGBB',
                  errorText: _error,
                ),
                onChanged: (value) {
                  final hex = value.trim().replaceFirst('#', '');
                  final parsed = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)
                      ? int.tryParse(hex, radix: 16)
                      : null;
                  if (parsed == null) {
                    setState(
                      () => _error = 'Hãy nhập màu thập lục phân sáu ký tự',
                    );
                    return;
                  }
                  setState(() {
                    _color = Color(0xff000000 | parsed);
                    _error = null;
                  });
                  widget.onChanged(_color);
                },
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < 3; i++)
                Row(
                  children: [
                    SizedBox(width: 18, child: Text(['R', 'G', 'B'][i])),
                    Expanded(
                      child: Slider(
                        value: channels[i].toDouble(),
                        max: 255,
                        divisions: 255,
                        label: '${channels[i]}',
                        onChanged: (value) {
                          final next = [...channels];
                          next[i] = value.round();
                          _setColor(
                            Color.fromARGB(255, next[0], next[1], next[2]),
                          );
                        },
                      ),
                    ),
                    SizedBox(width: 28, child: Text('${channels[i]}')),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

const _presets = <(String, ThemeColors, ThemeColors)>[
  (
    'Giữa thông',
    ThemeColors(
      accent: Color(0xff356952),
      background: Color(0xffeef3ed),
      card: Color(0xfffafcf8),
      text: Color(0xff20372b),
      muted: Color(0xff526a5b),
    ),
    ThemeColors(
      accent: Color(0xff93c9aa),
      background: Color(0xff14231b),
      card: Color(0xff213329),
      text: Color(0xffe6f0e8),
      muted: Color(0xffa2bbaa),
    ),
  ),
  (
    'Xanh sương',
    ThemeColors(
      accent: Color(0xff365f99),
      background: Color(0xffedf2f8),
      card: Color(0xfffafdff),
      text: Color(0xff20324b),
      muted: Color(0xff526782),
    ),
    ThemeColors(
      accent: Color(0xff9ebfee),
      background: Color(0xff142032),
      card: Color(0xff213049),
      text: Color(0xffe4ecf8),
      muted: Color(0xffa5b8d0),
    ),
  ),
  (
    'Giấy mơ',
    ThemeColors(
      accent: Color(0xff9a4d30),
      background: Color(0xfff7efdf),
      card: Color(0xfffffaf0),
      text: Color(0xff493728),
      muted: Color(0xff79614b),
    ),
    ThemeColors(
      accent: Color(0xffe8b08b),
      background: Color(0xff282019),
      card: Color(0xff382c22),
      text: Color(0xfff4e9d8),
      muted: Color(0xffc4ae94),
    ),
  ),
];
