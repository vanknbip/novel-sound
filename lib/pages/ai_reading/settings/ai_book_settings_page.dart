import 'package:material_ui/material_ui.dart';

import '../../../models/media_item.dart';
import '../../../services/ai_reading/ai_controller.dart';
import '../../../services/ai_reading/ai_feedback.dart';
import '../../../services/ai_reading/ai_models.dart';
import '../../../services/ai_reading/ai_prompt.dart';
import '../../../services/ai_reading/ai_settings.dart';
import '../../../services/ai_reading/ai_store.dart';
import '../../../services/chapter_cache_store.dart';
import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';
import '../../../widgets/settings/settings_widgets.dart';
import '../feedback/ai_feedback_manage_page.dart';
import 'ai_book_proofread_page.dart';
import 'ai_local_rebind_page.dart';
import 'ai_prompt_candidate_page.dart';
import 'ai_prompt_editor_page.dart';
import 'ai_settings_page.dart';
import 'ai_settings_widgets.dart';
import 'ai_usage_page.dart';
import 'ai_trial_page.dart';

/// Per-book AI settings. Every field can stay inherited from global or write a
/// book-level override; the page never copies global values into an override
/// unless the user explicitly chooses one.
class AiBookSettingsPage extends StatefulWidget {
  const AiBookSettingsPage({
    super.key,
    required this.bookId,
    required this.title,
    this.chapters,
  });

  final String bookId;
  final String title;

  /// Optional directory for future chapter pickers; not required by this page.
  final List<Chapter>? chapters;

  @override
  State<AiBookSettingsPage> createState() => _AiBookSettingsPageState();
}

class _AiBookSettingsPageState extends State<AiBookSettingsPage> {
  final _settings = AiSettingsStore.instance;

  int _activeCases = 0;
  int _activeProtections = 0;
  int _pendingBindings = 0;
  bool _statsLoading = true;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    try {
      await AiReadingController.instance.init();
      final aggregates = await AiFeedbackService.instance.aggregatesForBook(
        widget.bookId,
      );
      var activeCases = 0;
      var activeProtections = 0;
      for (final aggregate in aggregates) {
        activeCases += aggregate.activeCases.length;
        activeProtections += aggregate.activeProtections.length;
      }
      var bindings = 0;
      if (widget.bookId.startsWith('local_')) {
        final rows = await AiStore.instance.pendingBindings();
        bindings = rows.length;
      }
      if (!mounted) return;
      setState(() {
        _activeCases = activeCases;
        _activeProtections = activeProtections;
        _pendingBindings = bindings;
        _statsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statsLoading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Lưu thất bại: $error');
    }
  }

  Future<void> _pickEnabled() async {
    final effective = _settings.resolve(widget.bookId);
    final global = _settings.global;
    final choice = await showAiChoiceDialog(
      context,
      title: 'Công tắc chính',
      message: 'Nếu kế thừa sẽ theo công tắc toàn cục; ghi đè cho cuốn này chỉ ảnh hưởng cuốn này.',
      options: [
        (
          key: 'inherit',
          label:
              'Kế thừa toàn cục (hiện tại ${global.enabled ? 'Bật' : 'Tắt'})',
          selected: effective.sources['enabled'] != 'book',
        ),
        (
          key: 'on',
          label: 'Buộc bật cho cuốn này',
          selected: effective.sources['enabled'] == 'book' && effective.enabled,
        ),
        (
          key: 'off',
          label: 'Tắt cho cuốn này',
          selected:
              effective.sources['enabled'] == 'book' && !effective.enabled,
        ),
      ],
    );
    if (choice == null || !mounted) return;
    if (choice == 'on' && !_settings.device.cloudConsent) {
      final profile = _settings.provider(_settings.global.providerId);
      final agreed = await showAiConsentDialog(
        context,
        host: profile?.host ?? 'Nhà cung cấp chưa cấu hình',
        model: _settings.global.modelId,
      );
      if (!agreed || !mounted) return;
      await AiReadingController.instance.setCloudConsent(true);
    }
    await _run(() async {
      if (choice == 'inherit') {
        await _settings.clearBookOverride(widget.bookId, 'enabled');
      } else {
        await _settings.setBookOverride(
          widget.bookId,
          'enabled',
          choice == 'on',
        );
      }
    });
  }

  Future<void> _pickDisplayMode() async {
    final effective = _settings.resolve(widget.bookId);
    final choice = await showAiChoiceDialog(
      context,
      title: 'Chế độ hiển thị',
      options: [
        (
          key: 'inherit',
          label: 'Kế thừa toàn cục',
          selected: effective.sources['displayMode'] != 'book',
        ),
        for (final mode in AiDisplayMode.values)
          (
            key: mode.name,
            label: _modeLabel(mode),
            selected:
                effective.sources['displayMode'] == 'book' &&
                effective.displayMode == mode,
          ),
      ],
    );
    if (choice == null) return;
    await _run(() async {
      if (choice == 'inherit') {
        await _settings.clearBookOverride(widget.bookId, 'displayMode');
      } else {
        await _settings.setBookOverride(widget.bookId, 'displayMode', choice);
      }
    });
  }

  Future<void> _pickProvider() async {
    final settings = _settings;
    final effective = settings.resolve(widget.bookId);
    final providers = settings.providers;
    final globalProvider = settings.provider(settings.global.providerId);
    final choice = await showAiChoiceDialog(
      context,
      title: 'Nhà cung cấp',
      message:
          'Chọn nhà cung cấp dùng cho sách này; mô hình chọn ở dòng tiếp theo.',
      options: [
        (
          key: '__inherit__',
          label:
              'Kế thừa toàn cục (${globalProvider?.label ?? 'Chưa cấu hình'})',
          selected: effective.sources['providerId'] != 'book',
        ),
        for (final profile in providers)
          (
            key: profile.id,
            label: profile.label,
            selected:
                effective.sources['providerId'] == 'book' &&
                effective.providerId == profile.id,
          ),
      ],
    );
    if (choice == null) return;
    if (choice == '__inherit__') {
      await _run(() async {
        await settings.clearBookOverride(widget.bookId, 'providerId');
        await settings.clearBookOverride(widget.bookId, 'modelId');
      });
      return;
    }
    final profile = settings.provider(choice);
    if (profile == null) {
      if (!mounted) return;
      aiShowSnack(context, 'Nhà cung cấp không còn tồn tại, hãy chọn lại');
      return;
    }
    if (profile.models.isEmpty) {
      if (!mounted) return;
      aiShowSnack(context, 'Nhà cung cấp này chưa cấu hình mô hình');
      return;
    }
    final currentModel = effective.sources['modelId'] == 'book'
        ? effective.modelId
        : null;
    final nextModel =
        currentModel != null && profile.models.contains(currentModel)
        ? currentModel
        : profile.models.first;
    await _run(() async {
      await settings.setBookOverride(widget.bookId, 'providerId', profile.id);
      await settings.setBookOverride(widget.bookId, 'modelId', nextModel);
    });
  }

  Future<void> _pickModel() async {
    final settings = _settings;
    final effective = settings.resolve(widget.bookId);
    final profile = settings.provider(effective.providerId);
    if (profile == null) {
      aiShowSnack(context, 'Nhà cung cấp không còn tồn tại, hãy chọn lại');
      return;
    }
    final global = settings.global;
    final canInherit = effective.sources['providerId'] != 'book';
    final choice = await showAiChoiceDialog(
      context,
      title: 'Mô hình',
      message: profile.label,
      options: [
        if (canInherit)
          (
            key: '__inherit__',
            label: 'Kế thừa toàn cục (${global.modelId ?? 'Chưa chọn'})',
            selected: effective.sources['modelId'] != 'book',
          ),
        for (final id in profile.models)
          (
            key: id,
            label: id,
            selected:
                effective.sources['modelId'] == 'book' &&
                effective.modelId == id,
          ),
      ],
    );
    if (choice == null) return;
    await _run(() async {
      if (choice == '__inherit__') {
        await settings.clearBookOverride(widget.bookId, 'modelId');
      } else {
        await settings.setBookOverride(widget.bookId, 'modelId', choice);
      }
    });
  }

  Future<void> _promptActions() async {
    final resolved = _settings.resolvedPrompt(widget.bookId);
    final choice = await showAiChoiceDialog(
      context,
      title: 'Prompt của cuốn này',
      message: 'Nguồn hiện tại: ${aiSourceLabel(resolved.source)}.',
      options: [
        (key: 'edit', label: 'Chỉnh sửa prompt của cuốn này', selected: false),
        (key: 'inherit', label: 'Khôi phục kế thừa toàn cục', selected: false),
        (
          key: 'factory',
          label: 'Khôi phục prompt gốc (ghi vào cuốn này)',
          selected: false,
        ),
      ],
    );
    if (choice == null) return;
    if (!mounted) return;
    switch (choice) {
      case 'edit':
        final text = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => AiPromptEditorPage(
              title: 'Chỉnh sửa prompt của cuốn này',
              hint: 'Ghi ghi đè cho cuốn này, không ảnh hưởng sách khác',
              initial: resolved.text,
            ),
          ),
        );
        if (text == null || !mounted) return;
        await _run(
          () =>
              _settings.setBookOverride(widget.bookId, 'behaviorPrompt', text),
        );
        return;
      case 'inherit':
        await _run(
          () => _settings.clearBookOverride(widget.bookId, 'behaviorPrompt'),
        );
        return;
      case 'factory':
        await _run(
          () => _settings.setBookOverride(
            widget.bookId,
            'behaviorPrompt',
            kAiDefaultBehaviorPrompt,
          ),
        );
        return;
    }
  }

  Future<void> _editPrefetch() async {
    final palette = HomePalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            final effective = _settings.resolve(widget.bookId);
            return Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(22),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Hiệu đính trước',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: palette.ink,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Đóng',
                            onPressed: () => Navigator.pop(sheetContext),
                            icon: Icon(Icons.close, color: palette.muted),
                          ),
                        ],
                      ),
                      SettingsGroupCard(
                        children: [
                          SettingsRow(
                            title: 'Bật hiệu đính trước',
                            trailing: SettingsSwitch(
                              value: effective.prefetchEnabled,
                              semanticLabel: 'Bật hiệu đính trước',
                              onChanged: (value) async {
                                await _run(
                                  () => _settings.setBookOverride(
                                    widget.bookId,
                                    'prefetchEnabled',
                                    value,
                                  ),
                                );
                                setSheet(() {});
                              },
                            ),
                          ),
                          SettingsRow(
                            title: 'Phạm vi',
                            value:
                                '${effective.maxPrefetchChapters.clamp(1, 3)} chương',
                            onTap: () => _pickPrefetchRange(
                              context,
                              effective.maxPrefetchChapters.clamp(1, 3),
                              setSheet,
                            ),
                          ),
                          SettingsRow(
                            title: 'Điểm kích hoạt',
                            value:
                                '${(effective.prefetchTriggerRatio * 100).round().clamp(0, 90)}%',
                            onTap: () => _pickPrefetchTrigger(
                              context,
                              (effective.prefetchTriggerRatio * 100)
                                  .round()
                                  .clamp(0, 90),
                              setSheet,
                            ),
                          ),
                        ],
                      ),
                      TextButton(
                        onPressed: () async {
                          await _run(() async {
                            await _settings.clearBookOverride(
                              widget.bookId,
                              'prefetchEnabled',
                            );
                            await _settings.clearBookOverride(
                              widget.bookId,
                              'maxPrefetchChapters',
                            );
                            await _settings.clearBookOverride(
                              widget.bookId,
                              'prefetchTriggerRatio',
                            );
                          });
                          setSheet(() {});
                        },
                        child: const Text('Khôi phục kế thừa toàn cục'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Picks the pre-proofread chapter count, inside the prefetch sheet.
  ///
  /// The sheet used to embed a `DropdownButton`, which drew its own 2dp menu
  /// on the canvas colour - a different control from every other picker on
  /// this page. The row now opens the same choice dialog the rest of the page
  /// uses.
  Future<void> _pickPrefetchRange(
    BuildContext context,
    int current,
    void Function(VoidCallback) setSheet,
  ) async {
    final choice = await showAiChoiceDialog(
      context,
      title: 'Phạm vi',
      options: [
        for (final count in const [1, 2, 3])
          (key: '$count', label: '$count chương', selected: count == current),
      ],
    );
    if (choice == null) return;
    final value = int.tryParse(choice);
    if (value == null) return;
    await _run(
      () => _settings.setBookOverride(
        widget.bookId,
        'maxPrefetchChapters',
        value,
      ),
    );
    setSheet(() {});
  }

  /// Picks the pre-proofread trigger point, inside the prefetch sheet.
  Future<void> _pickPrefetchTrigger(
    BuildContext context,
    int current,
    void Function(VoidCallback) setSheet,
  ) async {
    final choice = await showAiChoiceDialog(
      context,
      title: 'Điểm kích hoạt',
      options: [
        for (final percent in const [0, 25, 50, 75, 90])
          (key: '$percent', label: '$percent%', selected: percent == current),
      ],
    );
    if (choice == null) return;
    final value = int.tryParse(choice);
    if (value == null) return;
    await _run(
      () => _settings.setBookOverride(
        widget.bookId,
        'prefetchTriggerRatio',
        value / 100,
      ),
    );
    setSheet(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return AnimatedBuilder(
      animation: _settings,
      builder: (context, _) {
        final effective = _settings.resolve(widget.bookId);
        final sources = effective.sources;
        final resolvedPrompt = _settings.resolvedPrompt(widget.bookId);
        final prefetch = effective.prefetchEnabled
            ? '${effective.maxPrefetchChapters} chương / '
                  '${aiFormatPercent(effective.prefetchTriggerRatio)}'
            : 'Đã tắt';
        return SettingsScaffold(
          title: 'Tối ưu đọc bằng AI cho cuốn này',
          actions: [
            IconButton(
              tooltip: 'Tối ưu đọc bằng AI toàn cục',
              icon: const Icon(Icons.tune_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const AiSettingsPage()),
              ),
            ),
          ],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              SurfacePanel(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: palette.soft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.menu_book_outlined,
                        size: 21,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                              color: palette.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${effective.enabled ? 'Bật' : 'Đóng'},'
                            '${_modeLabel(effective.displayMode)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const SettingsSectionHeader(title: 'Cài đặt cuốn này'),
              const SizedBox(height: 8),
              SettingsGroupCard(
                children: [
                  SettingsRow(
                    icon: Icons.power_settings_new,
                    title: 'Công tắc chính',
                    subtitle: effective.enabled ? 'Bật' : 'Tắt',
                    trailing: aiSourceTrailing(context, sources['enabled']),
                    onTap: _pickEnabled,
                  ),
                  SettingsRow(
                    icon: Icons.visibility_outlined,
                    title: 'Chế độ hiển thị',
                    subtitle: _modeLabel(effective.displayMode),
                    trailing: aiSourceTrailing(context, sources['displayMode']),
                    onTap: _pickDisplayMode,
                  ),
                  SettingsRow(
                    icon: Icons.dns_outlined,
                    title: 'Nhà cung cấp',
                    subtitle:
                        _settings.provider(effective.providerId)?.label ??
                        'Chưa cấu hình',
                    trailing: aiSourceTrailing(context, sources['providerId']),
                    onTap: _pickProvider,
                  ),
                  SettingsRow(
                    icon: Icons.memory,
                    title: 'Mô hình',
                    subtitle: effective.modelId ?? 'Chưa chọn',
                    trailing: aiSourceTrailing(context, sources['modelId']),
                    onTap: _pickModel,
                  ),
                  SettingsRow(
                    icon: Icons.article_outlined,
                    title: 'Prompt',
                    subtitle: resolvedPrompt.source == 'builtin'
                        ? 'Mặc định (hiệu đính thận trọng)'
                        : 'Tùy chỉnh cho cuốn này',
                    trailing: aiSourceTrailing(context, resolvedPrompt.source),
                    onTap: _promptActions,
                  ),
                  SettingsRow(
                    icon: Icons.download_for_offline_outlined,
                    title: 'Hiệu đính trước',
                    subtitle: prefetch,
                    trailing: aiSourceTrailing(
                      context,
                      sources['prefetchEnabled'],
                    ),
                    onTap: _editPrefetch,
                  ),
                  // 与「预校对」平级：预校对只管接下来几章，整本走这里。
                  SettingsRow(
                    key: const ValueKey('ai_book_proofread_entry'),
                    icon: Icons.fact_check_outlined,
                    title: 'Hiệu đính toàn bộ sách',
                    subtitle: 'Hiệu đính cả cuốn từng chương từ chương đầu tiên, có thể dừng bất cứ lúc nào',
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => AiBookProofreadPage(
                          bookId: widget.bookId,
                          title: widget.title,
                          chapters: widget.chapters ?? const [],
                          cache: ChapterCacheStore.instance,
                        ),
                      ),
                    ),
                  ),
                  SettingsRow(
                    icon: Icons.toll_outlined,
                    title: 'Ngân sách',
                    value:
                        '${aiFormatTokens(_settings.global.bookTokenLimit)} tokens / '
                        '${_settings.global.bookRequestLimit} lần',
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => AiUsagePage(
                          bookId: widget.bookId,
                          title: widget.title,
                          includeBook: true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SettingsSectionHeader(title: 'Phản hồi về cuốn này'),
              const SizedBox(height: 8),
              SettingsGroupCard(
                children: [
                  SettingsRow(
                    icon: Icons.record_voice_over_outlined,
                    title: 'Phản hồi hiệu đính',
                    value: _statsLoading
                        ? 'Đang thống kê'
                        : '$_activeCases mục, $_activeProtections mục bảo vệ',
                    onTap: () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => AiFeedbackManagePage(
                            bookId: widget.bookId,
                            bookTitle: widget.title,
                          ),
                        ),
                      );
                      if (!mounted) return;
                      await _loadStats();
                    },
                  ),
                  SettingsRow(
                    icon: Icons.science_outlined,
                    title: 'Prompt ứng viên',
                    value: 'Xem',
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => AiPromptCandidatePage(
                          bookId: widget.bookId,
                          title: widget.title,
                        ),
                      ),
                    ),
                  ),
                  SettingsRow(
                    icon: Icons.fact_check_outlined,
                    title: 'Kết quả thử nghiệm',
                    value: 'Xem',
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => AiTrialPage(
                          bookId: widget.bookId,
                          title: widget.title,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.bookId.startsWith('local_')) ...[
                const SizedBox(height: 16),
                const SettingsSectionHeader(title: 'Sách cục bộ'),
                const SizedBox(height: 8),
                SettingsGroupCard(
                  children: [
                    SettingsRow(
                      icon: Icons.link_outlined,
                      title: 'Sách cục bộ chờ liên kết',
                      value: _statsLoading
                          ? 'Đang kiểm tra'
                          : '$_pendingBindings mục',
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => AiLocalRebindPage(
                            bookId: widget.bookId,
                            title: widget.title,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static String _modeLabel(AiDisplayMode mode) => switch (mode) {
    AiDisplayMode.original => 'Văn bản gốc',
    AiDisplayMode.customOnly => 'Chỉ thay thế tùy chỉnh',
    AiDisplayMode.aiOptimized => 'Tối ưu AI',
  };
}
