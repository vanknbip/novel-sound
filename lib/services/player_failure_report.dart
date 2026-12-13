import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'logging/log_codec.dart';
import 'platform_channel.dart';
import 'playback_issue.dart';
import 'player_load_diagnostics.dart';

/// Frozen before player teardown so retries and episode switches cannot change
/// the failure being reported. Raw exceptions and stream URLs are not accepted.
class PlayerFailureReport {
  final DateTime time;
  final String version;
  final String title;
  final String bookId;
  final String episodeId;
  final int episode;
  final int attempt;
  final PlaybackIssue issue;
  final PlayerLoadSample? sample;
  final bool duringPlayback;
  final int? errorCode;
  final int? httpStatusCode;
  final int? upstreamCode;

  PlayerFailureReport({
    required this.version,
    required String title,
    required String bookId,
    required String episodeId,
    required this.episode,
    required this.attempt,
    required this.issue,
    required this.sample,
    required this.duringPlayback,
    required int? errorCode,
    required int? httpStatusCode,
    required this.upstreamCode,
  }) : time = DateTime.now(),
       title = _safeText(title),
       bookId = _safeText(bookId),
       episodeId = _safeText(episodeId),
       errorCode = errorCode != null && errorCode >= 1 && errorCode <= 9999
           ? errorCode
           : null,
       httpStatusCode =
           httpStatusCode != null &&
               httpStatusCode >= 100 &&
               httpStatusCode <= 599
           ? httpStatusCode
           : null;

  String get stage =>
      duringPlayback ? 'playback' : sample?.failureStage ?? 'other';

  String get stageLabel => switch (stage) {
    'address' => 'Lấy địa chỉ phát',
    'releaseWait' => 'Giải phóng trình phát trước',
    'history' => 'Đọc tiến độ phát',
    'pagingBeforeCreate' || 'pagingBeforePlay' => 'Đang chờ chuyển tập',
    'create' => 'Tạo trình phát',
    'initialize' => 'Khởi tạo trình phát',
    'autoplayWait' => 'Đang chờ phát',
    'firstFrame' => 'Đang chờ khung hình đầu tiên',
    'playback' => 'Đang phát',
    _ => 'Giai đoạn không xác định',
  };

  String get summary => [
    stageLabel,
    issue.name,
    if (httpStatusCode != null) 'HTTP $httpStatusCode',
    if (errorCode != null) 'Trình phát $errorCode',
    if (upstreamCode != null) 'Upstream $upstreamCode',
  ].join(' · ');

  Future<String> text() async {
    Map<String, Object?> environment = const {};
    if (Platform.isAndroid) {
      try {
        environment =
            await const AppMethodChannel('fqapp/native_player')
                .invokeMapMethod<String, Object?>('getDiagnosticEnvironment')
                .timeout(const Duration(seconds: 2)) ??
            const {};
      } on MissingPluginException {
        // Other platform hosts can still copy the frozen playback details.
      } on PlatformException {
        // Environment collection must not prevent copying the failure itself.
      } on TimeoutException {
        // A busy platform channel must not leave the copy action waiting.
      }
    }
    return [
      'Chẩn đoán phát Thập Cẩm Phô',
      'Phiên bản ứng dụng: $version',
      if (Platform.isAndroid)
        'Thiết bị: ${_safeText(environment['model'] as String? ?? 'Chưa lấy')}',
      'Hệ thống: ${_safeText(environment['system'] as String? ?? '${Platform.operatingSystem} ${Platform.operatingSystemVersion}')}',
      'Thời gian thất bại: ${time.toIso8601String()}',
      'Tác phẩm: $title',
      'ID tác phẩm: $bookId',
      'Số tập: Tập $episode',
      'ID tập phim: $episodeId',
      'Lần thử phát: $attempt',
      'Phân loại lỗi: ${issue.name}',
      'Giai đoạn thất bại: $stageLabel ($stage)',
      if (httpStatusCode != null) 'Trạng thái HTTP: $httpStatusCode',
      if (errorCode != null) 'Mã lỗi trình phát: $errorCode',
      if (upstreamCode != null) 'Mã lỗi upstream: $upstreamCode',
      if (sample != null) 'Bản ghi tải: ${jsonEncode(sample!.toJson())}',
    ].join('\n');
  }

  static String _safeText(String value) =>
      LogCodec.sanitizeText(value).replaceAll(RegExp(r'[\r\n\t]'), ' ');
}
