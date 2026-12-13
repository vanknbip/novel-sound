import 'package:flutter/widgets.dart';

enum PerformanceEffect {
  glass(
    'performanceGlass',
    'Khúc xạ kính lỏng',
    'Sau khi đóng sử dụng nền nhẹ màu trắng sữa',
  ),
  blur(
    'performanceBlur',
    'Làm mờ nền',
    'Làm mờ thời gian thực cho tấm nền kính và nền bìa',
  ),
  edgeBlur(
    'performanceEdgeBlur',
    'Làm mờ mép cuộn',
    'Làm mờ chuyển sắc ở đầu trang, cuối trang và cạnh trình đọc',
  ),
  motion(
    'performanceMotion',
    'Hiệu ứng chuyển cảnh',
    'Hiệu ứng chuyển trang, mở rộng menu và nội dung xuất hiện',
  ),
  animatedIcons(
    'performanceAnimatedIcons',
    'Biểu tượng động',
    'Động tác cục bộ khi biểu tượng xuất hiện, chạm và thay đổi trạng thái, có thể bật độc lập với hiệu ứng chuyển cảnh',
  ),
  shelf3d(
    'performanceShelf3d',
    'Kệ sách 3D',
    'Sau khi đóng chuyển thành vòng xoay bìa phẳng, giữ cài đặt duyệt kệ sách',
  );

  const PerformanceEffect(this.preferenceKey, this.label, this.description);
  final String preferenceKey, label, description;
}

/// The lightweight preset is separate from the normal appearance preferences.
/// Switching it off restores those preferences without rewriting them.
@immutable
class PerformancePreferences {
  const PerformancePreferences({this.enabled = false, this.effects = const {}});
  final bool enabled;
  final Set<PerformanceEffect> effects;

  bool allows(PerformanceEffect effect) => !enabled || effects.contains(effect);
  bool get glass => allows(PerformanceEffect.glass);
  bool get blur => allows(PerformanceEffect.blur);
  bool get edgeBlur => allows(PerformanceEffect.edgeBlur);
  bool get motion => allows(PerformanceEffect.motion);
  bool get animatedIcons => allows(PerformanceEffect.animatedIcons);
  bool get shelf3d => allows(PerformanceEffect.shelf3d);
  bool get needsRuntimeEffects => glass || edgeBlur;

  @override
  bool operator ==(Object other) =>
      other is PerformancePreferences &&
      other.enabled == enabled &&
      other.effects.length == effects.length &&
      other.effects.containsAll(effects);
  @override
  int get hashCode => Object.hash(enabled, Object.hashAllUnordered(effects));
}

class PerformanceScope extends InheritedWidget {
  const PerformanceScope({
    super.key,
    required this.preferences,
    this.explicitReduceMotion,
    required super.child,
  });
  final PerformancePreferences preferences;

  /// The app/system accessibility choice before a performance preset makes
  /// MediaQuery.disableAnimations true for page transitions. Null preserves
  /// the existing MediaQuery contract for isolated widgets and other hosts.
  final bool? explicitReduceMotion;

  static bool reduceMotionOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PerformanceScope>()
          ?.explicitReduceMotion ??
      MediaQuery.disableAnimationsOf(context);
  static PerformancePreferences of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PerformanceScope>()
          ?.preferences ??
      const PerformancePreferences();
  @override
  bool updateShouldNotify(PerformanceScope oldWidget) =>
      preferences != oldWidget.preferences ||
      explicitReduceMotion != oldWidget.explicitReduceMotion;
}
