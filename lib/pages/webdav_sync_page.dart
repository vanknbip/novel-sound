import 'package:material_ui/material_ui.dart';

import '../services/app_style_tokens.dart';
import '../widgets/wenku/wenku_ui.dart';
import '../widgets/settings/settings_widgets.dart';
import 'multi_device_sync_page.dart';

class WebDavSyncPage extends StatelessWidget {
  const WebDavSyncPage({super.key});

  @override
  Widget build(BuildContext context) {
    final classic = AppStyleTokens.of(context).isClassic;
    final body = SafeArea(
      top: classic,
      bottom: classic,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: classic
                ? const EdgeInsets.all(16)
                : featurePadding(context),
            children: [
              const Text(
                'Đồng bộ trực tiếp WebDAV phiên bản cũ đã ngừng dùng',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              const Text(
                'Quy trình cũ sẽ mỗi lần đồng bộ dùng bản ghi trên đám mây ghi đè máy này, có thể khôi phục tiến độ đọc mới hơn thành tiến độ cũ.'
                'Sau khi nâng cấp phải xem trước kết quả hợp nhất giữa máy này và đám mây trước, rồi mới lưu và bật đồng bộ tự động.',
              ),
              const SizedBox(height: 20),
              FilledButton(
                key: const ValueKey('open-multi-device-sync'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MultiDeviceSyncPage(),
                  ),
                ),
                child: const Text('Mở cài đặt đồng bộ đa thiết bị'),
              ),
              const SizedBox(height: 16),
              const Text(
                'Địa chỉ và tài khoản WebDAV hiện có sẽ được điền sẵn vào cài đặt mới. Vui lòng kết nối lại, chọn thư mục đồng bộ và xem trước;'
                'Chỉ khi nội dung xem trước không thay đổi mới có thể lưu và bật. Lối vào di chuyển này sẽ không ghi vào tài khoản, đám mây hay kệ sách trên máy.',
              ),
            ],
          ),
        ),
      ),
    );
    return classic
        ? SettingsScaffold(title: 'Nâng cấp bảo mật WebDAV', body: body)
        : ArchiveFeaturePage(
            title: 'Nâng cấp bảo mật WebDAV',
            code: 'SYNC / WEBDAV',
            child: body,
          );
  }
}
