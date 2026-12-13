import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import 'comic_chrome_button.dart';

/// 漫画阅读器顶栏（AppBar actions）：阅读模式、刷新、书架、目录和设置。
///
/// 与全局 chrome 同语言：Lucide 图标 + [ComicChromeButton]（内部走
/// HomePressable）。书架的图标与状态由调用方通过 [shelfAction] 注入，
/// 这样本组件不依赖 ShelfStore。
class ComicReaderToolbar extends StatelessWidget {
  const ComicReaderToolbar({
    super.key,
    required this.pagedMode,
    required this.enabled,
    required this.onReadingMode,
    required this.onReload,
    required this.shelfAction,
    required this.onDirectory,
    required this.onSettings,
  });

  final bool pagedMode;
  final bool enabled;
  final VoidCallback onReadingMode;
  final VoidCallback onReload;
  final Widget shelfAction;
  final VoidCallback onDirectory;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ComicChromeButton(
          tooltip: 'Chế độ đọc',
          icon: pagedMode
              ? LucideIcons.book_open
              : LucideIcons.gallery_vertical,
          onPressed: enabled ? onReadingMode : null,
        ),
        ComicChromeButton(
          tooltip: 'Làm mới chương',
          icon: LucideIcons.refresh_cw,
          onPressed: enabled ? onReload : null,
        ),
        shelfAction,
        ComicChromeButton(
          tooltip: 'Mục lục',
          icon: LucideIcons.list,
          onPressed: onDirectory,
        ),
        ComicChromeButton(
          tooltip: 'Cài đặt đọc',
          icon: LucideIcons.settings,
          onPressed: enabled ? onSettings : null,
        ),
      ],
    ),
  );
}
