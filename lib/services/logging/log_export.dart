import 'log_codec.dart';
import 'log_models.dart';

/// An immutable payload captured before the user chooses a platform action.
class LogExportSnapshot {
  LogExportSnapshot({
    required this.source,
    required Iterable<LogEntry> entries,
    required this.time,
  }) : entries = List<LogEntry>.unmodifiable(entries);

  final LogSource source;
  final List<LogEntry> entries;
  final DateTime time;

  String get fileName =>
      'fqapp-${source.name}-logs-${time.microsecondsSinceEpoch}.txt';

  String text({required bool all}) =>
      'Nhật ký fqapp ${source.label}\n'
      'Thời gian xuất: ${time.toIso8601String()}\n'
      'Phạm vi: ${all ? 'Toàn bộ log khả dụng của nguồn hiện tại' : 'Kết quả lọc hiện tại'}\n'
      'Tổng cộng ${entries.length} mục\n\n${formatLogLines(entries)}';
}

/// Combined export keeps sources distinct and reports an unavailable core file.
/// Null is not an empty file: it must never be presented as a successful read.
class CombinedLogExportSnapshot {
  CombinedLogExportSnapshot({
    required Iterable<LogEntry> appEntries,
    required Iterable<LogEntry>? rustEntries,
    required this.time,
  }) : appEntries = List<LogEntry>.unmodifiable(appEntries),
       rustEntries = rustEntries == null
           ? null
           : List<LogEntry>.unmodifiable(rustEntries);

  final List<LogEntry> appEntries;
  final List<LogEntry>? rustEntries;
  final DateTime time;

  bool get isEmpty => appEntries.isEmpty && (rustEntries?.isEmpty ?? true);
  String get coreSummary => rustEntries == null
      ? 'Chưa lấy được (file không tồn tại hoặc đọc thất bại)'
      : '${rustEntries!.length} mục';
  String get fileName => 'fqapp-all-logs-${time.microsecondsSinceEpoch}.txt';

  String get text =>
      'Nhật ký ứng dụng fqapp + lõi\n'
      'Thời gian xuất: ${time.toIso8601String()}\n'
      'Phạm vi: tất cả nhật ký khả dụng của ứng dụng và lõi, không bị ảnh hưởng bởi bộ lọc\n'
      'Nhật ký ứng dụng: ${appEntries.length} mục\n'
      'Nhật ký lõi: $coreSummary\n\n'
      '===== Nhật ký ứng dụng =====\n'
      '${formatLogLines(appEntries)}\n\n'
      '===== Nhật ký lõi =====\n'
      '${rustEntries == null ? coreSummary : formatLogLines(rustEntries!)}\n';
}
