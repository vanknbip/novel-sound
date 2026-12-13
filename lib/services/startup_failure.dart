import 'dart:async';

enum StartupStage {
  hive('Hive', 'Không thể mở thư mục dữ liệu cục bộ, vui lòng thử lại sau.'),
  history(
    'Lịch sử',
    'Không thể đọc lịch sử, vui lòng thử lại; nếu vẫn thất bại, vui lòng cung cấp nhật ký ứng dụng.',
  ),
  readingStatistics(
    'Thống kê đọc',
    'Không thể đọc thống kê đọc, vui lòng thử lại; nếu vẫn thất bại, vui lòng cung cấp nhật ký ứng dụng.',
  ),
  watchedEpisodes(
    'Bản ghi tập đã xem',
    'Không thể đọc bản ghi tập đã xem, vui lòng thử lại; nếu vẫn thất bại, vui lòng cung cấp nhật ký ứng dụng.',
  ),
  shelf(
    'Kệ sách',
    'Không thể đọc kệ sách, vui lòng thử lại; nếu vẫn thất bại, vui lòng cung cấp nhật ký ứng dụng.',
  ),
  sharedPreferences(
    'SharedPreferences',
    'Không thể đọc cài đặt ứng dụng, vui lòng thử lại; nếu vẫn thất bại, vui lòng cung cấp nhật ký ứng dụng.',
  );

  const StartupStage(this.label, this.hint);

  final String label;
  final String hint;
}

/// Carries the failing step through the concurrent local-data startup gate.
class StartupFailure implements Exception {
  const StartupFailure(this.stage, this.cause);

  final StartupStage stage;
  final Object cause;

  static Future<T> run<T>(
    StartupStage stage,
    FutureOr<T> Function() initialize,
  ) async {
    try {
      return await initialize();
    } on StartupFailure {
      rethrow;
    } catch (error, stack) {
      Error.throwWithStackTrace(StartupFailure(stage, error), stack);
    }
  }

  @override
  String toString() => '${stage.label}: $cause';
}
