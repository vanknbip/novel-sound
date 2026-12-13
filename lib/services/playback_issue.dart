import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'native_player.dart';

/// User-facing explanations only. Raw exceptions can contain signed video URLs
/// or backend response bodies and must never become the on-screen message.
enum PlaybackIssue {
  network(
    'Kết nối mạng bất thường',
    'Hãy kiểm tra Wi-Fi hoặc mạng di động, khi kết nối bình thường hãy thử lại.',
  ),
  timeout(
    'Hết thời gian tải',
    'Mạng hoặc video phản hồi chậm, vui lòng thử lại sau.',
  ),
  unavailable(
    'Video tạm thời không thể phát',
    'Địa chỉ phát có thể đã hết hiệu lực, có thể thử lại để lấy địa chỉ mới, hoặc chuyển sang tập khác.',
  ),
  service(
    'Dịch vụ phát tạm thời không khả dụng',
    'Vui lòng thử lại sau, hoặc xem tập khác trước.',
  ),
  decoding(
    'Phân tích video thất bại',
    'Định dạng video có thể không được hỗ trợ, bạn có thể thử lại hoặc chuyển sang tập khác.',
  ),
  unsupportedCodec(
    'Tập này tạm thời không hỗ trợ phát',
    'Tập này chỉ cung cấp codec video mà ứng dụng hiện tại không giải mã được (bytevc2), thử lại cũng không phát được, hãy xem tập khác trước.',
  ),
  unknown('Phát thất bại', 'Hãy thử lại, hoặc chuyển sang tập khác.'),
  empty('Chưa có tập phim phát được', 'Quay lại rồi thử tác phẩm khác.');

  final String title;
  final String message;

  const PlaybackIssue(this.title, this.message);

  /// Returns copy specific to a retained Media3 error code.
  ///
  /// [duringPlayback] means a frame was already shown, which distinguishes a
  /// playback-time decoding failure from a format that failed preparation.
  String titleFor({int? errorCode, bool duringPlayback = false}) {
    if (this != decoding) return title;
    if (errorCode == 4003 && duringPlayback)
      return 'Phát bị gián đoạn (lỗi giải mã)';
    return switch (errorCode) {
      2003 => 'Nội dung video bất thường',
      3001 => 'Tệp video bị hỏng',
      3002 => 'Danh sách phát hỏng',
      3003 => 'Container video không được hỗ trợ',
      3004 => 'Danh sách phát không được hỗ trợ',
      4001 => 'Khởi tạo bộ giải mã thất bại',
      4002 => 'Truy vấn bộ giải mã thất bại',
      4004 => 'Khả năng giải mã của thiết bị không đủ',
      4005 => 'Định dạng video không được hỗ trợ',
      4006 => 'Tài nguyên bộ giải mã đang bị chiếm dụng',
      _ => title,
    };
  }

  String messageFor({int? errorCode, bool duringPlayback = false}) {
    if (this != decoding) return message;
    if (errorCode == 4003 && duringPlayback) {
      return 'Trong lúc phát bộ giải mã xảy ra bất thường, hãy thử lại hoặc chuyển sang tập khác.';
    }
    return switch (errorCode) {
      2003 => 'Nội dung dịch vụ phát trả về không phải video hợp lệ, vui lòng thử lại sau, hoặc chuyển sang tập khác.',
      3001 => 'Dữ liệu container video bất thường, không thể tiếp tục phát, vui lòng chuyển sang tập khác.',
      3002 => 'Dữ liệu danh sách phát bất thường, không thể tiếp tục phát, vui lòng thử lại sau hoặc chuyển sang tập khác.',
      3003 => 'Trình phát hiện tại không hỗ trợ định dạng container của video này, hãy chuyển sang tập khác.',
      3004 => 'Trình phát hiện tại không hỗ trợ định dạng danh sách phát này, hãy chuyển sang tập khác.',
      4001 => 'Không thể khởi động bộ giải mã video, vui lòng thử lại, hoặc chuyển sang tập khác.',
      4002 => 'Không thể xác nhận thiết bị có hỗ trợ định dạng video hiện tại hay không, vui lòng thử lại, hoặc chuyển sang tập khác.',
      4004 => 'Video hiện tại vượt quá khả năng giải mã của thiết bị, hãy chuyển sang tập khác.',
      4005 => 'Định dạng video có thể không được hỗ trợ, bạn có thể thử lại hoặc chuyển sang tập khác.',
      4006 => 'Tài nguyên giải mã video đã bị hệ thống thu hồi hoặc đang được ứng dụng khác sử dụng, vui lòng đóng trình phát khác rồi thử lại, hoặc chuyển sang tập khác.',
      _ => message,
    };
  }

  /// 预编译核心编码门的拒绝文案：上游这一集只给了 bytevc2，
  /// 没有可解码的版本。它和普通 500 同状态码，只能按文案区分；
  /// `test/rust_host_integration_test.dart` 钉住了两侧一致。
  static const unsupportedCodecError = '该视频暂不支持播放';

  /// 结论是确定的：换地址、换档位重试都拿不到能解码的流。
  bool get retryable => this != unsupportedCodec;

  static PlaybackIssue fromError(Object error) {
    if (error is ApiException && error.message == unsupportedCodecError) {
      return unsupportedCodec;
    }
    if (error is TimeoutException) return timeout;
    if (error is NativePlaybackException) {
      final status = error.httpStatusCode;
      // The native crypto reader also reports successful 200/206 responses.
      // Those describe the last transfer, not the cause of a decoder failure.
      if (status != null && status >= 400 && status <= 599) {
        return _fromHttpStatus(status);
      }
      // Media3 PlaybackException codes, retained by the native event bridge.
      return switch (error.errorCode ?? 0) {
        2001 => network, // IO_NETWORK_CONNECTION_FAILED
        2002 => timeout, // IO_NETWORK_CONNECTION_TIMEOUT
        2004 || 2005 => unavailable, // HTTP status / missing file
        2003 || >= 3001 && <= 3004 || >= 4001 && <= 4006 => decoding,
        _ => unknown,
      };
    }
    if (error is ApiException) {
      if (error.statusCode case final int status) {
        return _fromHttpStatus(status);
      }
      return error.message == '获取播放地址失败' ? unavailable : service;
    }
    if (error is http.ClientException) {
      // API calls use a local backend. A refused loopback connection says
      // nothing about whether Wi-Fi or mobile data is connected.
      final host = error.uri?.host;
      if (host == '127.0.0.1' || host == 'localhost' || host == '::1') {
        return service;
      }
      return network;
    }
    if (error is SocketException) return network;
    return unknown;
  }

  static PlaybackIssue _fromHttpStatus(int status) => switch (status) {
    408 || 504 => timeout,
    429 || >= 500 && <= 599 => service,
    401 || 403 || 404 || 410 || 416 => unavailable,
    _ => unknown,
  };
}
