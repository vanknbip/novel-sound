// Legacy presentation from issue #288, fqapp-backup@f329399.
// Reads the current application stores; no legacy data or networking is copied.
import 'package:material_ui/material_ui.dart';

import '../../models/reading_stats.dart';
import '../home/home_design.dart';
import '../home/home_shelf.dart';

/// 首屏摘要：今日时长作大字，本周 / 累计 / 连续天数作一行副信息。
class ClassicMineSummary extends StatelessWidget {
  final ReadingStats stats;
  final DateTime today;

  const ClassicMineSummary({
    super.key,
    required this.stats,
    required this.today,
  });

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final todayMinutes = stats.minutesOn(today);
    final week = stats.weekMinutes(today);
    final streak = stats.streakDays(today);
    final detail = stats.isEmpty
        ? 'Thời gian đọc sách, nghe sách và xem phim đều được ghi tại đây'
        : [
            'Tuần này ${formatReadingDuration(week)}',
            'Tổng cộng ${formatReadingDuration(stats.totalMinutes)}',
            if (streak > 0) 'Liên tục $streak ngày',
          ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(homeGutter, 8, homeGutter, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Đọc hôm nay',
            style: TextStyle(fontSize: 13, height: 1.3, color: palette.muted),
          ),
          const SizedBox(height: 4),
          Text(
            todayMinutes > 0
                ? formatReadingDuration(todayMinutes)
                : 'Chưa bắt đầu',
            key: const ValueKey('mine-today-minutes'),
            style: TextStyle(
              fontSize: 30,
              height: 1.2,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
              color: palette.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            style: TextStyle(fontSize: 13, height: 1.4, color: palette.muted),
          ),
        ],
      ),
    );
  }
}
