// Two presentations, one import pipeline.
//
// Archive keeps the Wenku8 rev ebcd7f1 `ArchiveFeaturePage` shell from #291
// (`ArchiveSection` + `ContentPanel` + `GlassTextButton`, inline busy panel);
// classic restores the pre-#291 layout from fqapp-backup@f329399
// (`DataTransferHeader` + `SettingsGroupCard` rows + fixed bottom action bar).
//
// fqapp's 番茄 login / capture / preview / merge services, the private capture
// cache, the raw-data export and the error mapping are shared by both. No
// legacy-save directory picker is rendered: fqapp imports 番茄 data instead.
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/fanqie_library_capture.dart';
import '../services/backend_transport.dart';
import '../services/fanqie_history_import_service.dart';
import '../services/fanqie_library_capture_service.dart';
import '../services/app_theme_style.dart';
import '../services/fanqie_library_import_service.dart';
import '../services/linux_platform.dart';
import '../widgets/app_ui/app_ui_scope.dart';
import '../widgets/data_transfer_widgets.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_adaptive.dart';
import '../widgets/settings/settings_archive_page.dart';
import '../widgets/settings/settings_scroll_anchor.dart';
import '../widgets/wenku/wenku_ui.dart';

class FanqieHistoryImportPage extends StatefulWidget {
  const FanqieHistoryImportPage({super.key, this.collector});

  /// Test seam for the capture service. Production leaves it null and uses the
  /// native login + local backend; the page's progress/cancel wiring is the
  /// same service API either way.
  @visibleForTesting
  final FanqieLibraryCaptureService? collector;

  @override
  State<FanqieHistoryImportPage> createState() =>
      _FanqieHistoryImportPageState();
}

class _FanqieHistoryImportPageState extends State<FanqieHistoryImportPage> {
  final _service = FanqieHistoryImportService();
  late final _collector = widget.collector ?? FanqieLibraryCaptureService();
  FanqieLibraryCapture? _capture;
  final _libraryImporter = FanqieLibraryImportService();
  FanqieImportPreview? _libraryPreview;
  String? _captureProgress;
  BackendRequest? _request;
  bool _error = false;
  bool _loadingLatest = true;
  String _previewSource = 'Thu thập gần đây';
  bool _busy = false;
  String? _message;

  /// Expanded state of the capture details block; the page owns it so a shell
  /// switch or a scroll-out does not collapse the block.
  bool _captureExpanded = false;
  final _previewKey = GlobalKey();
  final _messageKey = GlobalKey();

  /// One list for both presentations, so the shell switch keeps the scroll
  /// position and the visible section can be re-anchored.
  final _scroll = ScrollController();
  late final _anchor = SettingsScrollAnchor(_scroll);

  @override
  void initState() {
    super.initState();
    if (isLinuxDesktop) {
      _loadingLatest = false;
    } else {
      unawaited(_loadLatest());
    }
  }

  @override
  void dispose() {
    _cancelRead();
    _anchor.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _cancelRead() {
    if (_request == null) return;
    _request!.cancel();
    unawaited(_service.cancelLogin());
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = switch (error) {
          FormatException() => error.message,
          BackendRequestAborted() => 'Đọc đã hủy, chưa nhập vào máy này',
          MissingPluginException() =>
            isLinuxDesktop
                ? 'Môi trường hiện tại không thể chọn tệp, hãy kiểm tra bộ chọn tệp desktop rồi thử lại'
                : 'Môi trường hiện tại không hỗ trợ thao tác này, hãy dùng ứng dụng Android',
          // Never display raw platform/network exceptions containing account data.
          PlatformException() =>
            isLinuxDesktop ? 'Thao tác tệp chưa hoàn thành, vui lòng thử lại' : 'Thao tác đăng nhập hoặc file chưa hoàn tất, vui lòng thử lại',
          _ =>
            isLinuxDesktop
                ? 'Đọc hoặc nhập tệp chưa hoàn thành, vui lòng kiểm tra tệp rồi thử lại. Nếu đang gộp, một số bản ghi có thể đã được ghi, có thể nhập lại.'
                : 'Thao tác chưa hoàn thành, hãy kiểm tra mạng rồi thử lại. Nếu đang gộp, một số bản ghi có thể đã ghi, có thể nhập lại.',
        };
      });
    } finally {
      _request = null;
      if (mounted) {
        setState(() {
          _busy = false;
          _captureProgress = null;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final target =
              (_message != null ? _messageKey : _previewKey).currentContext;
          if (target != null) {
            unawaited(
              Scrollable.ensureVisible(
                target,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                alignment: .1,
              ),
            );
          }
        });
      }
    }
  }

  Future<void> _collect() => _run(() async {
    setState(() {
      _libraryPreview = null;
      _captureProgress =
          'Đang chờ bạn hoàn tất đăng nhập trên trang chính thức';
    });
    final request = BackendRequest();
    _request = request;
    final scheme = Theme.of(context).colorScheme;
    final capture = await _collector.collect(
      request,
      (message) {
        if (mounted) setState(() => _captureProgress = message);
      },
      dark: scheme.brightness == Brightness.dark,
      // Read the app-level e-ink flag, not the page's WenkuAppearance: this
      // State sits above the ArchiveFeaturePage/WenkuScope that registers the
      // extension, and the native login page needs the real global setting.
      eink: HomePalette.of(context).eink,
    );
    if (mounted) {
      setState(() {
        if (capture != null) _capture = capture;
        _captureProgress = null;
      });
    }
    if (capture == null || capture.sources.isEmpty) {
      if (mounted)
        setState(() => _message = 'Thu thập đã hủy, chưa lưu tệp mới');
      return;
    }
    // Keep the in-memory result available for export even if private storage
    // fails. A partial capture is useful evidence and never merges itself.
    try {
      final saved = await _collector.save(capture);
      if (mounted) {
        setState(
          () => _message = saved
              ? 'Dữ liệu kệ sách đã lưu, phân tích xong có thể xem trước và nhập'
              : 'Lưu trên máy này chưa hoàn tất, dữ liệu hiện tại vẫn có thể xuất',
        );
      }
    } on PlatformException {
      if (mounted)
        setState(
          () => _message =
              'Lưu trên máy này thất bại, dữ liệu hiện tại vẫn có thể xuất',
        );
    }
  });

  Future<void> _pick() => _run(() async {
    setState(() => _libraryPreview = null);
    final preview = await _service.pickFile();
    if (!mounted) return;
    setState(() {
      if (preview == null) {
        _message = 'Đã hủy lựa chọn';
      } else {
        _previewSource = 'Tệp lịch sử';
        _libraryPreview = FanqieImportPreview(
          [
            for (final record in preview.validated.history)
              {
                ...record,
                'author': record['author'] ?? '',
                'fanqieImported': true,
              },
          ],
          0,
          0,
          preview.sourceCount - preview.validated.history.length,
          shelfIds: const {},
        );
      }
    });
  });

  Future<void> _resumeMetadata() => _run(() async {
    final seed = _capture;
    if (seed == null) return;
    setState(() => _libraryPreview = null);
    final request = BackendRequest();
    _request = request;
    final capture = await _collector.completeMetadata(seed, request, (message) {
      if (mounted) setState(() => _captureProgress = message);
    });
    if (mounted) setState(() => _capture = capture);
    final saved = await _collector.save(capture);
    if (mounted) {
      setState(
        () => _message = saved
            ? 'Kết quả lấy bổ sung đã lưu, có thể xuất gói phân quyển đầy đủ; không sửa đổi kệ sách trên máy này'
            : 'Lưu chưa hoàn tất, vui lòng xuất kết quả hiện tại trước',
      );
    }
  });

  Future<void> _prepareLibrary() => _run(() async {
    final capture = _capture;
    if (capture == null) return;
    setState(() => _libraryPreview = null);
    final request = BackendRequest();
    _request = request;
    final preview = await _libraryImporter.prepare(capture, request, (message) {
      if (mounted) setState(() => _captureProgress = message);
    });
    if (mounted) {
      setState(() {
        _libraryPreview = preview;
        _previewSource = 'Kệ sách Fanqie';
      });
    }
  });

  Future<void> _mergeLibrary() => _run(() async {
    final preview = _libraryPreview;
    if (preview == null) return;
    final result = await _libraryImporter.merge(preview);
    if (mounted) {
      setState(() {
        _libraryPreview = null;
        _message = result.shelf > 0
            ? 'Đã gộp kệ sách ${result.shelf} cuốn, lịch sử ${result.history} cuốn;'
                  'Giữ lại vị trí đọc mới hơn trên máy. Nhập lại sẽ không tạo sách trùng lặp.'
            : 'Đã gộp lịch sử ${result.history} cuốn (không thêm kệ sách);'
                  'Giữ lại vị trí đọc mới hơn trên máy. Nhập lại sẽ không tạo sách trùng lặp.';
      });
    }
  });

  String _previewSummary(FanqieImportPreview parsed) {
    if (_previewSource == 'Tệp lịch sử') {
      return 'Tệp lịch sử chỉ chứa bản ghi đọc, sẽ nhập toàn bộ ${parsed.records.length} cuốn vào lịch sử duyệt,'
          'Không thêm vào kệ sách; giữ vị trí đọc mới hơn trên máy này.';
    }
    if (parsed.shelfCount == 0 && parsed.shelfSourceFailed) {
      return 'Giao diện kệ sách thu thập không thành công, lần này chỉ nhập ${parsed.records.length} cuốn vào lịch sử duyệt,'
          'Không ghi vào kệ sách; giữ vị trí đọc mới hơn trên máy này.';
    }
    if (parsed.shelfCount == 0) {
      return 'Kệ sách tài khoản Fanqie hiện chưa có truyện, lần này chỉ nhập ${parsed.records.length} cuốn vào lịch sử duyệt;'
          'Giữ lại vị trí đọc mới hơn trên máy.';
    }
    return 'Chỉ thêm ${parsed.shelfCount} cuốn trong kệ sách Fanqie vào kệ sách máy này,'
        'Thêm toàn bộ ${parsed.records.length} cuốn vào lịch sử duyệt, giữ lại vị trí đọc mới hơn trên máy.';
  }

  String _mergeButtonLabel(FanqieImportPreview parsed) => parsed.shelfCount > 0
      ? 'Nhập kệ sách ${parsed.shelfCount} cuốn, lịch sử ${parsed.records.length} cuốn'
      : 'Nhập ${parsed.records.length} cuốn vào lịch sử duyệt';

  Future<void> _loadLatest() async {
    try {
      final capture = await _collector.latest();
      if (mounted) setState(() => _capture = capture);
    } on Exception {
      // The online and file paths stay available if no private capture exists.
    } finally {
      if (mounted) setState(() => _loadingLatest = false);
    }
  }

  Future<void> _logout() => _run(() async {
    await _service.clearSession();
    if (mounted)
      setState(
        () => _message = 'Đã thoát đăng nhập web Fanqie trong ứng dụng này, dữ liệu đã thu thập vẫn được giữ lại',
      );
  });

  @override
  Widget build(BuildContext context) {
    final style = AppUiScope.of(context);
    final classic = style != AppThemeStyle.archive;
    _anchor.track(style);
    final scheme = Theme.of(context).colorScheme;
    final palette = HomePalette.of(context);
    final parsed = _libraryPreview;
    final capture = _capture;
    final enabled = !_busy && !_loadingLatest;
    final muted = TextStyle(
      fontSize: 13,
      height: 1.7,
      color: classic ? palette.ink : scheme.onSurfaceVariant,
    );
    final subtle = muted.copyWith(
      fontSize: 12,
      color: classic ? palette.muted : scheme.onSurfaceVariant,
    );
    final captureInfo =
        '${capture?.received ?? 0} phản hồi đã lưu · Không cần đăng nhập lại'
        '${capture != null && capture.stopReason.isNotEmpty ? ' · thu thập một phần' : ''}';
    final content = <Widget>[
      KeyedSubtree(
        key: _anchor.keyFor('heading'),
        child: SettingsHeading(
          icon: LucideIcons.book_open,
          title: 'Mang kệ sách và tiến độ trở lại cùng nhau',
          subtitle: isLinuxDesktop
              ? 'Linux chỉ hỗ trợ nhập JSON lịch sử Fanqie đã lưu, xem trước rồi hợp nhất vào lịch sử duyệt trên máy này.'
              : 'Chỉ nhập truyện trong kệ sách tài khoản vào kệ sách máy này, toàn bộ truyện thêm vào lịch sử duyệt.',
        ),
      ),
      const SizedBox(height: 24),
      KeyedSubtree(
        key: _anchor.keyFor('sources'),
        child: const SettingsSection(
          key: ValueKey('fanqie-sources-section'),
          title: 'Chọn nguồn nhập',
          code: 'MIGRATION / SOURCE',
        ),
      ),
      const SizedBox(height: 14),
      SettingsCard(
        archiveDividers: false,
        children: [
          if (!isLinuxDesktop)
            SettingsActionRow(
              key: const ValueKey('fanqie-collect'),
              icon: CupertinoIcons.globe,
              classicIcon: LucideIcons.globe,
              title: 'Đọc từ tài khoản Fanqie',
              subtitle: 'Mở trang chính thức để đăng nhập, giữ trạng thái đăng nhập trên máy này',
              enabled: enabled,
              onPressed: _collect,
            ),
          SettingsActionRow(
            key: const ValueKey('fanqie-pick'),
            icon: CupertinoIcons.doc_text,
            classicIcon: LucideIcons.file_input,
            title: 'Nhập từ tệp lịch sử',
            subtitle: 'Tương thích JSON lịch sử Fanqie đã lưu trước đây',
            enabled: enabled,
            onPressed: _pick,
          ),
        ],
      ),
      if (_loadingLatest)
        const Padding(
          padding: EdgeInsets.only(top: 20),
          child: LinearProgressIndicator(minHeight: 2),
        ),
      if (!classic && _busy) ...[
        const SizedBox(height: 20),
        ContentPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: AppText(
                  _captureProgress ?? 'Đang xử lý, vui lòng chờ…',
                  style: muted.copyWith(fontSize: 13),
                ),
              ),
              const SizedBox(height: 10),
              const LinearProgressIndicator(minHeight: 2),
              if (_request != null)
                GlassTextButton(
                  onPressed: _cancelRead,
                  child: const AppText('Hủy đọc'),
                ),
            ],
          ),
        ),
      ],
      if (capture != null) ...[
        const SizedBox(height: 28),
        KeyedSubtree(
          key: _anchor.keyFor('capture'),
          child: const SettingsSection(
            title: 'Lần thu thập gần nhất',
            code: 'MIGRATION / CAPTURED',
          ),
        ),
        const SizedBox(height: 14),
        SettingsCard(
          classicDividers: false,
          children: [
            if (!classic)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: AppText(
                  captureInfo,
                  style: muted.copyWith(fontSize: 13),
                ),
              ),
            SettingsActionRow(
              key: const ValueKey('fanqie-use-capture'),
              icon: CupertinoIcons.clock,
              classicIcon: LucideIcons.clock,
              title: 'Sử dụng dữ liệu kệ sách đã lưu',
              subtitle: classic ? captureInfo : null,
              enabled: enabled,
              onPressed: _prepareLibrary,
            ),
            _captureDetails(capture, classic: classic, muted: muted),
          ],
        ),
      ],
      if (parsed != null) ...[
        const SizedBox(height: 28),
        KeyedSubtree(
          key: _anchor.keyFor('preview'),
          child: SettingsSection(
            key: _previewKey,
            title: 'Xem trước nhập · $_previewSource',
            code: 'MIGRATION / PREVIEW',
            subtitle: parsed.records.isEmpty
                ? ''
                : 'Tổng cộng ${parsed.records.length} cuốn',
          ),
        ),
        const SizedBox(height: 14),
        SettingsCard(
          classicDividers: false,
          children: [
            SettingsCardRow(
              classicPadding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsStats(
                    values: {
                      'Thêm vào kệ sách': parsed.shelfCount,
                      'Thêm vào lịch sử': parsed.records.length,
                      'Đã định vị chương': parsed.matched,
                      'Chờ thử lại': parsed.unresolved,
                    },
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _previewSummary(parsed),
                    style: muted.copyWith(fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tác phẩm chưa lấy được chương bắt đầu từ đầu; tác phẩm đã định vị tiếp tục đọc từ đầu chương tương ứng.',
                    style: subtle,
                  ),
                  if (!classic) const SizedBox(height: 16),
                ],
              ),
            ),
            for (final record in parsed.previewRecords.take(6))
              // Every preview row carries its data id. The section header
              // above scrolls out of the list's build window while the rows
              // are still on screen, so a header-only anchor cannot restore
              // the viewport position.
              KeyedSubtree(
                key: _anchor.keyFor('preview-book-${_recordKey(record)}'),
                child: _recordRow(
                  record,
                  inShelf: parsed.shelfIds.contains(record['id']),
                  classic: classic,
                  muted: subtle,
                ),
              ),
            if (parsed.records.length > 6)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  parsed.shelfCount > 0
                      ? 'Chỉ hiển thị 6 cuốn đầu (ưu tiên kệ sách), nhập gồm kệ sách ${parsed.shelfCount} cuốn, lịch sử ${parsed.records.length} cuốn'
                      : 'Chỉ hiển thị 6 cuốn đầu, nhập gồm toàn bộ ${parsed.records.length} cuốn trong lịch sử duyệt',
                  style: subtle,
                ),
              ),
            // Classic keeps the merge action in the fixed bottom bar.
            if (!classic)
              SettingsCardRow(
                classicPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SettingsAction(
                  key: const ValueKey('fanqie-merge'),
                  label: _mergeButtonLabel(parsed),
                  onPressed: enabled && parsed.records.isNotEmpty
                      ? _mergeLibrary
                      : null,
                ),
              ),
          ],
        ),
      ],
      if (_message case final message?) ...[
        const SizedBox(height: 20),
        KeyedSubtree(
          key: _messageKey,
          child: SettingsMessage(message: message, error: _error),
        ),
      ],
      const SizedBox(height: 24),
      KeyedSubtree(
        key: _anchor.keyFor('footer'),
        child: Text(
          isLinuxDesktop
              ? 'Linux chỉ hỗ trợ nhập tệp JSON lịch sử, không hỗ trợ đọc tài khoản hoặc thu thập gần đây. Sau khi chọn tệp hãy xem trước, xác nhận rồi mới hợp nhất vào máy này.'
              : 'Chỉ đọc dữ liệu Fanqie, không ghi vào tài khoản. Trạng thái đăng nhập web được lưu trong ứng dụng này, có thể thoát ở góc trên bên phải;'
                    'Tệp xuất không chứa thông tin đăng nhập.',
          style: subtle,
        ),
      ),
    ];
    return PopScope(
      canPop: !_busy,
      child: SettingsArchivePage(
        title: 'Nhập kệ sách Fanqie',
        code: 'MIGRATION / FANQIE',
        actions: [if (!isLinuxDesktop) _loginActions(enabled)],
        // The pre-#291 page owns a fixed bottom action bar (busy progress or
        // the primary merge action); the archive keeps them inside the page.
        classicBottomBar:
            classic && (_busy || parsed != null || capture != null)
            ? _classicBottomBar(context, parsed: parsed, enabled: enabled)
            : null,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: classic ? 640 : 760),
            child: ListView(
              key: const ValueKey('fanqie-import-scroll'),
              controller: _scroll,
              padding: featurePadding(context),
              children: content,
            ),
          ),
        ),
      ),
    );
  }

  /// Classic fixed action bar: busy progress with cancel, or the primary
  /// action (parse the saved capture / merge the preview).
  Widget _classicBottomBar(
    BuildContext context, {
    required FanqieImportPreview? parsed,
    required bool enabled,
  }) {
    final palette = HomePalette.of(context);
    return SafeArea(
      top: false,
      child: Container(
        color: palette.canvas,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _captureProgress ?? 'Đang xử lý, vui lòng chờ…',
                  style: TextStyle(color: palette.ink, fontSize: 13),
                ),
              ),
              if (_request != null)
                TextButton(
                  onPressed: _cancelRead,
                  child: const Text('Hủy đọc'),
                ),
            ] else
              DataTransferAction(
                label: parsed == null
                    ? 'Phân tích và xem trước dữ liệu đã lưu'
                    : _mergeButtonLabel(parsed),
                onPressed:
                    enabled && (parsed == null || parsed.records.isNotEmpty)
                    ? parsed == null
                          ? _prepareLibrary
                          : _mergeLibrary
                    : null,
              ),
          ],
        ),
      ),
    );
  }

  /// 采集详情：来源统计与补齐/导出操作，两种展示共用同一批回调。
  Widget _captureDetails(
    FanqieLibraryCapture capture, {
    required bool classic,
    required TextStyle muted,
  }) {
    final palette = HomePalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    return SettingsDisclosure(
      key: const ValueKey('fanqie-capture-details'),
      title: 'Chi tiết và tệp thu thập',
      expanded: _captureExpanded,
      onExpandedChanged: (value) => setState(() => _captureExpanded = value),
      children: [
        if (capture.stopReason.isNotEmpty)
          SettingsMessage(message: capture.stopReason, error: true),
        Text(
          'Đã lưu ${capture.parts.length} tập phân đoạn, thất bại ${capture.failed} phản hồi.'
          'Số lượng phản hồi không phải số lượng sách.',
          style: muted.copyWith(fontSize: 12),
        ),
        for (final group in _captureSummary(capture).entries)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    group.key,
                    style: TextStyle(
                      color: classic ? palette.ink : scheme.onSurface,
                      fontSize: 12,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    group.value,
                    style: TextStyle(
                      color: classic ? palette.muted : scheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SettingsAction(
              label: 'Bổ sung đầy đủ thông tin sách',
              icon: LucideIcons.refresh_cw,
              compact: true,
              onPressed: _busy ? null : _resumeMetadata,
            ),
            SettingsAction(
              label: 'Xuất dữ liệu gốc',
              icon: LucideIcons.download,
              compact: true,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final saved = await _collector.export(capture);
                      if (mounted) {
                        setState(
                          () => _message = saved
                              ? 'Tệp dữ liệu gốc đã được xuất'
                              : 'Đã hủy xuất',
                        );
                      }
                    }),
            ),
          ],
        ),
      ],
    );
  }

  /// Stable identity of one preview record: the imported book id, so a
  /// rebuilt row keeps its [SettingsScrollAnchor] key. The identity hash only
  /// covers a record shape without an id; it is stable for the lifetime of the
  /// parsed list and never collides, so two rows cannot share a [GlobalKey].
  static String _recordKey(Map<String, dynamic> record) =>
      '${record['id'] ?? record['bookId'] ?? identityHashCode(record)}';

  /// 预览里的一本：经典用 ListTile，档案保持自绘行。
  Widget _recordRow(
    Map<String, dynamic> record, {
    required bool inShelf,
    required bool classic,
    required TextStyle muted,
  }) {
    final palette = HomePalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final title = (record['title'] as String).isEmpty
        ? 'Chưa ghi tên sách'
        : record['title'] as String;
    final chapter =
        record['ep'] as String? ??
        (record['chapterId'] == null
            ? 'Chưa lấy được chương đang đọc'
            : 'Khi mở sẽ khớp lại chương');
    final subtitle =
        '${inShelf ? 'Kệ sách + lịch sử · ' : 'Chỉ lịch sử · '}$chapter';
    if (classic) {
      return ListTile(
        key: ValueKey('fanqie-record-${_recordKey(record)}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        leading: _cover(record, soft: palette.soft, icon: palette.muted),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: palette.ink, fontSize: 14),
        ),
        subtitle: Text(subtitle, style: muted),
      );
    }
    return Padding(
      key: ValueKey('fanqie-record-${_recordKey(record)}'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          _cover(
            record,
            soft: scheme.surfaceContainerHighest,
            icon: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.onSurface, fontSize: 14),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _loginActions(bool enabled) => PopupMenuButton<String>(
    enabled: enabled,
    tooltip: 'Quản lý đăng nhập',
    onSelected: (_) => _logout(),
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'logout', child: Text('Thoát đăng nhập web')),
    ],
  );

  Widget _cover(
    Map<String, dynamic> record, {
    required Color soft,
    required Color icon,
  }) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: SizedBox(
      width: 34,
      height: 46,
      child: (record['cover'] as String? ?? '').isEmpty
          ? ColoredBox(
              color: soft,
              child: Icon(LucideIcons.book_open, color: icon, size: 18),
            )
          : Image.network(
              record['cover'] as String,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => ColoredBox(
                color: soft,
                child: Icon(LucideIcons.book_open, color: icon, size: 18),
              ),
            ),
    ),
  );

  Map<String, String> _captureSummary(FanqieLibraryCapture capture) {
    const labels = {
      'shelf_list': 'Danh sách kệ sách',
      'shelf_info': 'Thông tin đầy đủ của kệ sách',
      'history': 'Lịch sử đọc',
      'progress_list': 'Danh sách tiến độ',
      'progress_batch': 'Tra tiến độ theo tác phẩm',
      'folder_list': 'Danh sách thư mục',
      'folder_detail': 'Nội dung thư mục',
      'topping': 'Thông tin ghim',
      'tabs': 'Nhãn kệ sách',
      'book_detail': 'Chi tiết sách',
    };
    return {
      for (final entry in labels.entries)
        entry.value: [
          for (final status in ['received', 'failed', 'incomplete'])
            '${{'received': 'Đã nhận', 'failed': 'Thất bại', 'incomplete': 'Phân trang chưa xong'}[status]} '
                '${capture.sources.where((s) => s['resource'] == entry.key && s['status'] == status).length}',
        ].join(' / '),
    };
  }
}
