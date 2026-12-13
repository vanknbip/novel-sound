import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/legado_book_source.dart';
import '../services/legado_book_service.dart';
import '../services/legado_source_io.dart';
import '../services/legado_source_store.dart';

/// Optional custom validator callback so Stage 2's full rule/JS engine can plug
/// directly into batch validation while Stage 1 provides real HTTP reachability
/// & rule-structure verification out of the box.
typedef LegadoSourceValidator = Future<LegadoSourceCheckResult> Function(
  LegadoBookSource source,
);

/// Book Source Manager for Legado JSON book sources:
/// - Import via File / Clipboard / URL / QR Code Image
/// - Export via File / Clipboard / QR Code
/// - Filter by search query & group chips
/// - Enable / disable, edit group, clear per-source isolated session/cookies
/// - Batch validate invalid sources with progress & one-tap disable/delete
class LegadoSourceManagerPage extends StatefulWidget {
  const LegadoSourceManagerPage({super.key, this.validator});

  final LegadoSourceValidator? validator;

  @override
  State<LegadoSourceManagerPage> createState() =>
      _LegadoSourceManagerPageState();
}

class _LegadoSourceManagerPageState extends State<LegadoSourceManagerPage> {
  final _store = LegadoSourceStore.instance;
  final _searchCtrl = TextEditingController();

  String _selectedGroup = 'Tất cả';
  bool _checking = false;
  int _checkedCount = 0;
  int _checkTotal = 0;
  int _failedCount = 0;
  String? _statusBanner;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onChanged);
    unawaited(_store.init());
  }

  @override
  void dispose() {
    _store.removeListener(_onChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  List<LegadoBookSource> get _filteredSources {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _store.sources
        .where((s) {
          if (_selectedGroup == 'Đã bật' && !s.enabled) return false;
          if (_selectedGroup == 'Đã tắt' && s.enabled) return false;
          if (_selectedGroup != 'Tất cả' &&
              _selectedGroup != 'Đã bật' &&
              _selectedGroup != 'Đã tắt' &&
              !s.groups.contains(_selectedGroup)) {
            return false;
          }
          if (q.isEmpty) return true;
          return s.bookSourceName.toLowerCase().contains(q) ||
              s.bookSourceUrl.toLowerCase().contains(q) ||
              s.bookSourceGroup.toLowerCase().contains(q);
        })
        .toList(growable: false);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _importList(
    List<LegadoBookSource> sources,
    String channel,
  ) async {
    final res = await _store.upsertAll(sources);
    if (!mounted) return;
    setState(() {
      _statusBanner =
          'Nhập qua $channel hoàn tất: thêm ${res.added}, cập nhật ${res.updated} (tổng ${sources.length} nguồn truyện)';
    });
  }

  Future<void> _importFromFile() async {
    try {
      const group = XTypeGroup(
        label: 'Nguồn truyện Legado JSON',
        extensions: ['json', 'txt'],
      );
      final file = await openFile(acceptedTypeGroups: [group]);
      if (file == null || !mounted) return;
      final list = await LegadoSourceIo.importFromFile(file.path);
      await _importList(list, 'Tệp cục bộ');
    } catch (e) {
      _snack('Nhập tệp thất bại: $e');
    }
  }

  Future<void> _importFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (text.trim().isEmpty) {
        _snack('Bảng tạm trống');
        return;
      }
      final list = await LegadoSourceIo.importFromTextOrUrl(text);
      await _importList(list, 'Bảng tạm');
    } catch (e) {
      _snack('Nhập từ bảng tạm thất bại: $e');
    }
  }

  Future<void> _importFromUrlDialog() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nhập nguồn truyện Legado từ URL mạng'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https://raw.githubusercontent.com/.../shuyuan',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Nhập'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    try {
      setState(() => _statusBanner = 'Đang kéo nguồn truyện từ mạng...');
      final list = await LegadoSourceIo.importFromUrl(url);
      await _importList(list, 'URL mạng');
    } catch (e) {
      if (mounted) setState(() => _statusBanner = null);
      _snack('Nhập URL thất bại: $e');
    }
  }

  Future<void> _importFromQrImage() async {
    try {
      const group = XTypeGroup(
        label: 'Ảnh mã QR nguồn truyện',
        extensions: ['png', 'jpg', 'jpeg', 'webp'],
      );
      final file = await openFile(acceptedTypeGroups: [group]);
      if (file == null || !mounted) return;
      final list = await LegadoSourceIo.importFromQrImageFile(file.path);
      await _importList(list, 'Ảnh mã QR');
    } catch (e) {
      _snack('Phân tích mã QR thất bại: $e');
    }
  }

  Future<void> _exportAllToClipboard() async {
    final targets = _filteredSources;
    if (targets.isEmpty) {
      _snack('Danh sách hiện tại không có nguồn truyện nào để xuất');
      return;
    }
    final json = LegadoSourceIo.exportToJsonString(targets);
    await Clipboard.setData(ClipboardData(text: json));
    _snack(
      'Đã sao chép JSON của ${targets.length} nguồn truyện vào bộ nhớ tạm',
    );
  }

  Future<void> _exportAllToFile() async {
    final targets = _filteredSources;
    if (targets.isEmpty) {
      _snack('Danh sách hiện tại không có nguồn truyện nào để xuất');
      return;
    }
    try {
      final loc = await getSaveLocation(suggestedName: 'legado_sources.json');
      if (loc == null || !mounted) return;
      await LegadoSourceIo.exportToFile(targets, loc.path);
      _snack('Đã xuất ${targets.length} nguồn truyện tới ${loc.path}');
    } catch (e) {
      _snack('Xuất tệp thất bại: $e');
    }
  }

  void _showQrExportDialog(LegadoBookSource source) {
    String payload;
    try {
      payload = LegadoSourceIo.buildQrPayload(source);
    } catch (e) {
      _snack(e.toString());
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${source.bookSourceName} · Chia sẻ mã QR'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(
                data: payload,
                version: QrVersions.auto,
                size: 220,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Có thể chụp màn hình chia sẻ, và trên thiết bị khác nhận diện nhập qua 「Nhập → Ảnh mã QR」.',
              style: Theme.of(ctx).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: payload));
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('Đã đồng thời sao chép JSON nguồn truyện vào bộ nhớ tạm');
            },
            child: const Text('Sao chép JSON'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Future<void> _runBatchValidation() async {
    final targets = _filteredSources;
    if (targets.isEmpty) {
      _snack('Không có nguồn truyện nào để kiểm tra');
      return;
    }
    setState(() {
      _checking = true;
      _checkedCount = 0;
      _checkTotal = targets.length;
      _failedCount = 0;
      _statusBanner = null;
    });
    final validator =
        widget.validator ?? LegadoBookService.instance.validateSource;
    for (final src in targets) {
      if (!mounted) return;
      final res = await validator(src);
      await _store.recordCheckResult(res);
      if (!mounted) return;
      setState(() {
        _checkedCount++;
        if (!res.ok) _failedCount++;
      });
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _statusBanner =
          'Kiểm tra hàng loạt hoàn tất: tổng $_checkTotal, khả dụng ${_checkTotal - _failedCount}, hết hiệu lực $_failedCount';
    });
  }

  Future<void> _editGroupDialog(LegadoBookSource source) async {
    final ctrl = TextEditingController(text: source.bookSourceGroup);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Chỉnh sửa nhóm · ${source.bookSourceName}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Nhiều nhóm ngăn cách bằng dấu phẩy, ví dụ: Tuyển chọn,Tiểu thuyết',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated == null) return;
    await _store.setGroup(source.bookSourceUrl, updated);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = _filteredSources;
    final groups = <String>['Tất cả', 'Đã bật', 'Đã tắt', ..._store.allGroups];
    if (!groups.contains(_selectedGroup)) {
      _selectedGroup = 'Tất cả';
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('Nguồn truyện Legado (${_store.sources.length})'),
        actions: [
          IconButton(
            tooltip: 'Kiểm tra hàng loạt nguồn hết hiệu lực',
            onPressed: _checking ? null : _runBatchValidation,
            icon: const Icon(Icons.fact_check_outlined),
          ),
          PopupMenuButton<String>(
            tooltip: 'Nhập nguồn truyện',
            icon: const Icon(Icons.add),
            onSelected: (v) {
              if (v == 'file') _importFromFile();
              if (v == 'clipboard') _importFromClipboard();
              if (v == 'url') _importFromUrlDialog();
              if (v == 'qr') _importFromQrImage();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'file',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.folder_open),
                  title: Text('Nhập tệp cục bộ (.json)'),
                ),
              ),
              PopupMenuItem(
                value: 'clipboard',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.content_paste),
                  title: Text('Nhập từ bảng tạm (JSON / URL)'),
                ),
              ),
              PopupMenuItem(
                value: 'url',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.link),
                  title: Text('Nhập từ URL mạng'),
                ),
              ),
              PopupMenuItem(
                value: 'qr',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.qr_code_scanner),
                  title: Text('Nhập ảnh mã QR'),
                ),
              ),
            ],
          ),
          PopupMenuButton<String>(
            tooltip: 'Thêm thao tác',
            onSelected: (v) async {
              if (v == 'export_clipboard') {
                await _exportAllToClipboard();
              } else if (v == 'export_file') {
                await _exportAllToFile();
              } else if (v == 'disable_failed') {
                final n = await _store.disableFailedSources();
                _snack(
                  n > 0
                      ? 'Đã tắt $n nguồn truyện không hợp lệ và đưa vào nhóm 「Không hợp lệ」'
                      : 'Chưa có nguồn truyện hỏng đã xác minh',
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'export_clipboard',
                child: Text('Xuất danh sách hiện tại vào bộ nhớ tạm'),
              ),
              PopupMenuItem(
                value: 'export_file',
                child: Text('Xuất danh sách hiện tại thành tệp JSON'),
              ),
              PopupMenuItem(
                value: 'disable_failed',
                child: Text('Tắt nguồn lỗi bằng một chạm'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_checking)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: _checkTotal > 0 ? _checkedCount / _checkTotal : null,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Đang kiểm tra hàng loạt nguồn truyện: $_checkedCount / $_checkTotal (hỏng $_failedCount)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          if (_statusBanner != null)
            MaterialBanner(
              content: Text(_statusBanner!),
              actions: [
                if (_failedCount > 0)
                  TextButton(
                    onPressed: () async {
                      final n = await _store.disableFailedSources();
                      _snack('Đã tắt $n nguồn truyện không hợp lệ');
                    },
                    child: const Text('Tắt nguồn đã hỏng'),
                  ),
                TextButton(
                  onPressed: () => setState(() => _statusBanner = null),
                  child: const Text('Đóng'),
                ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 20),
                hintText: 'Lọc theo tên nguồn truyện, tên miền hoặc nhóm',
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              scrollDirection: Axis.horizontal,
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final g = groups[i];
                return ChoiceChip(
                  label: Text(g),
                  selected: _selectedGroup == g,
                  onSelected: (_) => setState(() => _selectedGroup = g),
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.library_books_outlined,
                            size: 48,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Chưa nhập nguồn truyện Legado JSON\nNhấn 「+」 ở góc trên bên phải để nhập qua tệp, bộ nhớ tạm, URL hoặc ảnh mã QR',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _importFromUrlDialog,
                                icon: const Icon(Icons.link),
                                label: const Text('Nhập từ URL mạng'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _importFromClipboard,
                                icon: const Icon(Icons.content_paste),
                                label: const Text('Nhập từ bảng tạm'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, idx) {
                      final src = items[idx];
                      final check = _store.checkResultOf(src.bookSourceUrl);
                      return Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      src.bookSourceName,
                                      style: Theme.of(ctx)
                                          .textTheme
                                          .titleMedium,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (check != null)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Chip(
                                        visualDensity: VisualDensity.compact,
                                        backgroundColor: check.ok
                                            ? Colors.green.withValues(
                                                alpha: 0.15,
                                              )
                                            : Colors.red.withValues(
                                                alpha: 0.15,
                                              ),
                                        label: Text(
                                          check.ok
                                              ? 'Khả dụng ${check.elapsedMs}ms'
                                              : 'Không hợp lệ',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: check.ok
                                                ? Colors.green.shade800
                                                : Colors.red.shade800,
                                          ),
                                        ),
                                      ),
                                    ),
                                  Switch(
                                    value: src.enabled,
                                    onChanged: (v) =>
                                        _store.setEnabled(src.bookSourceUrl, v),
                                  ),
                                ],
                              ),
                              Text(
                                '${src.bookSourceUrl} · ${src.typeLabel}'
                                '${src.bookSourceGroup.isEmpty ? '' : ' · ${src.bookSourceGroup}'}',
                                style: Theme.of(ctx).textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (check != null && !check.ok)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Kiểm tra thất bại (${check.stage}): ${check.message}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.red.shade700,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton.icon(
                                    onPressed: () => _editGroupDialog(src),
                                    icon: const Icon(
                                      Icons.label_outline,
                                      size: 16,
                                    ),
                                    label: const Text('Nhóm'),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _showQrExportDialog(src),
                                    icon: const Icon(Icons.qr_code, size: 16),
                                    label: const Text('Mã QR'),
                                  ),
                                  PopupMenuButton<String>(
                                    tooltip: 'Thao tác nguồn truyện',
                                    onSelected: (act) async {
                                      if (act == 'copy') {
                                        final j =
                                            LegadoSourceIo.exportToJsonString([
                                              src,
                                            ]);
                                        await Clipboard.setData(
                                          ClipboardData(text: j),
                                        );
                                        _snack(
                                          'Đã sao chép JSON 「${src.bookSourceName}」',
                                        );
                                      } else if (act == 'clear_session') {
                                        await _store.clearSourceSession(
                                          src.sourceKey,
                                        );
                                        _snack(
                                          'Đã xóa Cookie độc lập và trạng thái đăng nhập của 「${src.bookSourceName}」',
                                        );
                                      } else if (act == 'delete') {
                                        await _store.remove(src.bookSourceUrl);
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'copy',
                                        child: Text('Sao chép JSON'),
                                      ),
                                      PopupMenuItem(
                                        value: 'clear_session',
                                        child: Text(
                                          'Xóa trạng thái đăng nhập riêng và Cookie',
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text('Xóa nguồn truyện'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
