import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';
import 'shelf_store.dart';

/// 「加入书架」的共用动作（issue #103）。
///
/// 详情页有自己的实现（`detail_page.dart`）。阅读器、漫画阅读器这类没有详情页的
/// 界面也要能加书架，提示语与「书架没起来」的兜底保持一致，所以收在这里。
bool inShelf(MediaItem item) => ShelfStore.instance.containsItem(item);

/// 切换 [item] 的书架状态并提示结果。
///
/// 书架不可用（Hive 没起来）时只提示、不抛异常，也不假装成功。
Future<void> toggleShelf(
  BuildContext context,
  MediaItem item, {
  ValueChanged<String>? onMessage,
}) async {
  if (!ShelfStore.instance.isReady) {
    if (context.mounted) {
      if (onMessage != null) {
        onMessage('Kệ sách cục bộ tạm thời không khả dụng, vui lòng thử lại');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Kệ sách cục bộ tạm thời không khả dụng, vui lòng thử lại',
            ),
          ),
        );
      }
    }
    return;
  }
  final added = await ShelfStore.instance.toggle(item);
  if (!context.mounted) return;
  final message = added ? 'Đã thêm vào kệ sách' : 'Đã đưa ra khỏi kệ sách';
  if (onMessage != null) {
    onMessage(message);
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
  );
}
