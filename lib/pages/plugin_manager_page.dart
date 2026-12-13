import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../services/plugin_manager.dart';
import 'plugin_discover_page.dart';
import 'plugin_novel_pages.dart';

class PluginManagerPage extends StatefulWidget {
  const PluginManagerPage({super.key});

  @override
  State<PluginManagerPage> createState() => _PluginManagerPageState();
}

class _PluginManagerPageState extends State<PluginManagerPage> {
  final _manager = PluginManager.instance;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _manager.addListener(_onChanged);
    _manager.init();
  }

  @override
  void dispose() {
    _manager.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _pickAndImportZip() async {
    const group = XTypeGroup(label: 'Gói plugin ZIP', extensions: ['zip']);
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null || !mounted) return;
    await _inspectAndConfirmInstall(file.path);
  }

  Future<void> _restoreDefaultPlugins() async {
    try {
      final restored = await _manager.restoreDefaultPlugins();
      if (!mounted) return;
      setState(() {
        _statusMessage = restored.isEmpty
            ? 'Tất cả plugin chính thức mặc định đã cài đặt'
            : 'Đã khôi phục ${restored.length} plugin chính thức mặc định: ${restored.map((e) => e.name).join('、')}';
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Khôi phục plugin mặc định thất bại: $e')),
      );
    }
  }

  Future<void> _inspectAndConfirmInstall(String zipPath) async {
    PluginInspection inspection;
    try {
      inspection = _manager.inspectZip(zipPath);
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().contains('Permission denied')
          ? 'Không thể đọc đường dẫn này (quyền lưu trữ hệ thống bị hạn chế), vui lòng qua trình chọn tệp hệ thống 「Nhập ZIP」 để chọn tệp.'
          : 'Kiểm chứng ZIP thất bại: $e';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return;
    }

    if (!mounted) return;
    final existing = _manager.findById(inspection.id);
    final isUpgrade = existing != null;
    final isDowngrade =
        existing != null &&
        comparePluginSemver(inspection.version, existing.version) < 0;
    final publisherChanged =
        existing != null && existing.publisher != inspection.publisher;

    final dialogTitle = isDowngrade
        ? (inspection.isOfficial
              ? 'Ghi đè hạ cấp plugin nguồn truyện chính thức'
              : 'Cảnh báo ghi đè hạ cấp plugin bên thứ ba')
        : isUpgrade
        ? (inspection.isOfficial
              ? 'Ghi đè nâng cấp plugin nguồn truyện chính thức'
              : 'Cảnh báo ghi đè nâng cấp plugin bên thứ ba')
        : (inspection.isOfficial
              ? 'Cài đặt plugin nguồn truyện chính thức'
              : 'Cảnh báo cài đặt plugin nguồn truyện bên thứ ba');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(dialogTitle),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isUpgrade
                    ? '${inspection.name}  v${existing.version} → v${inspection.version}'
                    : '${inspection.name}  v${inspection.version}',
              ),
              const SizedBox(height: 4),
              Text(
                'ID: ${inspection.id}\nTác giả: ${inspection.author}\nDấu hiệu xuất bản: ${inspection.isOfficial ? "Chính thức phát hành" : "Plugin bên thứ ba (không phải chữ ký chính thức)"}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              if (isUpgrade) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (isDowngrade ? Colors.orange : Colors.blue)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isDowngrade
                        ? 'Lưu ý: Phiên bản gói nhập (v${inspection.version}) thấp hơn phiên bản hiện tại (v${existing.version}), sẽ ghi đè hạ cấp và giữ lại bộ nhớ riêng cách ly, trạng thái bật và cài đặt nguồn truyện.'
                        : 'Sẽ cập nhật ghi đè gói plugin, giữ nguyên bộ nhớ riêng cách ly hiện có, trạng thái bật và cài đặt nguồn truyện.',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              if (publisherChanged) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.12),
                    border: Border.all(color: Colors.red),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Lưu ý: mã định danh nhà phát hành đã thay đổi (${existing.publisher} → ${inspection.publisher}), phiên bản mới sẽ dùng không gian tên lưu trữ cách ly riêng.',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (!inspection.isOfficial)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Plugin này đến từ bên thứ ba và không có chữ ký chính thức. Vui lòng xác nhận nguồn đáng tin cậy trước khi cài đặt.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              if (inspection.usesSignedRequests) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.deepOrange.withValues(alpha: 0.15),
                    border: Border.all(color: Colors.deepOrange),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '【Tuyên bố khả năng yêu cầu ký thay của lõi】\nPlugin này xin truy cập các tên miền sau thông qua ký thay của lõi:\n${inspection.signedRequestHosts.join("、")}\nLõi chỉ chèn chữ ký thay và giới hạn tần suất riêng, không để lộ thuật toán hay mã định danh thiết bị cho plugin.',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Text(
                'Khả năng khai báo: ${inspection.capabilities.join(", ")}\nTên miền mạng thông thường: ${inspection.httpHosts.isEmpty ? "Không có" : inspection.httpHosts.join(", ")}\nBộ nhớ riêng: ${inspection.storage ? "Có" : "Không"}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isDowngrade
                  ? 'Xác nhận ghi đè hạ cấp'
                  : (isUpgrade
                        ? 'Xác nhận ghi đè nâng cấp'
                        : 'Đã biết rủi ro, xác nhận cài đặt'),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    try {
      final installed = await _manager.installZip(zipPath);
      if (!mounted) return;
      setState(
        () => _statusMessage = isDowngrade
            ? 'Đã ghi đè hạ cấp: ${installed.name} v${existing.version} → v${installed.version} (dữ liệu và cài đặt đã được giữ lại)'
            : isUpgrade
            ? 'Đã ghi đè nâng cấp: ${installed.name} v${existing.version} → v${installed.version} (dữ liệu và cài đặt đã được giữ lại)'
            : 'Đã cài đặt và bật: ${installed.name} v${installed.version}',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Cài đặt thất bại: $e')));
    }
  }

  void _showLogs(InstalledPlugin plugin) {
    final logs = _manager.getLogs(plugin.id);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Nhật ký chạy ${plugin.name}'),
        content: SizedBox(
          width: double.maxFinite,
          child: logs.isEmpty
              ? const Text(
                  'Chưa có nhật ký (sau khi gọi plugin một lần sẽ ghi lại)',
                )
              : SingleChildScrollView(
                  child: Text(
                    logs.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  void _showIsolationSelfCheck(InstalledPlugin plugin) {
    final res = _manager.verifyStorageIsolation(plugin);
    final ok = res['ok'] == true;
    String shortHash(Object? raw) {
      final s = (raw ?? '').toString();
      return s.length > 12 ? s.substring(0, 12) : s;
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          ok
              ? 'Tự kiểm tra bộ nhớ cách ly và phiên: Đạt'
              : 'Tự kiểm tra bộ nhớ cách ly bất thường',
        ),
        content: SingleChildScrollView(
          child: Text(
            ok
                ? 'Nguồn truyện: ${plugin.name}\n'
                      'Nhà phát hành: ${plugin.publisherTrustLabel} (${plugin.publisher})\n'
                      'Không gian tên: ${shortHash(res['selfNamespace'])}...\\n\\n'
                      '1. Giá trị thăm dò đọc/ghi của plugin này: Trúng (${res['selfValue']})\\n'
                      '2. Cùng ID nguồn truyện khác nhà phát hành (${shortHash(res['diffPublisherNamespace'])}...) đọc: null (không nhiễu chéo)\n'
                      '3. Cùng nhà phát hành khác ID nguồn truyện (${shortHash(res['diffSourceNamespace'])}...) đọc: null (không nhiễu chéo)\n'
                      '4. Trạng thái đăng nhập tài khoản Fanqie thật của máy chủ: hoàn toàn cách ly, không tiếp xúc'
                : 'Tự kiểm tra thất bại: ${res['error'] ?? res}',
            style: const TextStyle(fontSize: 13),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plugins = _manager.plugins;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Plugin nguồn truyện'),
        actions: [
          TextButton.icon(
            onPressed: _restoreDefaultPlugins,
            icon: const Icon(Icons.restore),
            label: const Text('Khôi phục mặc định'),
          ),
          TextButton.icon(
            onPressed: _pickAndImportZip,
            icon: const Icon(Icons.add),
            label: const Text('Nhập ZIP'),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_statusMessage != null)
            MaterialBanner(
              content: Text(_statusMessage!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _statusMessage = null),
                  child: const Text('Đã hiểu'),
                ),
              ],
            ),
          Expanded(
            child: plugins.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Chưa cài đặt plugin nguồn truyện\nNhấn 「Khôi phục plugin chính thức mặc định」 để cài lại nguồn truyện tích hợp sẵn, hoặc nhấn 「Nhập ZIP」 ở góc trên bên phải để cài thủ công hoặc nâng cấp ghi đè gói plugin',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.tonalIcon(
                            onPressed: _restoreDefaultPlugins,
                            icon: const Icon(Icons.restore),
                            label: const Text(
                              'Khôi phục plugin chính thức mặc định',
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: plugins.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final item = plugins[i];
                      final corrupted = _manager.isPluginCorrupted(item);
                      final cs = Theme.of(ctx).colorScheme;
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${item.name}  v${item.version}',
                                      style: Theme.of(ctx)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                  if (corrupted) ...[
                                    Chip(
                                      label: Text(
                                        'Tệp bị hỏng',
                                        style: TextStyle(
                                          color: cs.onErrorContainer,
                                        ),
                                      ),
                                      backgroundColor: cs.errorContainer,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Chip(
                                    label: Text(
                                      item.isBuiltIn
                                          ? 'Chính thức tích hợp sẵn'
                                          : item.publisherTrustLabel,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  Switch(
                                    value: item.enabled,
                                    onChanged: (v) =>
                                        _manager.setEnabled(item.id, v),
                                  ),
                                ],
                              ),
                              Text(
                                '${item.id} · ${item.author}\nKhông gian tên cách ly: ${item.storageNamespaceKey}',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                              if (corrupted)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    item.isBuiltIn
                                        ? 'Phát hiện tệp plugin bị thiếu hoặc kiểm tra bất thường, nhấn 「Khôi phục sửa chữa」 có thể khôi phục từ gói tích hợp sẵn.'
                                        : 'Phát hiện tệp plugin bên thứ ba bị thiếu hoặc kiểm tra bất thường, vui lòng 「Nhập ZIP」 lại để ghi đè sửa chữa hoặc gỡ cài đặt.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: cs.error,
                                    ),
                                  ),
                                ),
                              if (item.signedRequestHosts.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Tên miền ký thay của lõi: ${item.signedRequestHosts.join(", ")}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.deepOrange,
                                    ),
                                  ),
                                ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  if (corrupted && item.isBuiltIn)
                                    FilledButton.icon(
                                      onPressed: () async {
                                        final repaired = await _manager
                                            .repairPlugin(item.id);
                                        if (!mounted) return;
                                        setState(() {
                                          _statusMessage = repaired != null
                                              ? 'Đã sửa và khôi phục: ${repaired.name} v${repaired.version}'
                                              : 'Sửa chữa thất bại, vui lòng thử lại';
                                        });
                                      },
                                      icon: const Icon(
                                        Icons.build_outlined,
                                        size: 16,
                                      ),
                                      label: const Text(
                                        'Sửa chữa và khôi phục',
                                      ),
                                    ),
                                  if (!corrupted &&
                                      item.enabled &&
                                      item.supportsDiscover)
                                    FilledButton.tonal(
                                      onPressed: () {
                                        Navigator.of(ctx).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => PluginDiscoverPage(
                                              plugin: item,
                                            ),
                                          ),
                                        );
                                      },
                                      child: const Text('Mở khám phá thể loại'),
                                    ),
                                  if (!corrupted &&
                                      item.enabled &&
                                      item.supportsNovelFullChain)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: FilledButton.tonal(
                                        onPressed: () {
                                          Navigator.of(ctx).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) =>
                                                  PluginNovelSearchPage(
                                                    plugin: item,
                                                  ),
                                            ),
                                          );
                                        },
                                        child: const Text('Mở tìm kiếm truyện'),
                                      ),
                                    ),
                                  const SizedBox(width: 4),
                                  PopupMenuButton<String>(
                                    tooltip: 'Thêm thao tác',
                                    onSelected: (action) {
                                      if (action == 'logs') {
                                        _showLogs(item);
                                      } else if (action == 'sandbox_check') {
                                        _manager.runSandboxSelfCheck(item);
                                        _showLogs(item);
                                      } else if (action == 'isolation_check') {
                                        _showIsolationSelfCheck(item);
                                      } else if (action == 'clear_private') {
                                        final cleared = _manager
                                            .clearPrivateData(item);
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              cleared
                                                  ? 'Đã xóa bộ nhớ riêng và phiên của 「${item.name}」'
                                                  : 'Thư mục lưu trữ riêng chưa có dữ liệu hoặc máy chủ chưa sẵn sàng',
                                            ),
                                          ),
                                        );
                                      } else if (action == 'uninstall') {
                                        _manager.uninstall(item.id);
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'logs',
                                        child: Text('Xem nhật ký chạy'),
                                      ),
                                      PopupMenuItem(
                                        value: 'isolation_check',
                                        child: Text(
                                          'Gỡ lỗi: tự kiểm tra cách ly lưu trữ và phiên',
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'clear_private',
                                        child: Text(
                                          'Xóa dữ liệu riêng tư và phiên',
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'sandbox_check',
                                        child: Text(
                                          'Gỡ lỗi: chạy tự kiểm tra chặn sandbox',
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'uninstall',
                                        child: Text('Gỡ cài đặt plugin'),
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
