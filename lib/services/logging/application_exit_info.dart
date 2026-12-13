import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'log_codec.dart';
import 'log_models.dart';

/// A separate bounded archive keeps exit evidence available even when ordinary
/// startup/network logs rotate. Restored records are never appended to app.log.
class ApplicationExitDiagnostics {
  static const limit = 5;
  static const tag = 'android-exit';
  static const fileName = 'application-exits.json';
  static const _channel = MethodChannel('fqapp/application_exit_info');

  Future<List<LogEntry>> collect({
    Directory? directory,
    Future<List<dynamic>?> Function()? readHistory,
  }) async {
    if (readHistory == null && !Platform.isAndroid) return const [];
    final records = <int, _ExitRecord>{};
    File? archive;
    try {
      final support = directory ?? await getApplicationSupportDirectory();
      archive = File('${support.path}/logs/$fileName');
      if (await archive.exists() && await archive.length() <= 32768) {
        _merge(records, jsonDecode(await archive.readAsString()) as List);
      }
    } catch (_) {
      // An unreadable archive must not suppress the system query.
    }
    var changed = false;
    try {
      final history =
          await (readHistory?.call() ??
              _channel.invokeListMethod<dynamic>('read'));
      changed = _merge(records, history ?? const []);
    } catch (_) {
      // Missing/old platform bridge and OEM failures are silent; keep the archive.
    }
    final recent = records.values.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final bounded = recent.length > limit
        ? recent.sublist(recent.length - limit)
        : recent;
    if (changed && archive != null) {
      try {
        await archive.parent.create(recursive: true);
        final pending = File('${archive.path}.tmp');
        await pending.writeAsString(
          jsonEncode(bounded.map((e) => e.values).toList()),
          flush: true,
        );
        // Same-directory atomic replacement: no separate checkpoint that could
        // advance before the corresponding evidence is durable.
        await pending.rename(archive.path);
      } catch (_) {
        // Still export this session's evidence if storage is unavailable.
      }
    }
    return bounded.map((e) => e.entry).toList();
  }

  static bool _merge(Map<int, _ExitRecord> records, List<dynamic> input) {
    var changed = false;
    for (final value in input.take(limit)) {
      final record = _ExitRecord.parse(value);
      if (record == null || records.containsKey(record.timestamp)) continue;
      records[record.timestamp] = record;
      changed = true;
    }
    return changed;
  }
}

class _ExitRecord {
  _ExitRecord(this.values);
  final Map<String, Object> values;
  int get timestamp => values['timestamp']! as int;

  static _ExitRecord? parse(dynamic input) {
    if (input is! Map) return null;
    final values = <String, Object>{};
    for (final key in const [
      'timestamp',
      'reason',
      'status',
      'importance',
      'pssKb',
      'rssKb',
      'pid',
    ]) {
      final value = input[key];
      if (value is! int) return null;
      values[key] = value;
    }
    final timestamp = values['timestamp']! as int;
    if (timestamp <= 0 || timestamp > 8640000000000000) return null;
    for (final key in const ['processName', 'description']) {
      final text = input[key];
      if (text is String) {
        final max = key == 'description' ? 512 : 128;
        values[key] = LogCodec.sanitizeText(
          text.length > max ? text.substring(0, max) : text,
        ).replaceAll(RegExp(r'[\r\n]+'), ' ');
      }
    }
    return _ExitRecord(values);
  }

  LogEntry get entry {
    final reason = values['reason']! as int;
    final importance = values['importance']! as int;
    final time = DateTime.fromMillisecondsSinceEpoch(timestamp);
    String memory(String key) {
      final kb = values[key]! as int;
      return kb > 0
          ? '$kb KiB (${(kb / 1024).toStringAsFixed(1)} MiB)'
          : '$kb KiB (hệ thống không cung cấp)';
    }

    return LogEntry(
      time: time,
      level: LogLevel.info,
      tag: ApplicationExitDiagnostics.tag,
      message:
          'Lý do thoát: ${_reason(reason, values['status']! as int)} (reason=$reason);'
          'Thời gian thoát: ${time.toIso8601String()} (timestamp=$timestamp)\n'
          'PSS=${memory('pssKb')}；RSS=${memory('rssKb')}；'
          'Bộ nhớ là mẫu gần nhất trước khi hệ thống thoát, không phải giá trị tại thời điểm thoát\n'
          'Mức quan trọng của tiến trình: ${_importance(importance)} (importance=$importance);'
          'status=${values['status']}；pid=${values['pid']}；'
          'Tiến trình: ${values['processName'] ?? 'Không rõ'}\\n'
          'Mô tả hệ thống: ${values['description'] ?? 'Không có'}',
    );
  }

  static String _reason(int code, int status) => switch (code) {
    0 => 'Nguyên nhân không xác định',
    1 =>
      status == 0
          ? 'Tiến trình tự thoát (thoát bình thường)'
          : 'Tiến trình tự thoát (trạng thái thoát khác 0)',
    2 => 'Tiến trình bị tín hiệu kết thúc (tín hiệu cụ thể xem status)',
    3 => 'Hệ thống đã tắt tiến trình do bộ nhớ thấp',
    4 => 'Sập do ngoại lệ Java/Kotlin chưa xử lý',
    5 => 'Mã gốc bị sập',
    6 => 'Ứng dụng không phản hồi (ANR)',
    7 => 'Khởi tạo tiến trình thất bại',
    8 => 'Thoát do thay đổi quyền',
    9 => 'Hệ thống chấm dứt tiến trình do dùng quá nhiều tài nguyên',
    10 => 'Người dùng yêu cầu chấm dứt (buộc dừng hoặc gỡ tác vụ, v.v.)',
    11 => 'Người dùng dừng chạy (người dùng hoặc không gian cấu hình bị dừng)',
    12 => 'Tiến trình phụ thuộc đã thoát',
    13 => 'Tiến trình bị hệ thống chấm dứt vì lý do khác',
    14 => 'Bị chấm dứt khi hệ thống đóng băng tiến trình',
    15 => 'Thay đổi trạng thái gói phần mềm ứng dụng',
    16 => 'Cập nhật ứng dụng dẫn đến thoát',
    _ => 'Nguyên nhân không xác định (mã nguyên nhân hệ thống mới)',
  };

  static String _importance(int code) => switch (code) {
    100 => 'Tiền cảnh',
    125 => 'Dịch vụ tiền cảnh',
    200 => 'Người dùng nhìn thấy',
    225 => 'Có thể nhận thấy (trung bình)',
    230 => 'Có thể nhận thấy',
    300 => 'Dịch vụ nền',
    325 => 'Chế độ ngủ cấp cao nhất',
    350 => 'Không thể lưu trạng thái',
    400 => 'Cache nền',
    1000 => 'Tiến trình không còn tồn tại',
    _ => 'Mức quan trọng khác hoặc không xác định',
  };
}
