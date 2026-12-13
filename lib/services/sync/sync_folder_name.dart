import 'sync_transport.dart';

const defaultSyncFolderName = 'Thập Cẩm Phô-Đồng bộ đám mây';

void validateSyncFolderName(String name) {
  if (name.trim().isEmpty ||
      name.length > 64 ||
      name == '.' ||
      name == '..' ||
      RegExp(r'[/\\\x00-\x1f]').hasMatch(name)) {
    throw const SyncFailure(
      'Hãy nhập tên thư mục hợp lệ, không chứa dấu gạch chéo hoặc ký tự điều khiển',
    );
  }
}
