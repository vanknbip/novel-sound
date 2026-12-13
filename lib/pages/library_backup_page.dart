// Two presentations, one backup service.
//
// Archive keeps the Wenku8 rev ebcd7f1 `ArchiveFeaturePage` shell from #291
// (`ArchiveSection` + `ContentPanel` + `GlassTextButton`); classic restores the
// pre-#291 `settingsAppBar` layout from fqapp-backup@f329399
// (`DataTransferHeader` + `SettingsGroupCard` + fixed bottom action).
//
// fqapp's `LibraryBackupService` / `LibraryBackup` model, the snackbar/scroll
// feedback, the AI-compatible export options (whole backup and per-book AI
// assets), the group counts and the 番茄 import route are shared by both.
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../models/library_backup.dart';
import '../services/app_theme_style.dart';
import '../services/library_backup_service.dart';
import '../services/linux_platform.dart';
import '../services/pending_local_marks_store.dart';
import '../services/shelf_group_store.dart';
import '../services/shelf_store.dart';
import '../widgets/app_ui/app_ui_scope.dart';
import '../widgets/data_transfer_widgets.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_adaptive.dart';
import '../widgets/settings/settings_archive_page.dart';
import '../widgets/settings/settings_scroll_anchor.dart';
import '../widgets/wenku/wenku_ui.dart';
import 'ai_reading/settings/ai_settings_widgets.dart';
import 'backup_snapshots_page.dart';
import 'fanqie_history_import_page.dart';
import 'local_marks_rebind_page.dart';
import 'multi_device_sync_page.dart';
import 'webdav_sync_page.dart';
import '../services/sync/multi_device_sync_service.dart';

class LibraryBackupPage extends StatefulWidget {
  const LibraryBackupPage({super.key});

  @override
  State<LibraryBackupPage> createState() => _LibraryBackupPageState();
}

class _LibraryBackupPageState extends State<LibraryBackupPage> {
  final _service = LibraryBackupService();
  ({LibraryBackup backup, ({int bookmarks, int underlines})? marks})? _preview;
  String? _busy;
  String? _message;
  bool _error = false;

  /// Expanded state of the "备份包含哪些内容？" block. Owned by the page, not the
  /// card: the card's shell changes with the presentation and the list item is
  /// disposed once it scrolls out of view.
  bool _helpExpanded = false;
  int _pendingLocalMarksBooks = 0;
  final _previewKey = GlobalKey();
  final _messageKey = GlobalKey();

  /// One list for both presentations, so the scroll position survives the
  /// shell switch and the visible section can be re-anchored.
  final _scroll = ScrollController();
  late final _anchor = SettingsScrollAnchor(_scroll);

  @override
  void initState() {
    super.initState();
    PendingLocalMarksStore.instance.changes.addListener(
      _refreshPendingLocalMarks,
    );
    unawaited(_refreshPendingLocalMarks());
  }

  Future<void> _refreshPendingLocalMarks() async {
    try {
      final count = await PendingLocalMarksStore.instance.count();
      if (!mounted || count == _pendingLocalMarksBooks) return;
      setState(() => _pendingLocalMarksBooks = count);
    } catch (_) {
      // Pending local marks are optional and must not disturb backup UI.
    }
  }

  @override
  void dispose() {
    PendingLocalMarksStore.instance.changes.removeListener(
      _refreshPendingLocalMarks,
    );
    _anchor.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(
    String label,
    Future<void> Function() action, {
    bool restoring = false,
  }) async {
    if (_busy != null) return;
    setState(() {
      _busy = label;
      _message = null;
      _error = false;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = restoring
            ? 'Khôi phục chưa hoàn thành, một số bản ghi có thể đã ghi. Có thể thử lại cùng tệp, dữ liệu đã có sẽ được giữ.'
            : switch (error) {
                FormatException() => error.message,
                StateError() => error.message,
                PlatformException() =>
                  error.message ?? 'Thao tác tệp thất bại, vui lòng thử lại',
                MissingPluginException() =>
                  'Môi trường chạy hiện tại không hỗ trợ bộ chọn tệp hệ thống',
                _ =>
                  'Không thể hoàn thành thao tác, vui lòng xác nhận dữ liệu trên máy đã tải, dung lượng lưu trữ đủ rồi thử lại',
              };
      });
    } finally {
      if (mounted) {
        setState(() => _busy = null);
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
                alignment: _message != null ? .75 : .1,
              ),
            );
          }
        });
      }
    }
  }

  Future<void> _export() async {
    var hasAiAssets = false;
    try {
      hasAiAssets = (await _service.aiBookIds()).isNotEmpty;
    } catch (_) {
      // AI storage may be locked; the shelf backup remains usable.
    }
    if (!mounted) return;
    final confirmed =
        !hasAiAssets ||
        (await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Bản sao lưu gồm những dữ liệu AI nào?'),
                content: const Text(
                  'Sẽ chứa bốn loại phản hồi hiệu đính cùng lịch sử sửa đổi, cách sửa được công nhận và bảo vệ văn bản gốc, prompt và ứng viên,'
                  'Tóm tắt thử nghiệm, tổng hợp lượng dùng và đoạn nội dung được phản hồi trích dẫn.\n\n'
                  'Sẽ không chứa API Key, dòng yêu cầu gốc, chi tiết chạy và đầu ra gốc của thử nghiệm.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Hủy'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Tiếp tục xuất'),
                  ),
                ],
              ),
            )) ==
            true;
    if (!confirmed || !mounted) return;
    await _run('Đang xuất, vui lòng chọn vị trí lưu trong cửa sổ hệ thống…', () async {
      final backup = await _service.capture(
        includeReadingMarks: true,
        includeStats: true,
        includeReplacements: true,
        includeThemes: true,
        includeSettings: true,
      );
      if (!mounted) return;
      final groupsReady = ShelfGroupStore.instance.isReady;
      final saved = await _service.export(backup);
      if (!mounted) return;
      setState(() {
        _message = saved
            ? 'Tệp sao lưu đã được lưu: ${_counts(backup)}.\n'
                  'Phản hồi, bảo vệ, prompt và lượng dùng AI đã xuất cùng, API Key không có trong tệp.\n'
                  'Chuyển tệp này sang thiết bị mới, chọn nhập tại trang này là được.'
                  '${_service.lastAiExportNote == null ? '' : '\n${_service.lastAiExportNote}'}'
                  '${_service.lastReadingMarksExportNote == null ? '' : '\n${_service.lastReadingMarksExportNote}'}'
                  '${backup.excludedLocalRecords > 0 ? '\nĐã loại ${backup.excludedLocalRecords} bản ghi liên quan sách local.' : ''}'
                  '${groupsReady ? '' : '\nBản sao lưu này không gồm nhóm kệ sách.'}'
            : 'Đã hủy xuất';
      });
    });
  }

  Future<void> _exportBook() async {
    final Set<String> ids;
    try {
      ids = await _service.aiBookIds();
    } catch (error) {
      if (mounted) aiShowSnack(context, 'Đọc tài sản AI thất bại: $error');
      return;
    }
    if (!mounted) return;
    if (ids.isEmpty) {
      aiShowSnack(context, 'Máy này chưa có tài nguyên AI nào có thể xuất');
      return;
    }
    final sorted = ids.toList()..sort();
    final titles = {
      for (final record in ShelfStore.instance.records())
        if (record.item.kind == 'book')
          record.item.seriesId ?? record.item.id: record.item.title,
    };
    final selected = await showAiChoiceDialog(
      context,
      title: 'Xuất tài nguyên AI theo sách',
      message:
          'Mỗi cuốn một file sao lưu; file vẫn chứa kệ sách và tiến độ, khi nhập chỉ cần khôi phục theo thứ tự.',
      options: [
        for (final id in sorted)
          (
            key: id,
            label: titles[id]?.trim().isNotEmpty == true
                ? '${titles[id]}（$id）'
                : 'Sách không có trong kệ sách ($id)',
            selected: false,
          ),
      ],
    );
    if (selected == null || !mounted) return;
    await _run('Đang xuất theo sách…', () async {
      final backup = await _service.capture(aiBookId: selected);
      if (!mounted) return;
      final saved = await _service.export(backup);
      if (!mounted) return;
      setState(() {
        _message = saved
            ? 'Đã xuất theo sách: $selected.${_service.lastAiExportNote == null ? '' : '\n${_service.lastAiExportNote}'}'
            : 'Đã hủy xuất';
      });
    });
  }

  Future<void> _pick() => _run(
    'Hãy chọn tệp sao lưu, sau khi đọc sẽ hiển thị bản xem trước…',
    () async {
      setState(() => _preview = null);
      final backup = await _service.pick();
      if (!mounted) return;
      if (backup == null) {
        setState(() => _message = 'Đã hủy lựa chọn');
        return;
      }
      final marks = await _service.previewReadingMarks(backup);
      if (!mounted) return;
      setState(() {
        _preview = (backup: backup, marks: marks);
      });
    },
  );

  Future<void> _restore() async {
    final backup = _preview?.backup;
    if (backup == null) return;
    await _run('Đang khôi phục, vui lòng chờ…', () async {
      final result = await _service.restore(backup);
      if (!mounted) return;
      setState(() {
        _preview = null;
        final groups = backup.groupsIncluded
            ? ', ${result.groups} nhóm (${result.assignments} mục phân loại)'
            : '';
        final ai = _service.lastAiRestore;
        final marks = _service.lastReadingMarksRestore;
        final pendingLocal = _service.lastPendingLocalMarksRestore;
        final statsAdded = _service.lastStatsRestore;
        final rulesAdded = _service.lastReplacementsRestore;
        final themesAdded = _service.lastThemesRestore;
        final settingsAdded = _service.lastSettingsRestore;
        final extras = <String>[
          if (statsAdded != null && statsAdded > 0)
            'Thống kê đọc $statsAdded lượt ngày',
          if (rulesAdded != null && rulesAdded > 0)
            'Quy tắc thay thế $rulesAdded mục',
          if (themesAdded != null && themesAdded > 0)
            'Cấu hình chủ đề $themesAdded mục',
          if (settingsAdded != null && settingsAdded > 0)
            'Cài đặt di động $settingsAdded mục',
        ];
        _message =
            'Khôi phục hoàn tất: thêm ${result.shelf} mục yêu thích, ${result.history} tiến độ,'
            '${result.episodes} dấu đã xem tập$groups.'
            '${extras.isEmpty ? '' : '\nGộp đồng bộ: ${extras.join(', ')}.'}\n'
            'Giữ lại mục yêu thích/tiến độ hiện có trên máy '
            '${backup.shelf.length + backup.history.length - result.shelf - result.history} mục.'
            '${_service.lastAutoSnapshot == null ? '' : '\nĐã tự lưu snapshot trước khôi phục, có thể hoàn tác một chạm trong «Snapshot và rollback».'}'
            '${marks == null ? '' : '\nThêm mới ${marks.bookmarks} dấu trang, ${marks.underlines} gạch chân.'}'
            '${pendingLocal == null ? '' : '\nCòn ${pendingLocal.books} cuốn sách local với ${pendingLocal.marks} dấu chờ liên kết, nhập sách local xong có thể liên kết trong «Dấu chờ liên kết sách local».'}'
            '${ai == null ? '' : '\n${ai.summary}'}';
      });
    }, restoring: true);
  }

  static String _counts(LibraryBackup backup) =>
      '${backup.shelf.length} mục yêu thích, ${backup.history.length} mục tiến độ,'
      '${backup.episodeCount} dấu đã xem tập'
      '${backup.groupsIncluded ? '、${backup.groupCount} nhóm (${backup.assignmentCount} mục phân loại)' : ''}'
      '${_markCounts(backup)}'
      '${backup.readingStats != null ? '、thống kê ${backup.readingStats!.bookCount} cuốn' : ''}'
      '${backup.textReplacements != null ? '、${backup.textReplacements!.rules.length} quy tắc thay thế' : ''}'
      '${backup.themes != null ? '、cấu hình chủ đề' : ''}'
      '${backup.settings != null ? '、${backup.settings!.count} mục cài đặt' : ''}';

  static String _markCounts(LibraryBackup backup) {
    final marks = backup.readingMarks;
    return marks == null
        ? ''
        : ', ${marks.bookmarks.length} dấu trang, ${marks.underlineCount} dòng gạch chân';
  }

  @override
  Widget build(BuildContext context) {
    final style = AppUiScope.of(context);
    final classic = style != AppThemeStyle.archive;
    _anchor.track(style);
    final scheme = Theme.of(context).colorScheme;
    final palette = HomePalette.of(context);
    final preview = _preview?.backup;
    final enabled = _busy == null;
    final exportedAt = preview?.createdAt.toLocal().toString().split('.').first;
    final muted = TextStyle(
      fontSize: 13,
      height: 1.7,
      color: classic ? palette.ink : scheme.onSurfaceVariant,
    );
    final content = <Widget>[
      KeyedSubtree(
        key: _anchor.keyFor('heading'),
        child: const SettingsHeading(
          title: 'Kệ sách đi cùng bạn',
          subtitle:
              'Sao lưu mục yêu thích và tiến độ trên máy, hoặc mang kệ sách từ Fanqie về. Chỉ bổ sung mục yêu thích và tiến độ còn thiếu,'
              'Giữ lại bản ghi hiện có trên máy.',
        ),
      ),
      const SizedBox(height: 24),
      KeyedSubtree(
        key: _anchor.keyFor('local'),
        child: const SettingsSection(
          key: ValueKey('backup-local-section'),
          title: 'Dữ liệu trên máy này',
          code: 'BACKUP / LOCAL',
        ),
      ),
      const SizedBox(height: 14),
      SettingsCard(
        archiveDividers: false,
        children: [
          SettingsActionRow(
            key: const ValueKey('backup-export'),
            icon: CupertinoIcons.tray_arrow_down,
            classicIcon: LucideIcons.download,
            title: 'Xuất bản sao lưu',
            subtitle:
                'Lưu mục yêu thích, tiến độ, thống kê, nhóm, dấu trang và gạch chân, quy tắc thay thế, chủ đề giao diện và cài đặt di động',
            enabled: enabled,
            onPressed: _export,
          ),
          SettingsActionRow(
            key: const ValueKey('backup-export-ai'),
            icon: CupertinoIcons.doc_on_doc,
            classicIcon: LucideIcons.files,
            title: 'Xuất tài nguyên AI theo sách',
            subtitle:
                'Sử dụng khi một bản sao lưu vẫn vượt quá 16 MB; mỗi cuốn sách một tệp',
            enabled: enabled,
            onPressed: _exportBook,
          ),
          SettingsActionRow(
            key: const ValueKey('backup-import'),
            icon: CupertinoIcons.tray_arrow_up,
            classicIcon: LucideIcons.file_input,
            title: 'Khôi phục từ tệp sao lưu',
            subtitle: preview == null
                ? 'Chọn tệp sao lưu FQApp, xem trước rồi hợp nhất'
                : 'Chọn lại tệp sao lưu FQApp khác',
            enabled: enabled,
            onPressed: _pick,
          ),
          if (_pendingLocalMarksBooks > 0)
            SettingsActionRow(
              key: const ValueKey('backup-local-marks-rebind'),
              icon: CupertinoIcons.bookmark,
              classicIcon: LucideIcons.bookmark,
              title: 'Dấu sách cục bộ chờ liên kết',
              subtitle:
                  'Dấu trang hoặc gạch chân của $_pendingLocalMarksBooks cuốn sách cục bộ đang chờ liên kết',
              enabled: enabled,
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const LocalMarksRebindPage(),
                  ),
                );
              },
            ),
        ],
      ),
      const SizedBox(height: 24),
      KeyedSubtree(
        key: _anchor.keyFor('webdav'),
        child: const SettingsSection(title: 'Đồng bộ đám mây', code: 'SYNC'),
      ),
      const SizedBox(height: 14),
      ListenableBuilder(
        listenable: MultiDeviceSyncService.instance,
        builder: (context, _) =>
            !MultiDeviceSyncService.instance.hasSelectedSyncBackend
            ? SettingsEntryCard(
                key: const ValueKey('backup-webdav'),
                icon: LucideIcons.cloud,
                title: 'Đồng bộ WebDAV',
                subtitle:
                    'Nâng cấp bảo mật phiên bản cũ, xem trước trước rồi mới bật đồng bộ đa thiết bị',
                enabled: enabled,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const WebDavSyncPage(),
                  ),
                ),
              )
            : SettingsEntryCard(
                key: const ValueKey('backup-multi-device'),
                icon: LucideIcons.cloud,
                title: 'Đồng bộ đa thiết bị',
                subtitle: 'Mở cài đặt đồng bộ đa thiết bị',
                enabled: enabled,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const MultiDeviceSyncPage(),
                  ),
                ),
              ),
      ),
      const SizedBox(height: 24),
      KeyedSubtree(
        key: _anchor.keyFor('sources'),
        child: const SettingsSection(
          title: 'Nguồn khác',
          code: 'BACKUP / OTHER SOURCES',
        ),
      ),
      const SizedBox(height: 14),
      SettingsEntryCard(
        key: const ValueKey('backup-fanqie'),
        icon: LucideIcons.book_open,
        title: 'Nhập kệ sách Fanqie',
        subtitle: isLinuxDesktop
            ? 'Chỉ hỗ trợ tệp JSON lịch sử Fanqie đã lưu'
            : 'Đăng nhập web, dữ liệu thu thập gần đây và tệp lịch sử phiên bản cũ',
        enabled: enabled,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => const FanqieHistoryImportPage(),
          ),
        ),
      ),
      if (preview != null) ...[
        const SizedBox(height: 28),
        KeyedSubtree(
          key: _anchor.keyFor('preview'),
          child: SettingsSection(
            key: _previewKey,
            title: 'Khôi phục xem trước',
            code: 'BACKUP / MERGED PREVIEW',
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
                  Text(
                    'Sao lưu lúc $exportedAt',
                    style: TextStyle(
                      fontSize: 12,
                      color: classic ? palette.muted : scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SettingsStats(
                    values: {
                      'Yêu thích': preview.shelf.length,
                      'Tiến độ': preview.history.length,
                      'Tập đã xem': preview.episodeCount,
                      if (preview.groupsIncluded) ...{
                        'Nhóm': preview.groupCount,
                        'Thuộc về': preview.assignmentCount,
                      },
                      if (preview.readingMarks case final marks?) ...{
                        'Dấu trang': marks.bookmarks.length,
                        'Gạch chân': marks.underlineCount,
                      },
                      if (preview.readingStats case final stats?)
                        'Thống kê số sách': stats.bookCount,
                      if (preview.textReplacements case final rules?)
                        'Quy tắc thay thế': rules.rules.length,
                      if (preview.themes case final th?)
                        'Chủ đề giao diện tùy chỉnh': th.packages.length,
                      if (preview.settings case final st?)
                        'Cài đặt di động': st.count,
                    },
                  ),
                  const SizedBox(height: 14),
                  Text(
                    preview.groupsIncluded
                        ? 'Chỉ bổ sung mục yêu thích, tiến độ và nhóm còn thiếu, giữ lại nhóm và bản ghi sẵn có trên máy.'
                              'Tập đã xem sẽ được gộp, có thể nhập lặp lại.'
                        : 'Chỉ bổ sung mục yêu thích và tiến độ còn thiếu, giữ lại bản ghi sẵn có trên máy.'
                              'Tập đã xem sẽ được gộp, có thể nhập lặp lại.',
                    style: muted.copyWith(fontSize: 12),
                  ),
                  if (_preview?.marks case final marks?) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Dự kiến thêm ${marks.bookmarks} dấu trang, ${marks.underlines} dòng gạch chân.'
                      'Vị trí đã có sẽ bỏ qua.'
                      '${preview.readingMarks?.hasLocalMarks == true ? 'Dấu của sách điện tử local sẽ tạm lưu chờ liên kết, nhập sách local tương ứng xong có thể liên kết lại.' : ''}',
                      style: muted.copyWith(fontSize: 12),
                    ),
                  ],
                  if (preview.excludedLocalRecords > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Bản sao lưu này không chứa ${preview.excludedLocalRecords} bản ghi sách cục bộ.',
                      style: TextStyle(
                        fontSize: 12,
                        color: classic
                            ? palette.muted
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  // Classic keeps the restore action in the fixed bottom bar,
                  // exactly like the pre-#291 page.
                  if (!classic) ...[
                    const SizedBox(height: 16),
                    SettingsAction(
                      key: const ValueKey('backup-restore'),
                      label: 'Xác nhận khôi phục về thiết bị này',
                      onPressed: enabled ? _restore : null,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ],
      if (!classic && _busy != null) ...[
        const SizedBox(height: 24),
        AppText(_busy!, style: muted.copyWith(fontSize: 13)),
        const SizedBox(height: 10),
        const LinearProgressIndicator(minHeight: 2),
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
        key: _anchor.keyFor('snapshots'),
        child: const SettingsSection(
          title: 'Snapshot điểm khôi phục',
          code: 'BACKUP / SNAPSHOTS',
        ),
      ),
      const SizedBox(height: 14),
      SettingsCard(
        archiveDividers: false,
        children: [
          SettingsActionRow(
            key: const ValueKey('backup-snapshots'),
            icon: CupertinoIcons.clock,
            classicIcon: LucideIcons.clock,
            title: 'Snapshot trước khôi phục và khôi phục',
            subtitle:
                'Tự tạo snapshot nén local trước khi khôi phục hoặc đồng bộ đám mây, hỗ trợ khôi phục một chạm',
            enabled: enabled,
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const BackupSnapshotsPage(),
                ),
              );
            },
          ),
        ],
      ),
      const SizedBox(height: 24),
      KeyedSubtree(
        key: _anchor.keyFor('help'),
        child: SettingsCard(
          classicDividers: false,
          children: [
            SettingsDisclosure(
              key: const ValueKey('backup-help'),
              title: 'Bản sao lưu gồm những nội dung nào?',
              expanded: _helpExpanded,
              onExpandedChanged: (value) =>
                  setState(() => _helpExpanded = value),
              children: [
                Text(
                  'Bao gồm mục yêu thích, tiến độ đã lưu của truyện online, nghe sách, truyện tranh, phim ngắn và truyện tranh động,'
                  'Tập đã xem, thống kê đọc, nhóm kệ sách, dấu trang và gạch chân, quy tắc thay thế văn bản,'
                  'Chủ đề giao diện và cài đặt đọc di động.\n\n'
                  'Tệp gốc TXT / EPUB cục bộ, cache tải xuống, đường dẫn ảnh/phông chữ cục bộ trên thiết bị,'
                  'Thông tin đăng nhập tài khoản, mật khẩu WebDAV và API Key sẽ không ghi vào tệp sao lưu.\n\n'
                  'Trước khi khôi phục sẽ tự tạo snapshot nén local, bất cứ lúc nào cũng có thể hoàn tác một chạm trong «Snapshot trước khôi phục và khôi phục».',
                  style: muted.copyWith(fontSize: 13),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
    return PopScope(
      canPop: enabled,
      child: SettingsArchivePage(
        title: 'Sao lưu và nhập',
        code: 'SYSTEM / DATA TRANSFER',
        classicBottomBar: classic && (_busy != null || _preview != null)
            ? _classicBottomBar(context)
            : null,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: classic ? 640 : 760),
            child: ListView(
              key: const ValueKey('backup-scroll'),
              controller: _scroll,
              padding: featurePadding(context),
              children: content,
            ),
          ),
        ),
      ),
    );
  }

  /// Classic fixed action bar: busy progress or the restore confirmation.
  Widget _classicBottomBar(BuildContext context) {
    final palette = HomePalette.of(context);
    return SafeArea(
      top: false,
      child: Container(
        color: palette.canvas,
        padding: const EdgeInsets.all(16),
        child: _busy == null
            ? DataTransferAction(
                label: 'Xác nhận khôi phục về thiết bị này',
                onPressed: _preview == null ? null : _restore,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LinearProgressIndicator(),
                  const SizedBox(height: 10),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _busy!,
                      style: TextStyle(color: palette.ink, fontSize: 13),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
