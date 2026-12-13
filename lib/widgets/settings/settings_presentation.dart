import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import 'classic_settings_icons.dart';

/// Opts the mobile settings index and its immediate categories into the flat
/// presentation. Shared rows elsewhere and the Windows panes keep their style.
class SettingsPresentation extends InheritedWidget {
  const SettingsPresentation({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsPresentation>() !=
      null;

  @override
  bool updateShouldNotify(SettingsPresentation oldWidget) => false;
}

IconData settingsPresentationIcon(String title, IconData fallback) =>
    switch (title) {
      'Cài đặt giao diện' || 'Phong cách chủ đề' => LucideIcons.palette,
      'Cài đặt đọc' => LucideIcons.book_open,
      'Cài đặt nghe sách' => LucideIcons.headphones,
      'Cài đặt phim ngắn' => LucideIcons.film,
      'Cài đặt mạng' || 'Dịch vụ giao diện' => LucideIcons.wifi,
      'Cài đặt tính năng' => LucideIcons.sliders_horizontal,
      'Quản lý dữ liệu' => LucideIcons.folder,
      'Cài đặt đồng bộ' || 'Đồng bộ đa thiết bị' => LucideIcons.refresh_cw,
      'Thư viện lõi' || 'Lõi hiện tại' => LucideIcons.layers,
      'Thư viện lõi được nhập' || 'Đang kiểm tra…' => LucideIcons.folder_plus,
      'Khôi phục lõi tích hợp' => LucideIcons.rotate_ccw,
      'Hiệu ứng chuyển chủ đề giao diện' => LucideIcons.droplet,
      'Chế độ máy tính bảng' => LucideIcons.tablet,
      'Giọng mặc định' => LucideIcons.headphones,
      'Tốc độ mặc định' => LucideIcons.gauge,
      'Phản hồi rung' => LucideIcons.vibrate,
      'Cài đặt proxy' => LucideIcons.arrow_right_left,
      'Phím tắt phát toàn cục' => LucideIcons.play,
      'Trang mặc định khi khởi động' => LucideIcons.house,
      'Tự động mở lần đọc trước khi khởi động' => LucideIcons.book_open_check,
      'Quy tắc mục lục TXT cục bộ' => LucideIcons.list_tree,
      _ => classicSettingsIcon(title, fallback),
    };
