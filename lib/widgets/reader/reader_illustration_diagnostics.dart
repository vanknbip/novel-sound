import 'dart:async' show TimeoutException;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' show ClientException;

import '../../services/app_build_info.dart';
import '../../services/wic_heif_decoder.dart';

/// A shareable report assembled from fixed labels and local cache observations.
/// URLs, raw exceptions, headers, filenames and paths stay out of the text.
Future<String> illustrationDiagnostics({
  required String url,
  required Object? error,
  required bool timedOut,
  required int attempt,
  required bool heifBridge,
  required BaseCacheManager? cache,
  String? resizedKey,
}) async {
  final stage = timedOut
      ? 'Hết thời gian chờ khung hình đầu tiên'
      : switch (error) {
          ReaderImageFailure() => 'Giải mã HEIF',
          TimeoutException() => 'Tải xuống quá thời gian',
          HttpExceptionWithStatus(:final statusCode) =>
            'Tải xuống (HTTP $statusCode)',
          ClientException() ||
          SocketException() ||
          HttpException() => 'Tải xuống',
          FileSystemException() => 'Đọc tệp hình ảnh',
          _ => 'Tải hoặc giải mã',
        };
  final parsedPath = Uri.tryParse(url)?.path;
  final effectivePath = (parsedPath != null && parsedPath.isNotEmpty)
      ? parsedPath
      : url.split('?').first;
  final dot = effectivePath.lastIndexOf('.');
  final slash = effectivePath.lastIndexOf('/');
  final suffix = dot > slash
      ? effectivePath.substring(dot + 1).toLowerCase()
      : null;
  final hint = switch (suffix) {
    'jpeg' || 'jpg' => 'JPEG',
    'png' => 'PNG',
    'gif' => 'GIF',
    'webp' => 'WebP',
    'heic' || 'heif' => 'HEIF',
    'avif' => 'AVIF',
    _ => 'Không xác định',
  };
  final cacheLines = cache == null
      ? ['Cache: do trình cung cấp ảnh quản lý']
      : await Future.wait([
          _cacheEntry(cache, url, 'Cache hình gốc'),
          if (resizedKey != null)
            _cacheEntry(cache, resizedKey, 'Cache thu phóng'),
        ]);
  return [
    'Chẩn đoán minh họa Thập Cẩm Phô',
    'Phiên bản: ${AppBuildInfo.label}',
    'Nền tảng: ${Platform.operatingSystem}',
    'Giai đoạn: $stage',
    'Số lần thử: $attempt',
    'Đường dẫn tải: ${heifBridge ? 'Kênh HEIF Windows' : 'Ảnh thường'}',
    'Gợi ý hậu tố địa chỉ: $hint',
    ...cacheLines,
  ].join('\n');
}

Future<String> _cacheEntry(
  BaseCacheManager cache,
  String key,
  String label,
) async {
  try {
    return await _describeCacheEntry(cache, key, label).timeout(
      const Duration(seconds: 2),
      onTimeout: () => '$label: Kiểm tra hết thời gian',
    );
  } on Object {
    return '$label: Không thể kiểm tra';
  }
}

Future<String> _describeCacheEntry(
  BaseCacheManager cache,
  String key,
  String label,
) async {
  final entry = await cache.getFileFromCache(key);
  if (entry == null) return '$label: không có';
  final length = await entry.file.length();
  final file = await entry.file.open();
  try {
    final format = _format(await file.read(64));
    final freshness = entry.validTill.isBefore(DateTime.now())
        ? 'Đã hết hạn'
        : 'Chưa hết hạn';
    return '$label：$freshness（$format，$length B）';
  } finally {
    await file.close();
  }
}

String _format(Uint8List header) {
  bool startsWith(List<int> signature, [int offset = 0]) {
    if (header.length < offset + signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (header[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (looksLikeHeif(header)) return 'HEIF';
  if (startsWith(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'PNG';
  }
  if (startsWith(const [0xff, 0xd8, 0xff])) return 'JPEG';
  if (startsWith('GIF87a'.codeUnits) || startsWith('GIF89a'.codeUnits)) {
    return 'GIF';
  }
  if (startsWith('RIFF'.codeUnits) && startsWith('WEBP'.codeUnits, 8)) {
    return 'WebP';
  }
  if (startsWith('ftyp'.codeUnits, 4)) {
    if (startsWith('avif'.codeUnits, 8) || startsWith('avis'.codeUnits, 8)) {
      return 'AVIF';
    }
    final boxSize =
        (header[0] << 24) | (header[1] << 16) | (header[2] << 8) | header[3];
    final end = boxSize >= 16 && boxSize <= header.length
        ? boxSize
        : header.length;
    if (startsWith('mif1'.codeUnits, 8) ||
        startsWith('mif2'.codeUnits, 8) ||
        startsWith('msf1'.codeUnits, 8)) {
      for (var offset = 16; offset + 4 <= end; offset += 4) {
        if (startsWith('avif'.codeUnits, offset) ||
            startsWith('avis'.codeUnits, offset)) {
          return 'AVIF';
        }
      }
    }
  }
  return 'Định dạng không xác định';
}
