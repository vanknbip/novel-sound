// 正文替换设置页（支持 Legado ReplaceRule 兼容导入导出、分组、作用域、标题/正文/朗读开关与跨段匹配）。
//
// Two presentations, one rule model. Classic restores the pre-#291
// `settingsAppBar` layout (`SettingsGroupCard` + `SettingsRow` + `SettingsSwitch`,
// full-width add button in the bottom bar); archive keeps the Wenku8 rev ebcd7f1
// surfaces (`ArchiveFeaturePage`, `ContentPanel`, `GlassTextButton`-style rows,
// floating `GlassPillButton`).

import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:material_ui/material_ui.dart';

import '../models/text_replacement_rule.dart';
import '../services/app_theme_style.dart';
import '../services/chapter_text_formatter.dart';
import '../services/platform_capabilities.dart';
import '../services/platform_channel.dart';
import '../services/text_replacement_engine.dart';
import '../services/text_replacement_store.dart';
import '../widgets/app_ui/app_ui_scope.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_adaptive.dart';
import '../widgets/settings/settings_archive_page.dart';
import '../widgets/settings/settings_archive_rows.dart';
import '../widgets/settings/settings_scroll_anchor.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/wenku/wenku_ui.dart';

const _allGroupSentinel = '__all__';
const _ungroupedSentinel = '__ungrouped__';

class TextReplacementPage extends StatefulWidget {
  const TextReplacementPage({super.key, this.store});
  final TextReplacementStore? store;
  @override
  State<TextReplacementPage> createState() => _TextReplacementPageState();
}

class _TextReplacementPageState extends State<TextReplacementPage> {
  static const _filesChannel = AppMethodChannel('fqapp/library_backup');

  TextReplacementStore get _store =>
      widget.store ?? TextReplacementStore.instance;
  bool _loading = true;
  bool _saving = false;
  String _selectedGroup = _allGroupSentinel;
  String _query = '';
  final _searchCtrl = TextEditingController();

  /// One list for both presentations: the shell swaps around it, so the scroll
  /// position and the remembered section survive a style switch.
  final _scroll = ScrollController();
  late final _anchor = SettingsScrollAnchor(_scroll);

  @override
  void initState() {
    super.initState();
    _store.changes.addListener(_changed);
    _load();
  }

  Future<void> _load() async {
    await _store.load();
    if (mounted) setState(() => _loading = false);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _store.changes.removeListener(_changed);
    _searchCtrl.dispose();
    _anchor.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _save(List<TextReplacementRule> rules, {bool? enabled}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _store.save(
        enabled: enabled ?? _store.snapshot.enabled,
        rules: rules,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _update(List<TextReplacementRule> rules, {bool? enabled}) async {
    try {
      await _save(rules, enabled: enabled);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    }
  }

  Future<void> _edit([int? index]) async {
    final existing = index == null ? null : _store.snapshot.rules[index];
    final groups = _distinctGroups(_store.snapshot.rules);
    await showDialog<void>(
      context: context,
      builder: (_) => _RuleEditor(
        rule: existing,
        existingGroups: groups,
        onSave: (rule) async {
          final rules = [..._store.snapshot.rules];
          if (index == null) {
            rules.add(rule);
          } else {
            rules[index] = rule;
          }
          await _save(rules);
        },
      ),
    );
  }

  Future<void> _move(int index, int direction) async {
    final rules = [..._store.snapshot.rules];
    final target = index + direction;
    if (target < 0 || target >= rules.length) return;
    final rule = rules.removeAt(index);
    rules.insert(target, rule);
    await _update(rules);
  }

  Future<void> _showImportMenu() async {
    if (_saving) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const ValueKey('replacement-import-dialog'),
        title: const Text('Nhập quy tắc thay thế (tương thích Legado JSON)'),
        children: [
          SimpleDialogOption(
            key: const ValueKey('replacement-import-file'),
            onPressed: () => Navigator.pop(context, 'file'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.upload_file_outlined),
              title: Text('Nhập từ tệp JSON'),
              subtitle: Text(
                'Hỗ trợ mảng Legado ReplaceRule hoặc tệp xuất của ứng dụng này',
              ),
            ),
          ),
          SimpleDialogOption(
            key: const ValueKey('replacement-import-paste'),
            onPressed: () => Navigator.pop(context, 'paste'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.content_paste_outlined),
              title: Text('Dán JSON để nhập'),
              subtitle: Text(
                'Tự động đọc clipboard hoặc dán thủ công JSON quy tắc',
              ),
            ),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'file') {
      await _importFromFile();
    } else if (choice == 'paste') {
      await _importFromPaste();
    }
  }

  Future<void> _importFromFile() async {
    setState(() => _saving = true);
    try {
      final bytes = await _filesChannel.invokeMethod<Uint8List>('openBackup', {
        'maxBytes': TextReplacementCodec.maxImportBytes,
      });
      if (bytes == null || !mounted) return;
      final text = utf8.decode(bytes, allowMalformed: false);
      final outcome = await _store.importJson(text);
      if (!mounted) return;
      _showImportOutcome(outcome);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _importFromPaste() async {
    final result = await showDialog<({String text, bool replaceExisting})>(
      context: context,
      builder: (_) => const _PasteImportDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _saving = true);
    try {
      final outcome = await _store.importJson(
        result.text,
        replaceExisting: result.replaceExisting,
      );
      if (!mounted) return;
      _showImportOutcome(outcome);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showImportOutcome(({int imported, int updated, int skipped}) outcome) {
    final parts = <String>[
      if (outcome.imported > 0) 'Thêm mới ${outcome.imported} mục',
      if (outcome.updated > 0) 'Cập nhật ${outcome.updated} mục',
      if (outcome.skipped > 0)
        'Bỏ qua ${outcome.skipped} mục không tương thích/không hợp lệ',
    ];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Nhập hoàn tất: ${parts.join('，')}')),
    );
  }

  Future<void> _showExportMenu() async {
    if (_saving || _store.snapshot.rules.isEmpty) return;
    final groupFilter = _selectedGroup == _allGroupSentinel
        ? null
        : (_selectedGroup == _ungroupedSentinel ? '' : _selectedGroup);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const ValueKey('replacement-export-dialog'),
        title: Text(
          groupFilter == null
              ? 'Xuất tất cả quy tắc thay thế (Legado JSON)'
              : 'Xuất quy tắc nhóm hiện tại (Legado JSON)',
        ),
        children: [
          SimpleDialogOption(
            key: const ValueKey('replacement-export-file'),
            onPressed: () => Navigator.pop(context, 'file'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.save_alt_outlined),
              title: Text('Lưu thành tệp.json'),
              subtitle: Text('Định dạng mảng Legado ReplaceRule tiêu chuẩn'),
            ),
          ),
          SimpleDialogOption(
            key: const ValueKey('replacement-export-copy'),
            onPressed: () => Navigator.pop(context, 'copy'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.copy_outlined),
              title: Text('Sao chép JSON vào bảng tạm'),
              subtitle: Text('Có thể chia sẻ trực tiếp hoặc nhập vào Legado'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    final json = _store.exportLegadoJson(groupFilter: groupFilter);
    if (choice == 'copy') {
      await Clipboard.setData(ClipboardData(text: json));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã sao chép Legado JSON vào bộ nhớ tạm'),
          ),
        );
      }
      return;
    }
    setState(() => _saving = true);
    try {
      final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
      final saved =
          await _filesChannel.invokeMethod<bool>('saveBackup', {
            'name': 'replaceRule-$stamp.json',
            'bytes': Uint8List.fromList(utf8.encode(json)),
          }) ??
          false;
      if (saved && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã xuất tệp quy tắc thay thế Legado (.json)'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<String> _distinctGroups(List<TextReplacementRule> rules) {
    final seen = <String>{};
    final out = <String>[];
    for (final rule in rules) {
      if (rule.group.isNotEmpty && seen.add(rule.group)) {
        out.add(rule.group);
      }
    }
    return out;
  }

  List<int> _filteredIndices(List<TextReplacementRule> rules) {
    final q = _query.trim().toLowerCase();
    final indices = <int>[];
    for (var i = 0; i < rules.length; i++) {
      final rule = rules[i];
      if (_selectedGroup == _ungroupedSentinel && rule.group.isNotEmpty) {
        continue;
      }
      if (_selectedGroup != _allGroupSentinel &&
          _selectedGroup != _ungroupedSentinel &&
          rule.group != _selectedGroup) {
        continue;
      }
      if (q.isNotEmpty) {
        final haystack =
            '${rule.name}\n${rule.group}\n${rule.pattern}\n${rule.replacement}\n${rule.scope}'
                .toLowerCase();
        if (!haystack.contains(q)) continue;
      }
      indices.add(i);
    }
    return indices;
  }

  @override
  Widget build(BuildContext context) {
    final style = AppUiScope.of(context);
    final classic = style != AppThemeStyle.archive;
    _anchor.track(style);
    final snapshot = _store.snapshot;
    final groups = _distinctGroups(snapshot.rules);
    final hasUngrouped = snapshot.rules.any((r) => r.group.isEmpty);
    if (_selectedGroup != _allGroupSentinel &&
        _selectedGroup != _ungroupedSentinel &&
        !groups.contains(_selectedGroup)) {
      _selectedGroup = _allGroupSentinel;
    }
    final filtered = _filteredIndices(snapshot.rules);
    final headerActions = classic
        ? <Widget>[
            IconButton(
              key: const ValueKey('replacement-import'),
              tooltip: 'Nhập quy tắc thay thế',
              onPressed: _loading || _saving ? null : _showImportMenu,
              icon: const Icon(LucideIcons.upload, size: 19),
            ),
            IconButton(
              key: const ValueKey('replacement-export'),
              tooltip: 'Xuất quy tắc thay thế',
              onPressed: _loading || _saving || snapshot.rules.isEmpty
                  ? null
                  : _showExportMenu,
              icon: const Icon(LucideIcons.download, size: 19),
            ),
          ]
        : <Widget>[
            GlassIconButton(
              key: const ValueKey('replacement-import'),
              icon: CupertinoIcons.arrow_down_doc,
              label: 'Nhập quy tắc thay thế',
              onPressed: _loading || _saving ? null : _showImportMenu,
            ),
            const SizedBox(width: 6),
            GlassIconButton(
              key: const ValueKey('replacement-export'),
              icon: CupertinoIcons.share,
              label: 'Xuất quy tắc thay thế',
              onPressed: _loading || _saving || snapshot.rules.isEmpty
                  ? null
                  : _showExportMenu,
            ),
          ];

    final headerWidgets = <Widget>[
      KeyedSubtree(
        key: _anchor.keyFor('enabled'),
        child: SettingsCard(
          children: [
            SettingsToggleRow(
              key: const ValueKey('replacement-enabled'),
              icon: CupertinoIcons.textformat,
              title: 'Bật thay thế nội dung',
              description: snapshot.rules.isEmpty
                  ? 'Áp dụng cho tất cả truyện, bộ nhớ đệm gốc giữ nguyên'
                  : 'Tổng cộng ${snapshot.rules.length} quy tắc, cache gốc giữ nguyên không đổi',
              value: snapshot.enabled,
              onChanged: _saving
                  ? null
                  : (enabled) => _update(snapshot.rules, enabled: enabled),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      SettingsHint(
        supportsSystemTts
            ? 'Hỗ trợ nhập xuất Legado ReplaceRule JSON, nhóm, phạm vi tác dụng, bật/tắt tiêu đề/nội dung/đọc thành tiếng và khớp xuyên đoạn.'
                  'Chỉnh sửa quy tắc sẽ dừng đọc thành tiếng của hệ thống hiện tại.'
            : 'Hỗ trợ nhập xuất Legado ReplaceRule JSON, nhóm, phạm vi tác dụng, bật/tắt tiêu đề/nội dung và khớp xuyên đoạn.',
      ),
      if (_store.warning case final warning?) ...[
        const SizedBox(height: 8),
        SettingsHint(warning, emphasis: true),
      ],
      if (snapshot.rules.isNotEmpty) ...[
        const SizedBox(height: 12),
        if (groups.isNotEmpty)
          SingleChildScrollView(
            key: const ValueKey('replacement-group-filter'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text('Tất cả (${snapshot.rules.length})'),
                  selected: _selectedGroup == _allGroupSentinel,
                  onSelected: (_) =>
                      setState(() => _selectedGroup = _allGroupSentinel),
                ),
                for (final g in groups) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: ValueKey('replacement-group-$g'),
                    label: Text(g),
                    selected: _selectedGroup == g,
                    onSelected: (_) => setState(() => _selectedGroup = g),
                  ),
                ],
                if (hasUngrouped) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Chưa phân nhóm'),
                    selected: _selectedGroup == _ungroupedSentinel,
                    onSelected: (_) =>
                        setState(() => _selectedGroup = _ungroupedSentinel),
                  ),
                ],
              ],
            ),
          ),
        if (groups.isNotEmpty) const SizedBox(height: 8),
        TextField(
          key: const ValueKey('replacement-search'),
          controller: _searchCtrl,
          decoration: InputDecoration(
            hintText: 'Tìm kiếm tên quy tắc, nhóm, nội dung khớp hoặc phạm vi tác dụng',
            prefixIcon: const Icon(Icons.search, size: 18),
            isDense: true,
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Xóa sạch tìm kiếm',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
      ],
      const SizedBox(height: 12),
    ];

    final listPadding = classic
        ? featurePadding(context)
        : featurePadding(context)
              .copyWith(bottom: MediaQuery.paddingOf(context).bottom + 120);

    return SettingsArchivePage(
      title: 'Thay thế nội dung',
      code: 'SYSTEM / TEXT REPLACEMENT',
      actions: headerActions,
      // Classic pins the add button to the bottom edge like the pre-#291 page;
      // the archive keeps the floating pill inside the body.
      classicBottomBar: classic ? _classicAddBar(context) : null,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              children: [
                Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: classic ? 640 : 760),
                    child: CustomScrollView(
                      key: const ValueKey('text-replacement-list'),
                      controller: _scroll,
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            listPadding.left,
                            listPadding.top,
                            listPadding.right,
                            0,
                          ),
                          sliver: SliverList.list(children: headerWidgets),
                        ),
                        if (snapshot.rules.isEmpty)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              listPadding.left,
                              0,
                              listPadding.right,
                              listPadding.bottom,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: KeyedSubtree(
                                key: _anchor.keyFor('rules'),
                                child: const SettingsNotice(
                                  icon: CupertinoIcons.doc_text,
                                  classicIcon: LucideIcons.file_text,
                                  title: 'Chưa có quy tắc thay thế',
                                  message: 'Nhấn “Thêm quy tắc” ở dưới để thêm một quy tắc, hoặc nhấn góc trên bên phải để nhập Legado JSON.',
                                ),
                              ),
                            ),
                          )
                        else if (filtered.isEmpty)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              listPadding.left,
                              0,
                              listPadding.right,
                              listPadding.bottom,
                            ),
                            sliver: const SliverToBoxAdapter(
                              child: SettingsNotice(
                                icon: CupertinoIcons.search,
                                classicIcon: LucideIcons.search,
                                title: 'Không có quy tắc nào khớp',
                                message: 'Thử từ khóa khác hoặc chuyển sang tất cả nhóm.',
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              listPadding.left,
                              0,
                              listPadding.right,
                              listPadding.bottom,
                            ),
                            sliver: SliverList.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, pos) {
                                final originalIndex = filtered[pos];
                                final rule = snapshot.rules[originalIndex];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: SettingsCard(
                                    children: [
                                      KeyedSubtree(
                                        key: _anchor.keyFor('rule-${rule.id}'),
                                        child: _ruleBlock(
                                          originalIndex,
                                          rule,
                                          classic: classic,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (!classic)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                        child: Center(
                          child: GlassPillButton(
                            key: const ValueKey('replacement-add'),
                            icon: CupertinoIcons.add,
                            label: 'Thêm quy tắc',
                            onPressed: _loading || _saving ? null : _edit,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  /// Classic fixed action bar (pre-#291 layout). The archive keeps the pill.
  Widget _classicAddBar(BuildContext context) {
    final palette = HomePalette.of(context);
    return SafeArea(
      top: false,
      child: Container(
        color: palette.canvas,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SettingsAction(
          key: const ValueKey('replacement-add'),
          label: 'Thêm quy tắc',
          icon: LucideIcons.plus,
          style: SettingsActionStyle.filled,
          expand: true,
          onPressed: _loading || _saving ? null : _edit,
        ),
      ),
    );
  }

  String _ruleMetaSummary(TextReplacementRule rule) {
    final tags = <String>[
      if (rule.group.isNotEmpty) 'Nhóm:${rule.group}',
      if (rule.isRegex) 'Regex' else 'Văn bản thường',
      if (rule.scopeTitle) 'Tiêu đề',
      if (rule.scopeContent) 'Nội dung chính',
      if (rule.scopeTts) 'Đọc thành tiếng',
      if (rule.crossParagraph) 'Xuyên đoạn',
      if (rule.scope.isNotEmpty) 'Tác dụng:${rule.scope}',
      if (rule.excludeScope.isNotEmpty) 'Loại trừ:${rule.excludeScope}',
    ];
    final targetText = rule.replacement.isEmpty
        ? '(đã xóa)'
        : rule.replacement.replaceAll('\n', '↵');
    return '${tags.join(' · ')}\n${rule.pattern} → $targetText';
  }

  Widget _ruleBlock(int i, TextReplacementRule rule, {required bool classic}) {
    final palette = HomePalette.of(context);
    final enabledToggle = classic
        ? SettingsSwitch(
            value: rule.enabled,
            semanticLabel: 'Quy tắc ${i + 1} đã bật',
            onChanged: _saving
                ? null
                : (value) => _updateRule(i, rule, enabled: value),
          )
        : GlassControls.toggle(
            context,
            value: rule.enabled,
            semanticLabel: 'Quy tắc ${i + 1} đã bật',
            onChanged: _saving
                ? null
                : (value) => _updateRule(i, rule, enabled: value),
          );
    final actions = classic
        ? Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                key: ValueKey('replacement-up-$i'),
                tooltip: 'Di chuyển lên',
                color: palette.muted,
                onPressed: _saving || i == 0 ? null : () => _move(i, -1),
                icon: const Icon(LucideIcons.arrow_up, size: 18),
              ),
              IconButton(
                key: ValueKey('replacement-down-$i'),
                tooltip: 'Di chuyển xuống',
                color: palette.muted,
                onPressed: _saving || i == _store.snapshot.rules.length - 1
                    ? null
                    : () => _move(i, 1),
                icon: const Icon(LucideIcons.arrow_down, size: 18),
              ),
              IconButton(
                key: ValueKey('replacement-delete-$i'),
                tooltip: 'Xóa',
                color: palette.muted,
                onPressed: _saving
                    ? null
                    : () => _update([..._store.snapshot.rules]..removeAt(i)),
                icon: const Icon(LucideIcons.trash, size: 18),
              ),
            ],
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              GlassIconButton(
                key: ValueKey('replacement-up-$i'),
                icon: CupertinoIcons.chevron_up,
                label: 'Di chuyển lên',
                onPressed: _saving || i == 0 ? null : () => _move(i, -1),
              ),
              const SizedBox(width: 4),
              GlassIconButton(
                key: ValueKey('replacement-down-$i'),
                icon: CupertinoIcons.chevron_down,
                label: 'Di chuyển xuống',
                onPressed: _saving || i == _store.snapshot.rules.length - 1
                    ? null
                    : () => _move(i, 1),
              ),
              const SizedBox(width: 4),
              GlassIconButton(
                key: ValueKey('replacement-delete-$i'),
                icon: CupertinoIcons.trash,
                label: 'Xóa',
                onPressed: _saving
                    ? null
                    : () => _update([..._store.snapshot.rules]..removeAt(i)),
              ),
            ],
          );
    final subtitle = _ruleMetaSummary(rule);
    if (classic) {
      return Column(
        children: [
          SettingsRow(
            key: ValueKey('replacement-edit-$i'),
            title: rule.displayName,
            subtitle: subtitle,
            trailing: enabledToggle,
            onTap: _saving ? null : () => _edit(i),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: actions,
          ),
        ],
      );
    }
    return Column(
      children: [
        JellyTapSurface(
          key: ValueKey('replacement-edit-$i'),
          onTap: _saving ? null : () => _edit(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(
                        rule.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 5),
                      AppText(
                        subtitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                enabledToggle,
              ],
            ),
          ),
        ),
        actions,
      ],
    );
  }

  /// Toggle one rule's enabled flag while preserving all Legado/fqapp fields.
  void _updateRule(
    int index,
    TextReplacementRule rule, {
    required bool enabled,
  }) {
    final rules = [..._store.snapshot.rules];
    rules[index] = rule.copyWith(enabled: enabled);
    _update(rules);
  }
}

String _errorText(Object error) => error is FormatException
    ? error.message
    : 'Lưu quy tắc thay thế thất bại, vui lòng thử lại';

class _PasteImportDialog extends StatefulWidget {
  const _PasteImportDialog();

  @override
  State<_PasteImportDialog> createState() => _PasteImportDialogState();
}

class _PasteImportDialogState extends State<_PasteImportDialog> {
  final _ctrl = TextEditingController();
  bool _replaceExisting = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text;
      if (text != null && text.isNotEmpty && mounted) {
        setState(() => _ctrl.text = text);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Dán JSON quy tắc thay thế'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('replacement-import-json-input'),
              controller: _ctrl,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'Mảng JSON Legado ReplaceRule hoặc một quy tắc',
                hintText: '[{"name":"去广告","pattern":"...","replacement":""}]',
                alignLabelWithHint: true,
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('replacement-import-read-clipboard'),
                onPressed: _pasteClipboard,
                icon: const Icon(Icons.content_paste_outlined, size: 16),
                label: const Text('Dán từ bảng tạm'),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _replaceExisting,
              onChanged: (v) => setState(() => _replaceExisting = v ?? false),
              title: const Text(
                'Ghi đè quy tắc hiện có (mặc định hợp nhất tăng dần)',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Hủy'),
      ),
      FilledButton(
        key: const ValueKey('replacement-import-confirm'),
        onPressed: () => Navigator.pop(context, (
          text: _ctrl.text,
          replaceExisting: _replaceExisting,
        )),
        child: const Text('Nhập'),
      ),
    ],
  );
}

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({
    this.rule,
    required this.existingGroups,
    required this.onSave,
  });
  final TextReplacementRule? rule;
  final List<String> existingGroups;
  final Future<void> Function(TextReplacementRule) onSave;
  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final _name = TextEditingController(text: widget.rule?.name ?? '');
  late final _group = TextEditingController(text: widget.rule?.group ?? '');
  late final _pattern = TextEditingController(text: widget.rule?.pattern ?? '');
  late final _value = TextEditingController(
    text: widget.rule?.replacement ?? '',
  );
  late final _scope = TextEditingController(text: widget.rule?.scope ?? '');
  late final _excludeScope = TextEditingController(
    text: widget.rule?.excludeScope ?? '',
  );
  late final _timeout = TextEditingController(
    text:
        '${widget.rule?.timeoutMillisecond ?? TextReplacementRule.defaultTimeoutMillisecond}',
  );
  final _sample = TextEditingController();
  late bool _regex = widget.rule?.isRegex ?? false;
  late bool _scopeTitle = widget.rule?.scopeTitle ?? false;
  late bool _scopeContent = widget.rule?.scopeContent ?? true;
  late bool _scopeTts = widget.rule?.scopeTts ?? true;
  late bool _crossParagraph = widget.rule?.crossParagraph ?? false;
  late bool _advancedExpanded =
      (widget.rule?.name.isNotEmpty ?? false) ||
      (widget.rule?.group.isNotEmpty ?? false) ||
      (widget.rule?.scope.isNotEmpty ?? false) ||
      (widget.rule?.excludeScope.isNotEmpty ?? false);
  late final String _id =
      widget.rule?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
  bool _busy = false;
  String? _error, _preview;
  TextReplacementCancellation? _cancellation;

  TextReplacementRule get _rule {
    final parsedTimeout =
        int.tryParse(_timeout.text.trim()) ??
        TextReplacementRule.defaultTimeoutMillisecond;
    return TextReplacementRule(
      id: _id,
      name: _name.text.trim(),
      group: _group.text.trim(),
      pattern: _pattern.text,
      replacement: _value.text,
      scope: _scope.text.trim(),
      excludeScope: _excludeScope.text.trim(),
      scopeTitle: _scopeTitle,
      scopeContent: _scopeContent,
      scopeTts: _scopeTts,
      crossParagraph: _crossParagraph,
      isRegex: _regex,
      enabled: widget.rule?.enabled ?? true,
      timeoutMillisecond: parsedTimeout.clamp(
        TextReplacementRule.minTimeoutMillisecond,
        TextReplacementRule.maxTimeoutMillisecond,
      ),
      order: widget.rule?.order ?? 0,
    );
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _name.dispose();
    _group.dispose();
    _pattern.dispose();
    _value.dispose();
    _scope.dispose();
    _excludeScope.dispose();
    _timeout.dispose();
    _sample.dispose();
    super.dispose();
  }

  Future<void> _run({required bool preview}) async {
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      final rule = _rule;
      await TextReplacementEngine.instance.validateRule(rule);
      if (!mounted) return;
      if (preview) {
        _cancellation = TextReplacementCancellation();
        final previewRule = rule.copyWith(
          enabled: true,
          scope: '',
          excludeScope: '',
          scopeContent: true,
        );
        final result = await TextReplacementEngine.instance.transform(
          source: ChapterContent.fromPlainText(_sample.text),
          chapterTitle: '',
          snapshot: TextReplacementSnapshot(
            enabled: true,
            rules: [previewRule],
          ),
          cancellation: _cancellation,
          includeTitle: false,
        );
        if (result.error != null) throw FormatException(result.error!);
        if (mounted) {
          final lines = result.content.blocks
              .whereType<ChapterParagraph>()
              .map((p) => p.text)
              .where((line) => !rule.crossParagraph || line.isNotEmpty)
              .join('\n');
          setState(() => _preview = lines);
        }
      } else {
        await widget.onSave(rule);
        if (mounted) Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.rule == null ? 'Thêm quy tắc' : 'Sửa quy tắc'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('replacement-pattern'),
              controller: _pattern,
              enabled: !_busy,
              maxLength: 2048,
              decoration: const InputDecoration(labelText: 'Nội dung khớp'),
            ),
            TextField(
              key: const ValueKey('replacement-value'),
              controller: _value,
              enabled: !_busy,
              maxLines: _crossParagraph ? 3 : 1,
              maxLength: 2048,
              decoration: InputDecoration(
                labelText: 'Nội dung thay thế',
                helperText: _crossParagraph
                    ? 'Để trống nghĩa là xóa; chế độ xuyên đoạn hỗ trợ xuống dòng'
                    : 'Để trống nghĩa là xóa văn bản khớp',
              ),
            ),
            _toggleRow(
              context,
              key: const ValueKey('replacement-toggle-regex'),
              label: 'Sử dụng biểu thức chính quy',
              value: _regex,
              onChanged: (v) => setState(() => _regex = v),
            ),
            if (_regex)
              const Padding(
                padding: EdgeInsets.only(bottom: 4),
                child: Text(
                  r'Hỗ trợ biểu thức chính quy Dart và cờ tiền tố (?i)/(?m)/(?s), thay thế hỗ trợ $0…$99 và $$.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                FilterChip(
                  key: const ValueKey('replacement-toggle-title'),
                  label: const Text('Tiêu đề'),
                  selected: _scopeTitle,
                  onSelected: _busy
                      ? null
                      : (v) => setState(() => _scopeTitle = v),
                ),
                FilterChip(
                  key: const ValueKey('replacement-toggle-content'),
                  label: const Text('Nội dung chính'),
                  selected: _scopeContent,
                  onSelected: _busy
                      ? null
                      : (v) => setState(() => _scopeContent = v),
                ),
                FilterChip(
                  key: const ValueKey('replacement-toggle-tts'),
                  label: const Text('Đọc thành tiếng'),
                  selected: _scopeTts,
                  onSelected: _busy
                      ? null
                      : (v) => setState(() => _scopeTts = v),
                ),
                FilterChip(
                  key: const ValueKey('replacement-toggle-cross'),
                  label: const Text('Xuyên đoạn'),
                  selected: _crossParagraph,
                  onSelected: _busy
                      ? null
                      : (v) => setState(() => _crossParagraph = v),
                ),
              ],
            ),
            TextField(
              controller: _sample,
              enabled: !_busy,
              maxLines: 3,
              maxLength: 10000,
              decoration: const InputDecoration(labelText: 'Văn bản kiểm tra'),
            ),
            TextButton(
              onPressed: _busy ? null : () => _run(preview: true),
              child: const Text('Xem trước quy tắc này'),
            ),
            if (_preview != null)
              SelectableText(
                _preview!.isEmpty ? '(kết quả thay thế trống)' : _preview!,
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(
                  color: AppUiScope.isClassic(context)
                      ? HomePalette.of(context).accentText
                      : Theme.of(context).colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
            TextButton.icon(
              key: const ValueKey('replacement-advanced-toggle'),
              onPressed: () =>
                  setState(() => _advancedExpanded = !_advancedExpanded),
              icon: Icon(
                _advancedExpanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
              ),
              label: const Text('Cài đặt tên, nhóm và phạm vi'),
            ),
            if (_advancedExpanded) ...[
              TextField(
                key: const ValueKey('replacement-name'),
                controller: _name,
                enabled: !_busy,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Tên quy tắc (tùy chọn)',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const ValueKey('replacement-group'),
                controller: _group,
                enabled: !_busy,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Nhóm (tùy chọn, ví dụ Làm sạch / Lỗi chính tả)',
                  counterText: '',
                ),
              ),
              if (widget.existingGroups.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final g in widget.existingGroups.take(8))
                      ActionChip(
                        label: Text(g, style: const TextStyle(fontSize: 12)),
                        onPressed: _busy
                            ? null
                            : () => setState(() => _group.text = g),
                      ),
                  ],
                ),
              ],
              TextField(
                key: const ValueKey('replacement-scope'),
                controller: _scope,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Phạm vi tác dụng (tùy chọn)',
                  helperText: 'Để trống áp dụng cho mọi sách; nhiều tên sách/ID/nguồn cách nhau bằng dấu phẩy',
                ),
              ),
              TextField(
                key: const ValueKey('replacement-exclude-scope'),
                controller: _excludeScope,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Phạm vi loại trừ (tùy chọn)',
                  helperText:
                      'Sách thuộc phạm vi loại trừ sẽ bỏ qua quy tắc này',
                ),
              ),
              TextField(
                key: const ValueKey('replacement-timeout'),
                controller: _timeout,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Thời gian chờ (mili giây, 100–30000)',
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Hủy'),
      ),
      FilledButton(
        onPressed: _busy ? null : () => _run(preview: false),
        child: const Text('Lưu'),
      ),
    ],
  );

  Widget _toggleRow(
    BuildContext context, {
    Key? key,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final classic = AppUiScope.isClassic(context);
    final handler = _busy ? null : onChanged;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: classic
                    ? HomePalette.of(context).ink
                    : Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
          if (classic)
            SettingsSwitch(
              key: key,
              value: value,
              semanticLabel: label,
              onChanged: handler,
            )
          else
            GlassControls.toggle(
              context,
              key: key,
              value: value,
              semanticLabel: label,
              onChanged: handler,
            ),
        ],
      ),
    );
  }
}
