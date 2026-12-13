import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../services/ai_reading/ai_budget.dart';
import '../../../services/ai_reading/ai_client.dart';
import '../../../services/ai_reading/ai_probe_service.dart';
import '../../../services/ai_reading/ai_controller.dart';
import '../../../services/ai_reading/ai_credentials.dart';
import '../../../services/ai_reading/ai_models.dart';
import '../../../services/ai_reading/ai_prompt.dart';
import '../../../services/ai_reading/ai_request_foreground.dart';
import '../../../services/ai_reading/ai_settings.dart';
import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';
import '../../../widgets/settings/settings_widgets.dart';
import '../../library_backup_page.dart';
import 'ai_cache_manage_page.dart';
import 'ai_prompt_editor_page.dart';
import 'ai_provider_page.dart';
import 'ai_rate_page.dart';
import 'ai_settings_widgets.dart';
import 'ai_usage_page.dart';
import 'developer_tools_page.dart';

/// Global AI reading settings: consent, provider, display, prompt, prefetch
/// and budget. Book-level overrides live in [AiBookSettingsPage].
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  static const _globalBookId = '__global__';

  final _settings = AiSettingsStore.instance;
  final _controller = AiReadingController.instance;
  final _credentials = AiCredentialStore.instance;

  AiBudgetSnapshot? _budget;
  bool _probing = false;
  AiModelCapability? _probeResult;
  double? _triggerRatio;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await _controller.init();
      await _reloadBudget();
      final global = _settings.global;
      final profile = _settings.provider(global.providerId);
      final model = global.modelId;
      if (profile != null && model != null && model.trim().isNotEmpty) {
        final stored = _settings.capabilityFor(
          providerId: profile.id,
          modelId: model,
          mode: profile.outputMode,
          baseUrl: profile.baseUrl,
        );
        if (stored != null && mounted) setState(() => _probeResult = stored);
      }
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Đọc cài đặt AI thất bại: $error');
    }
  }

  Future<void> _reloadBudget() async {
    try {
      final snapshot = await AiBudgetService.instance.snapshot(_globalBookId);
      if (!mounted) return;
      setState(() => _budget = snapshot);
    } catch (_) {
      // The summary is informative only; keep the page usable.
    }
  }

  Future<void> _saveGlobal(AiGlobalSettings next) async {
    try {
      await _settings.saveGlobal(next);
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Lưu thất bại: $error');
    }
  }

  Future<void> _toggleEnabled(bool value) async {
    if (!value) {
      await _saveGlobal(_settings.global.copyWith(enabled: false));
      return;
    }
    if (!_settings.device.cloudConsent) {
      final profile = _settings.provider(_settings.global.providerId);
      final agreed = await showAiConsentDialog(
        context,
        host: profile?.host ?? 'Nhà cung cấp chưa cấu hình',
        model: _settings.global.modelId,
      );
      if (!agreed) return;
      try {
        await _controller.setCloudConsent(true);
      } catch (error) {
        if (!mounted) return;
        aiShowSnack(context, 'Lưu xác nhận trên đám mây thất bại: $error');
        return;
      }
    }
    await AiRequestForeground.ensureNotificationPermission();
    await _saveGlobal(_settings.global.copyWith(enabled: true));
  }

  /// Withdraws the consent that was granted when the AI master switch was first
  /// enabled. Granting stays in that dialog, so no second consent entry exists.
  Future<void> _toggleConsent() async {
    if (!_settings.device.cloudConsent) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Thu hồi đồng ý truyền nội dung lên đám mây?',
      message: 'Sau khi thu hồi sẽ không khởi tạo yêu cầu mới; kết quả hiệu đính đã lưu vẫn xem được.',
      confirmLabel: 'Thu hồi đồng ý',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await _controller.setCloudConsent(false);
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Thu hồi thất bại: $error');
    }
  }

  Future<void> _pickModel() async {
    final providers = _settings.providers;
    if (providers.isEmpty) {
      await _openProviders();
      return;
    }
    final global = _settings.global;
    final providerChoice = await showAiChoiceDialog(
      context,
      title: 'Chọn nhà cung cấp',
      message:
          'Chọn nhà cung cấp trước, rồi chọn mô hình thuộc nhà cung cấp này.',
      options: [
        for (final profile in providers)
          (
            key: profile.id,
            label: profile.label,
            selected: global.providerId == profile.id,
          ),
      ],
    );
    if (providerChoice == null || !mounted) return;
    final profile = _settings.provider(providerChoice);
    if (profile == null) return;
    if (profile.models.isEmpty) {
      aiShowSnack(context, 'Nhà cung cấp này chưa cấu hình mô hình');
      return;
    }
    final modelChoice = await showAiChoiceDialog(
      context,
      title: 'Chọn mô hình',
      message: profile.label,
      options: [
        for (final id in profile.models)
          (
            key: id,
            label: id,
            selected: global.providerId == profile.id && global.modelId == id,
          ),
      ],
    );
    if (modelChoice == null) return;
    await _saveGlobal(
      _settings.global.copyWith(providerId: profile.id, modelId: modelChoice),
    );
    if (mounted) setState(() => _probeResult = null);
  }

  /// The stored value normalised to one of the three option keys.
  ///
  /// Anything unknown reads as the dotted default - the same normalisation
  /// the old `DropdownButton`'s `value:` did, so a legacy or damaged setting
  /// still highlights a row in the picker instead of leaving it unselected.
  static String _markStyleKey(String style) => switch (style) {
    'off' => 'off',
    'solid' => 'solid',
    _ => 'dotted',
  };

  /// The label of the 「修改标记」 row.
  ///
  /// The stored value has three shapes - `off`, `solid` and anything else for
  /// the dotted default - and the row shows the same words the picker offers.
  static String _markStyleLabel(String style) => switch (style) {
    'off' => 'Đóng',
    'solid' => 'Nét liền',
    _ => 'Đường chấm tương phản thấp',
  };

  /// Picks the 「修改标记」 style.
  ///
  /// This uses the shared choice dialog like every other AI setting, so the
  /// row reads the same as its neighbours. A `DropdownButton` here drew its
  /// own 2dp menu on the canvas colour, which made this one row look like a
  /// different control from the "播放页布局" picker beside it.
  Future<void> _pickMarkStyle(BuildContext context, String current) async {
    const options = [
      (key: 'dotted', label: 'Đường chấm tương phản thấp'),
      (key: 'solid', label: 'Nét liền'),
      (key: 'off', label: 'Đóng'),
    ];
    final choice = await showAiChoiceDialog(
      context,
      title: 'Chỉnh sửa đánh dấu',
      options: [
        for (final option in options)
          (
            key: option.key,
            label: option.label,
            selected: option.key == _markStyleKey(current),
          ),
      ],
    );
    if (choice == null || !mounted) return;
    await _saveGlobal(_settings.global.copyWith(markStyle: choice));
  }

  /// Picks the 「预校对范围」 chapter count.
  Future<void> _pickPrefetchRange(BuildContext context, int current) async {
    final choice = await showAiChoiceDialog(
      context,
      title: 'Phạm vi hiệu đính trước',
      options: [
        for (final count in const [1, 2, 3])
          (
            key: '$count',
            label: '$count chương',
            selected: count == current.clamp(1, 3),
          ),
      ],
    );
    if (choice == null || !mounted) return;
    final count = int.tryParse(choice);
    if (count == null) return;
    await _saveGlobal(_settings.global.copyWith(maxPrefetchChapters: count));
  }

  Future<void> _openProviders() async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const AiProviderPage()));
    if (!mounted) return;
    final global = _settings.global;
    var profile = _settings.provider(global.providerId);
    profile ??= _settings.providers.isEmpty ? null : _settings.providers.first;
    if (profile != null) {
      final model = profile.models.contains(global.modelId)
          ? global.modelId
          : (profile.models.isEmpty ? null : profile.models.first);
      if (global.providerId != profile.id || global.modelId != model) {
        await _saveGlobal(
          global.copyWith(providerId: profile.id, modelId: model),
        );
      }
    }
    await _reloadBudget();
    if (mounted) setState(() => _probeResult = null);
  }

  Future<AiModelCapability> _probeWithConfirmation(
    AiProviderProfile profile,
    String apiKey,
    String model,
    AiOutputMode outputMode,
  ) async {
    Future<AiModelCapability> attempt({bool confirmedOverBudget = false}) =>
        AiProbeService.instance.probe(
          profile: profile,
          apiKey: apiKey,
          model: model,
          outputMode: outputMode,
          timeout: Duration(seconds: _settings.global.requestTimeoutSeconds),
          confirmedOverBudget: confirmedOverBudget,
        );
    try {
      return await attempt();
    } on AiNetworkException catch (error) {
      if (error.code != 'BUDGET_CONFIRM' || !mounted) rethrow;
      final confirmed = await showAiBudgetDialog(context, error.message);
      if (!confirmed) {
        throw const AiNetworkException(
          'BUDGET_CANCELLED',
          'Đã hủy kiểm tra kết nối lần này',
        );
      }
      return attempt(confirmedOverBudget: true);
    }
  }

  Future<void> _testConnection() async {
    final global = _settings.global;
    final profile = _settings.provider(global.providerId);
    if (profile == null) {
      aiShowSnack(context, 'Hãy cấu hình nhà cung cấp trước');
      return;
    }
    final model = global.modelId;
    if (model == null || model.trim().isEmpty) {
      aiShowSnack(context, 'Hãy chọn mô hình cho nhà cung cấp trước');
      return;
    }
    final apiKey = await _credentials.read(profile.credentialRef);
    if (apiKey == null) {
      if (!mounted) return;
      aiShowSnack(context, 'Hãy nhập API Key trước');
      return;
    }
    setState(() {
      _probing = true;
      _probeResult = null;
    });
    try {
      final capability = await _probeWithConfirmation(
        profile,
        apiKey,
        model,
        profile.outputMode,
      );
      await _settings.saveCapability(capability);
      if (!mounted) return;
      setState(() => _probeResult = capability);
      aiShowSnack(
        context,
        capability.ok
            ? 'Kết nối đạt'
            : 'Kết nối thất bại: ${capability.detail ?? 'Nguyên nhân không rõ'}',
      );
      await _reloadBudget();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Kiểm tra kết nối thất bại: $error');
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _editPrompt() async {
    final global = _settings.global;
    final current = global.behaviorPrompt ?? kAiDefaultBehaviorPrompt;
    final text = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => AiPromptEditorPage(
          title: 'Chỉnh sửa prompt toàn cục',
          hint: 'Để trống nghĩa là dùng prompt tích hợp sẵn',
          initial: current,
          allowEmpty: true,
        ),
      ),
    );
    if (text == null || !mounted) return;
    final trimmed = text.trim();
    final next = trimmed.isEmpty || trimmed == kAiDefaultBehaviorPrompt.trim()
        ? null
        : text;
    await _saveGlobal(global.copyWith(behaviorPrompt: next));
  }

  double _ratio(num used, num limit) => limit <= 0 ? 0 : used / limit;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _settings,
      builder: (context, _) => SettingsScaffold(
        title: 'Tối ưu đọc AI',
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (!_settings.isAvailable) ...[
              AiInfoCard(
                title: 'Lưu trữ cài đặt AI không khả dụng',
                body: _settings.status ?? 'Hộp cài đặt mã hóa không thể mở, chỉnh sửa sẽ không thể lưu.',
                tone: AiStatusTone.warn,
                icon: Icons.warning_amber_outlined,
              ),
              const SizedBox(height: 12),
            ],
            GestureDetector(
              onLongPress: _showDeviceToggle,
              child: _budgetSummaryCard(context),
            ),
            const SizedBox(height: 16),
            const SettingsSectionHeader(title: 'Nhà cung cấp và model'),
            const SizedBox(height: 8),
            _cloudCard(context),
            const SizedBox(height: 16),
            const SettingsSectionHeader(title: 'Hiển thị'),
            const SizedBox(height: 8),
            _displayCard(context),
            const SizedBox(height: 16),
            const SettingsSectionHeader(title: 'Hành vi hiệu đính'),
            const SizedBox(height: 8),
            _promptCard(context),
            const SizedBox(height: 16),
            const SettingsSectionHeader(title: 'Hiệu đính trước'),
            const SizedBox(height: 8),
            _prefetchCard(context),
            const SizedBox(height: 16),
            const SettingsSectionHeader(title: 'Ngân sách và mức sử dụng'),
            const SizedBox(height: 8),
            _budgetCard(context),
            const SizedBox(height: 16),
            const SettingsSectionHeader(title: 'Nâng cao'),
            const SizedBox(height: 8),
            _advancedCard(context),
          ],
        ),
      ),
    );
  }

  Widget _budgetSummaryCard(BuildContext context) {
    final palette = HomePalette.of(context);
    final global = _settings.global;
    final profile = _settings.provider(global.providerId);
    final daily = _budget?.daily;
    final tokens = daily?.tokenSum ?? 0;
    final requests = daily?.totalRequestCount ?? 0;
    final currency = daily?.currency ?? global.costCurrency;
    final tokenRatio = _ratio(tokens, global.dailyTokenLimit);
    final requestRatio = _ratio(requests, global.dailyRequestLimit);
    final costRatio = global.dailyCostLimit == null
        ? 0.0
        : _ratio((daily?.costMicros ?? 0) / 1000000, global.dailyCostLimit!);
    final ratio = math.max(tokenRatio, math.max(requestRatio, costRatio));
    final cost = aiFormatCostMicros(daily?.costMicros ?? 0, currency);
    final model = global.modelId?.trim();
    final status = profile == null
        ? 'Chưa cấu hình'
        : _probeResult?.ok == true
        ? 'Đã kết nối'
        : 'Đã cấu hình';
    final subtitle = profile == null
        ? 'Chưa cấu hình nhà cung cấp'
        : '${profile.label}${model == null || model.isEmpty ? '' : '，$model'}，$status';
    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: palette.soft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  LucideIcons.sparkles,
                  size: 22,
                  color: palette.accentText,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tối ưu đọc AI',
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
              SettingsSwitch(
                value: global.enabled,
                onChanged: _toggleEnabled,
                semanticLabel: 'Công tắc tổng tối ưu đọc AI',
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Hôm nay ${aiFormatTokens(tokens)} tokens, ước tính $cost',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ),
              Text(
                aiFormatPercent(ratio),
                style: TextStyle(fontSize: 12, color: palette.muted),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              minHeight: 4,
              color: palette.ink,
              backgroundColor: palette.line,
            ),
          ),
        ],
      ),
    );
  }

  Widget _cloudCard(BuildContext context) {
    final global = _settings.global;
    final profile = _settings.provider(global.providerId);
    final probe = _probeResult;
    final probeText = _probing
        ? 'Đang kiểm tra'
        : probe == null
        ? 'Chưa kiểm tra'
        : probe.ok
        ? 'Đạt'
        : 'Thất bại';
    return SettingsGroupCard(
      children: [
        SettingsRow(
          icon: Icons.dns_outlined,
          title: 'Nhà cung cấp',
          value: profile?.label ?? 'Chưa cấu hình',
          onTap: _openProviders,
        ),
        SettingsRow(
          icon: Icons.memory,
          title: 'Mô hình',
          value: global.modelId ?? 'Chưa chọn',
          onTap: _pickModel,
        ),
        SettingsRow(
          icon: Icons.wifi_tethering,
          title: 'Kiểm tra kết nối',
          subtitle: probe != null && !probe.ok ? probe.detail : null,
          showChevron: false,
          trailing: _probing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : probe == null
              ? null
              : AiStatusPill(
                  label: probeText,
                  tone: probe.ok ? AiStatusTone.ok : AiStatusTone.error,
                ),
          onTap: _probing ? null : _testConnection,
        ),
      ],
    );
  }

  Widget _displayCard(BuildContext context) {
    final global = _settings.global;
    return SettingsGroupCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Chế độ hiển thị',
                style: TextStyle(
                  fontSize: 15,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: HomePalette.of(context).ink,
                ),
              ),
              const SizedBox(height: 10),
              AiModeSelector(
                value: global.displayMode,
                onChanged: (mode) =>
                    _saveGlobal(_settings.global.copyWith(displayMode: mode)),
              ),
            ],
          ),
        ),
        SettingsRow(
          icon: Icons.format_color_text,
          title: 'Chỉnh sửa đánh dấu',
          // The same picker the other AI settings use. A raw `DropdownButton`
          // drew its own 2dp menu on the canvas colour, so this row looked
          // like a different control from the "播放页布局" picker next to it.
          value: _markStyleLabel(global.markStyle),
          onTap: () => _pickMarkStyle(context, global.markStyle),
        ),
      ],
    );
  }

  Widget _promptCard(BuildContext context) {
    final global = _settings.global;
    return SettingsGroupCard(
      children: [
        SettingsRow(
          icon: Icons.text_fields,
          title: 'Đến từ bị chặn',
          subtitle: 'Bổ sung từ bị che và từ thay thế đồng âm theo ngữ cảnh',
          trailing: SettingsSwitch(
            value: global.restoreCensoredWords,
            onChanged: (value) => _saveGlobal(
              _settings.global.copyWith(restoreCensoredWords: value),
            ),
            semanticLabel: 'Đến từ bị chặn',
          ),
        ),
        SettingsRow(
          icon: Icons.article_outlined,
          title: 'Prompt',
          value: global.behaviorPrompt == null
              ? 'Mặc định (hiệu đính thận trọng)'
              : 'Tùy chỉnh',
          onTap: _editPrompt,
        ),
      ],
    );
  }

  Widget _prefetchCard(BuildContext context) {
    final palette = HomePalette.of(context);
    final global = _settings.global;
    final ratio = _triggerRatio ?? global.prefetchTriggerRatio;
    return SettingsGroupCard(
      children: [
        SettingsRow(
          icon: Icons.download_for_offline_outlined,
          title: global.maxPrefetchChapters > 1
              ? 'Hiệu đính trước các chương tiếp theo'
              : 'Hiệu đính trước chương tiếp theo',
          subtitle:
              'Tự động rà soát khi đọc đến ${aiFormatPercent(ratio)}'
              '${global.maxPrefetchChapters > 1 ? '${global.maxPrefetchChapters} chương tiếp theo' : 'Chương sau'}',
          trailing: SettingsSwitch(
            value: global.prefetchEnabled,
            onChanged: (value) =>
                _saveGlobal(_settings.global.copyWith(prefetchEnabled: value)),
            semanticLabel: 'Hiệu đính trước',
          ),
        ),
        SettingsRow(
          icon: Icons.format_list_numbered,
          title: 'Phạm vi hiệu đính trước',
          value: '${global.maxPrefetchChapters.clamp(1, 3)} chương',
          onTap: () => _pickPrefetchRange(context, global.maxPrefetchChapters),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Điểm kích hoạt',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: palette.ink,
                      ),
                    ),
                  ),
                  Text(
                    aiFormatPercent(ratio),
                    style: TextStyle(fontSize: 13, color: palette.muted),
                  ),
                ],
              ),
              Slider(
                value: ratio.clamp(0.0, 0.9),
                min: 0,
                max: 0.9,
                divisions: 18,
                label: aiFormatPercent(ratio),
                onChanged: (value) => setState(() => _triggerRatio = value),
                onChangeEnd: (value) async {
                  await _saveGlobal(
                    _settings.global.copyWith(prefetchTriggerRatio: value),
                  );
                  if (!mounted) return;
                  setState(() => _triggerRatio = null);
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final tick in const ['0', '25', '50', '75', '90'])
                    Text(
                      tick,
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _budgetCard(BuildContext context) {
    final global = _settings.global;
    final daily = _budget?.daily;
    final currency = daily?.currency ?? global.costCurrency;
    final dailyCostText = global.dailyCostLimit == null
        ? 'Chưa đặt giới hạn'
        : aiFormatCostMicros(
            (global.dailyCostLimit! * 1000000).round(),
            currency,
          );
    final bookCostText = global.bookCostLimit == null
        ? 'Chưa đặt giới hạn'
        : aiFormatCostMicros(
            (global.bookCostLimit! * 1000000).round(),
            currency,
          );
    return SettingsGroupCard(
      children: [
        SettingsRow(
          icon: Icons.insights_outlined,
          title: 'Lượng dùng hôm nay',
          value:
              '${aiFormatTokens(daily?.tokenSum ?? 0)} tokens / '
              '${daily?.totalRequestCount ?? 0} lần',
          onTap: () async {
            await Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => const AiUsagePage(
                  bookId: _globalBookId,
                  title: 'Mức dùng và chi phí',
                  includeBook: false,
                ),
              ),
            );
            if (!mounted) return;
            await _reloadBudget();
          },
        ),
        SettingsRow(
          icon: Icons.toll_outlined,
          title: 'Giới hạn hằng ngày',
          value:
              '${aiFormatTokens(global.dailyTokenLimit)} tokens / '
              '${global.dailyRequestLimit} lần',
          onTap: _editDailyLimits,
        ),
        SettingsRow(
          icon: Icons.menu_book_outlined,
          title: 'Giới hạn mỗi cuốn',
          value:
              '${aiFormatTokens(global.bookTokenLimit)} tokens / '
              '${global.bookRequestLimit} lần',
          onTap: _editBookLimits,
        ),
        SettingsRow(
          icon: Icons.price_change_outlined,
          title: 'Đơn giá chi phí',
          value: _settings.rates.isEmpty
              ? 'Chưa cấu hình'
              : '${_settings.rates.length} mục',
          onTap: () async {
            await Navigator.of(
              context,
            ).push<void>(MaterialPageRoute(builder: (_) => const AiRatePage()));
            if (mounted) setState(() {});
          },
        ),
        SettingsRow(
          icon: Icons.payments_outlined,
          title: 'Giới hạn chi phí',
          value: dailyCostText,
          onTap: () async {
            final result = await showAiCostDialog(
              context,
              title: 'Giới hạn chi phí mỗi ngày',
              label: 'Số tiền',
              currency: currency,
              initial: global.dailyCostLimit,
            );
            if (!result.saved) return;
            await _saveGlobal(
              _settings.global.copyWith(dailyCostLimit: result.value),
            );
          },
        ),
        SettingsRow(
          icon: Icons.account_balance_wallet_outlined,
          title: 'Giới hạn chi phí mỗi cuốn',
          value: bookCostText,
          onTap: () async {
            final result = await showAiCostDialog(
              context,
              title: 'Giới hạn chi phí mỗi cuốn',
              label: 'Số tiền',
              currency: currency,
              initial: global.bookCostLimit,
            );
            if (!result.saved) return;
            await _saveGlobal(
              _settings.global.copyWith(bookCostLimit: result.value),
            );
          },
        ),
      ],
    );
  }

  Future<void> _editDailyLimits() async {
    final global = _settings.global;
    final result = await showAiLimitDialog(
      context,
      title: 'Giới hạn hằng ngày',
      tokenInitial: global.dailyTokenLimit,
      requestInitial: global.dailyRequestLimit,
      tokenLabel: 'Giới hạn Token hằng ngày',
      requestLabel: 'Giới hạn số lần yêu cầu hằng ngày',
    );
    if (result == null || !mounted) return;
    await _saveGlobal(
      _settings.global.copyWith(
        dailyTokenLimit: result.tokens,
        dailyRequestLimit: result.requests,
      ),
    );
  }

  Future<void> _editBookLimits() async {
    final global = _settings.global;
    final result = await showAiLimitDialog(
      context,
      title: 'Giới hạn mỗi cuốn',
      tokenInitial: global.bookTokenLimit,
      requestInitial: global.bookRequestLimit,
      tokenLabel: 'Giới hạn Token mỗi cuốn',
      requestLabel: 'Giới hạn số lần yêu cầu mỗi cuốn',
    );
    if (result == null || !mounted) return;
    await _saveGlobal(
      _settings.global.copyWith(
        bookTokenLimit: result.tokens,
        bookRequestLimit: result.requests,
      ),
    );
  }

  Widget _advancedCard(BuildContext context) {
    final consented = _settings.device.cloudConsent;
    return SettingsGroupCard(
      children: [
        SettingsRow(
          icon: Icons.science_outlined,
          title: 'Bàn thử AI',
          subtitle: 'Kiểm tra mẫu, kiểm tra JSON và xem trước yêu cầu',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const DeveloperToolsPage()),
          ),
        ),
        if (consented)
          SettingsRow(
            icon: Icons.cloud_outlined,
            title: 'Ủy quyền tải lên nội dung',
            trailing: TextButton(
              onPressed: _toggleConsent,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Hoàn tác'),
            ),
          ),
        SettingsRow(
          icon: Icons.inventory_2_outlined,
          title: 'Sao lưu dữ liệu AI',
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const LibraryBackupPage()),
          ),
        ),
        SettingsRow(
          icon: Icons.delete_sweep_outlined,
          title: 'Quản lý cache AI',
          subtitle:
              'Dọn kết quả hiệu đính chính thức theo sách hoặc theo chương',
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const AiCacheManagePage()),
          ),
        ),
      ],
    );
  }

  Future<void> _showDeviceToggle() async {
    var disabled = _settings.device.deviceDisabled;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Tắt yêu cầu AI trên máy này'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Dùng để xử lý sự cố. Sau khi bật, mọi sách không còn gửi yêu cầu; cache và phản hồi vẫn giữ.',
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Tắt trên máy này'),
                value: disabled,
                onChanged: (value) => setDialogState(() => disabled = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () async {
                if (disabled) _controller.cancelPrefetch();
                await _settings.saveDevice(
                  _settings.device.copyWith(deviceDisabled: disabled),
                );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) setState(() {});
              },
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );
  }
}
