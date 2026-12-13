import 'package:material_ui/material_ui.dart';

import '../pages/plugin_manager_page.dart';
import '../services/plugin_manager.dart';
import '../widgets/book_source_switcher.dart';
import '../widgets/home/home_shelf.dart';

/// Explicit guidance screen shown whenever strict source separation is active
/// and no healthy book source is available (e.g. the default official plugin is
/// disabled, uninstalled, or corrupted). Never silently falls back to direct
/// Fanqie content endpoints.
class PluginSourceUnavailableView extends StatefulWidget {
  const PluginSourceUnavailableView({
    super.key,
    this.featureLabel = 'Duyệt nội dung',
    this.onRecovered,
    this.reserveBottomDockClearance = false,
  });

  final String featureLabel;
  final void Function(InstalledPlugin plugin)? onRecovered;

  /// Reserve clearance for the floating bottom navigation dock when hosted
  /// directly inside root shell tabs ([HomePage], [PluginDramaTabPage]).
  final bool reserveBottomDockClearance;

  @override
  State<PluginSourceUnavailableView> createState() =>
      _PluginSourceUnavailableViewState();
}

class _PluginSourceUnavailableViewState
    extends State<PluginSourceUnavailableView> {
  bool _restoring = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!PluginManager.instance.isInitialized) {
      PluginManager.instance.init();
    }
  }

  Future<void> _recoverDefault() async {
    setState(() {
      _restoring = true;
      _error = null;
    });
    try {
      final recovered = await PluginManager.instance
          .recoverDefaultOfficialPlugin();
      if (recovered != null && mounted) {
        widget.onRecovered?.call(recovered);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _restoring = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PluginManager.instance,
      builder: (context, _) {
        if (!PluginManager.instance.isInitialized &&
            PluginManager.instance.plugins.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        final cs = Theme.of(context).colorScheme;
        final status = PluginManager.instance.defaultOfficialPluginStatus;

        final (
          IconData icon,
          String title,
          String desc,
          String actionLabel,
        ) = switch (status) {
          DefaultPluginStatus.disabled => (
            Icons.pause_circle_outline,
            'Plugin nguồn truyện chính thức mặc định đã bị tắt',
            'Bản thân ứng dụng đã hoàn toàn tách khỏi giao diện nội dung, sẽ không âm thầm quay lại kết nối trực tiếp. 「${widget.featureLabel}」 hiện không khả dụng, vui lòng bật lại plugin nguồn truyện chính thức, hoặc chuyển sang Legado / nguồn truyện plugin bên thứ ba.',
            'Bật plugin nguồn truyện chính thức bằng một chạm',
          ),
          DefaultPluginStatus.corrupted => (
            Icons.broken_image_outlined,
            'Plugin nguồn truyện chính thức mặc định đã hỏng',
            'Phát hiện tệp plugin chính thức mặc định bị thiếu hoặc kiểm tra bất thường, đã chặn quay lại kết nối trực tiếp. Nhấn nút bên dưới để khôi phục plugin chính thức mặc định từ gói tích hợp sẵn của ứng dụng (kệ sách, lịch sử và tiến độ không bị ảnh hưởng).',
            'Sửa chữa và khôi phục plugin chính thức mặc định',
          ),
          DefaultPluginStatus.missing => (
            Icons.extension_off_outlined,
            'Plugin nguồn truyện chính thức mặc định chưa được cài đặt',
            'Bản thân ứng dụng không còn kết nối trực tiếp giao diện nội dung Fanqie. 「${widget.featureLabel}」 cần plugin nguồn truyện đã bật hoặc nguồn truyện Legado, có thể khôi phục plugin chính thức mặc định tích hợp sẵn bằng một lần nhấn.',
            'Khôi phục plugin chính thức mặc định bằng một chạm',
          ),
          DefaultPluginStatus.ready => (
            Icons.swap_horiz,
            'Chưa chọn nguồn truyện khả dụng',
            'Hãy chọn plugin nguồn truyện đa phương tiện chính thức, plugin bên thứ ba khác hoặc nguồn truyện Legado để tiếp tục duyệt 「${widget.featureLabel}」.',
            'Sử dụng plugin nguồn truyện chính thức mặc định',
          ),
        };

        return LayoutBuilder(
          builder: (context, constraints) {
            final bottomInset = widget.reserveBottomDockClearance
                ? homeBottomClearance(context)
                : MediaQuery.paddingOf(context).bottom + 24;
            final usableHeight = (constraints.maxHeight - bottomInset).clamp(
              0.0,
              double.infinity,
            );
            final compact = usableHeight < 340;
            final primaryButton = FilledButton.icon(
              onPressed: _restoring ? null : _recoverDefault,
              icon: _restoring
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.restore),
              label: Text(actionLabel),
            );
            final switchButton = OutlinedButton.icon(
              onPressed: () => showBookSourceSwitcherSheet(context),
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('Chuyển sang nguồn truyện khác'),
            );
            final manageButton = OutlinedButton.icon(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const PluginManagerPage(),
                  ),
                );
              },
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Quản lý plugin'),
            );

            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                24,
                compact ? 10 : 24,
                24,
                bottomInset,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: double.infinity,
                  minHeight: usableHeight > 40
                      ? usableHeight - (compact ? 10 : 24)
                      : 0,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 580 : 380),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: compact ? 36 : 54, color: cs.primary),
                        SizedBox(height: compact ? 8 : 14),
                        Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                          textAlign: TextAlign.center,
                        ),
                        SizedBox(height: compact ? 6 : 8),
                        Text(
                          desc,
                          style:
                              (compact
                                      ? Theme.of(context).textTheme.bodySmall
                                      : Theme.of(context).textTheme.bodyMedium)
                                  ?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    height: compact ? 1.35 : 1.45,
                                  ),
                          textAlign: TextAlign.center,
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Khôi phục thất bại: $_error',
                            style: TextStyle(color: cs.error, fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                        ],
                        SizedBox(height: compact ? 12 : 20),
                        if (compact)
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              primaryButton,
                              switchButton,
                              manageButton,
                            ],
                          )
                        else ...[
                          primaryButton,
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [switchButton, manageButton],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
