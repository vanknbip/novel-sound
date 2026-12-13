import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/backend_service.dart';
import '../../services/local_proxy_discovery.dart';
import '../../services/desktop_platform.dart';
import '../../services/linux_platform.dart';
import '../../services/network_proxy_preferences.dart';
import '../wenku/wenku_ui.dart';
import 'settings_archive_rows.dart';

/// The saved policy is deployed to the Rust core before any upstream client starts.
class CoreProxySettingsPanel extends StatefulWidget {
  const CoreProxySettingsPanel({super.key, this.discover, this.applyChanges});

  final Future<List<LocalProxyCandidate>> Function()? discover;
  final Future<void> Function()? applyChanges;

  @override
  State<CoreProxySettingsPanel> createState() => _CoreProxySettingsPanelState();
}

class _CoreProxySettingsPanelState extends State<CoreProxySettingsPanel> {
  final _address = TextEditingController();
  bool _enabled = false;
  bool _loading = true;
  bool _discovering = false;
  bool _saving = false;
  bool _error = false;
  bool _loadFailed = false;
  String? _message;
  String? _addressError;
  String? _discoveryMessage;
  List<LocalProxyCandidate> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final config = await NetworkProxyPreferences.instance.load();
      if (!mounted) return;
      setState(() {
        _enabled = config.enabled;
        _address.text = config.url;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
        _error = true;
        _message =
            'Đọc cấu hình proxy thất bại, hãy chọn cách kết nối rồi lưu lại.';
      });
    }
  }

  Future<void> _discover() async {
    if (_discovering || _saving || _loading) return;
    setState(() {
      _discovering = true;
      _candidates = const [];
      _discoveryMessage = null;
    });
    try {
      final candidates =
          await (widget.discover ?? LocalProxyDiscovery().discover)();
      if (!mounted) return;
      setState(() {
        _candidates = candidates;
        _discoveryMessage = candidates.isEmpty
            ? 'Không phát hiện proxy cục bộ khả dụng, vui lòng khởi động phần mềm proxy trước hoặc điền địa chỉ thủ công.'
            : 'Nhấn để chọn proxy, rồi lưu để áp dụng.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _discoveryMessage = 'Phát hiện thất bại, vui lòng thử lại hoặc điền thủ công địa chỉ proxy.',
      );
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _save() async {
    if (_loading || _saving || _discovering) return;
    final validation = _enabled
        ? NetworkProxyConfig.validateUrl(_address.text)
        : null;
    setState(() {
      _addressError = validation;
      _message = null;
    });
    if (validation != null) return;
    setState(() => _saving = true);
    var persisted = false;
    try {
      await NetworkProxyPreferences.instance.save(
        NetworkProxyConfig(enabled: _enabled, url: _address.text.trim()),
      );
      persisted = true;
      await (widget.applyChanges ??
          BackendService.instance.restartForConfiguration)();
      if (!mounted) return;
      setState(() {
        _error = false;
        _loadFailed = false;
        _message = _enabled
            ? 'Đã áp dụng, yêu cầu lõi sử dụng proxy đã chỉ định'
            : isLinuxDesktop
            ? 'Đã áp dụng, yêu cầu lõi sử dụng kết nối mạng mặc định'
            : 'Đã áp dụng, yêu cầu lõi kết nối trực tiếp';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = persisted
            ? (isLinuxDesktop
                  ? 'Đã lưu, nhưng khởi động lõi thất bại. Vui lòng kiểm tra cấu hình rồi áp dụng lại, hoặc khôi phục kết nối mặc định.'
                  : 'Đã lưu, nhưng khởi động lõi thất bại. Vui lòng kiểm tra cấu hình rồi áp dụng lại, hoặc chọn kết nối trực tiếp.')
            : 'Lưu cấu hình proxy thất bại, vui lòng thử lại.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _loading || _saving || _discovering;
    return ContentPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppText(
            'Proxy mạng lõi',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          SettingsToggleRow(
            icon: CupertinoIcons.arrow_right_arrow_left,
            title: 'Sử dụng proxy được chỉ định',
            description: _loading
                ? 'Đang đọc cấu hình…'
                : _loadFailed
                ? 'Đọc cấu hình thất bại, lưu lại rồi sẽ có hiệu lực'
                : _enabled
                ? 'API lõi Rust, phân đoạn media mã hóa và tải video đều đi qua proxy'
                : isLinuxDesktop
                ? 'Kết nối mặc định giữ tuyến hệ thống và proxy môi trường'
                : 'Mặc định kết nối trực tiếp, bỏ qua proxy hệ thống và biến môi trường proxy',
            value: _enabled,
            optimistic: false,
            onChanged: busy
                ? null
                : (value) => setState(() {
                    _enabled = value;
                    _message = null;
                    _addressError = null;
                  }),
          ),
          if (isLinuxDesktop) ...[
            const SizedBox(height: 10),
            const AppText(
              'Mạng thường và TUN/VPN không cần điền cổng proxy. Kết nối mặc định giữ proxy môi trường; chỉ bật khi cần chỉ định proxy HTTP/SOCKS.',
              style: TextStyle(fontSize: 12, height: 1.6),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('core-proxy-address'),
            controller: _address,
            enabled: _enabled && !busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {
              _addressError = null;
              _message = null;
            }),
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: 'Địa chỉ proxy',
              hintText: 'http://127.0.0.1:7890',
              errorText: _addressError,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          AppText(
            'Hỗ trợ HTTP, HTTPS, SOCKS5 / SOCKS5h, không cần tài khoản mật khẩu. Khi proxy lỗi sẽ báo lỗi trực tiếp, không quay về kết nối trực tiếp.',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          if (isWindowsDesktop || widget.discover != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: GlassTextButton(
                onPressed: busy ? null : _discover,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_discovering)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      const ArchiveIcon(CupertinoIcons.search, size: 16),
                    const SizedBox(width: 8),
                    AppText(
                      _discovering
                          ? 'Đang phát hiện…'
                          : 'Phát hiện proxy trên máy này',
                    ),
                  ],
                ),
              ),
            ),
            AppText(
              'Phát hiện cổng lắng nghe trên máy Windows này, ngay cả khi proxy hệ thống tắt cũng có thể phát hiện. Việc phát hiện chỉ truy cập máy này.',
              style: TextStyle(
                fontSize: 12,
                height: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (_discoveryMessage != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: AppText(
                _discoveryMessage!,
                style: const TextStyle(fontSize: 12, height: 1.6),
              ),
            ),
          ],
          for (final candidate in _candidates)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: OutlinedButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _enabled = true;
                        _address.text = candidate.url;
                        _addressError = null;
                        _message = null;
                      }),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(candidate.label),
                  ),
                ),
              ),
            ),
          const Divider(height: 24),
          AppText(
            'Sau khi lưu sẽ khởi động lại lõi, các yêu cầu lõi đang thực hiện sẽ bị gián đoạn một lần. Trình tải xuống Flutter, đăng nhập web và phát không mã hóa không chịu sự kiểm soát của cài đặt này.',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: GlassTextButton(
              onPressed: busy ? null : _save,
              child: AppText(_saving ? 'Đang áp dụng…' : 'Lưu và áp dụng'),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: AppText(
                _message!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: _error ? scheme.error : scheme.onSurface,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
