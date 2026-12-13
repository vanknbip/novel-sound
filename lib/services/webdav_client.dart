import 'dart:async';
import 'dart:convert';
import 'dart:io' show TlsException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'webdav_http_client.dart';

class WebDavException implements Exception {
  const WebDavException(this.message);
  final String message;
  @override
  String toString() => message;
}

class WebDavConfig {
  const WebDavConfig({
    required this.directory,
    required this.username,
    required this.password,
    required this.enabled,
    this.allowInsecureTls = false,
  });
  final String directory;
  final String username;
  final String password;
  final bool enabled;
  final bool allowInsecureTls;

  Uri get fileUri {
    final uri = Uri.tryParse(directory.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const WebDavException(
        'Hãy nhập địa chỉ thư mục WebDAV HTTPS, không chứa tài khoản, tham số truy vấn hoặc fragment',
      );
    }
    return uri.replace(
      path:
          '${uri.path.endsWith('/') ? uri.path : '${uri.path}/'}fqapp-sync.json',
    );
  }

  Map<String, dynamic> toJson() => {
    'directory': directory,
    'username': username,
    'password': password,
    'enabled': enabled,
    if (allowInsecureTls) 'allowInsecureTls': true,
  };

  factory WebDavConfig.fromJson(Map<String, dynamic> json) => WebDavConfig(
    directory: json['directory'] as String,
    username: json['username'] as String,
    password: json['password'] as String,
    enabled: json['enabled'] == true,
    allowInsecureTls: json['allowInsecureTls'] == true,
  );
}

class WebDavRemote {
  const WebDavRemote(this.bytes, this.etag);
  final Uint8List? bytes;
  final String? etag;
}

/// Conditional PUT prevents one device from silently replacing another's edit.
/// Redirects are deliberately not followed with the Authorization header.
class WebDavClient {
  WebDavClient(this.config, {http.Client? client, this.forSyncMetadata = false})
    : _client = client ?? _defaultClient(config);

  // Keep http.Client() for the default strict-TLS path so http.runWithClient
  // test zones continue intercepting requests; only construct a dedicated
  // IOClient when this WebDAV server explicitly skips TLS verification.
  static http.Client _defaultClient(WebDavConfig config) {
    if (!config.allowInsecureTls) return http.Client();
    return IOClient(
      createWebDavHttpClient(
        Uri.tryParse(config.directory.trim()),
        allowInsecureTls: true,
      ),
    );
  }

  final WebDavConfig config;
  final http.Client _client;
  final bool forSyncMetadata;
  static const metadataName = 'fqapp-webdav-state.json';
  static const maxBytes = 20 * 1024 * 1024;
  int get _limit => forSyncMetadata ? 64 * 1024 * 1024 : maxBytes;
  Uri get _fileUri =>
      forSyncMetadata ? config.fileUri.resolve(metadataName) : config.fileUri;

  Future<http.Response> _request(
    String method, {
    Uint8List? bytes,
    Map<String, String> headers = const {},
    Uri? uri,
  }) async {
    final request = http.Request(method, uri ?? _fileUri)
      ..followRedirects = false
      ..headers.addAll({
        // Compression proxies can weaken ETags; conditional PUT needs the
        // validator for the original representation.
        'accept-encoding': 'identity',
        'authorization':
            'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}',
        ...headers,
      });
    if (bytes != null) request.bodyBytes = bytes;
    try {
      return await (() async {
        final response = await _client.send(request);
        if ((response.contentLength ?? 0) > _limit) {
          throw const WebDavException(
            'Tệp đồng bộ WebDAV vượt giới hạn kích thước',
          );
        }
        final body = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (body.length + chunk.length > _limit) {
            throw const WebDavException(
              'Tệp đồng bộ WebDAV vượt giới hạn kích thước',
            );
          }
          body.add(chunk);
        }
        return http.Response.bytes(
          body.takeBytes(),
          response.statusCode,
          headers: response.headers,
        );
      })().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const WebDavException(
        'Yêu cầu WebDAV hết thời gian, vui lòng kiểm tra mạng rồi thử lại',
      );
    } on TlsException {
      throw const WebDavException(
        'Xác minh chứng chỉ HTTPS WebDAV thất bại; nếu dùng chứng chỉ tự ký mạng nội bộ, có thể bật “Bỏ qua xác minh chứng chỉ HTTPS” trong cài đặt đồng bộ',
      );
    } on http.ClientException {
      throw const WebDavException(
        'Không thể kết nối WebDAV, vui lòng kiểm tra địa chỉ và mạng',
      );
    }
  }

  Never _fail(int status) => throw WebDavException(switch (status) {
    401 || 403 => 'Xác thực WebDAV thất bại hoặc không có quyền đọc ghi',
    301 || 302 || 307 || 308 =>
      'Địa chỉ WebDAV bị chuyển hướng, vui lòng điền địa chỉ thư mục cuối cùng',
    404 || 409 =>
      'Thư mục WebDAV không tồn tại, vui lòng tạo thư mục trên máy chủ trước',
    507 => 'Không gian lưu trữ WebDAV không đủ',
    _ => 'Yêu cầu WebDAV thất bại (HTTP $status)',
  });

  Future<WebDavRemote> read() async {
    final response = await _request('GET');
    if (response.statusCode == 404) return const WebDavRemote(null, null);
    if (response.statusCode != 200) _fail(response.statusCode);
    final etag = response.headers['etag'];
    if (etag == null ||
        etag.startsWith('W/') ||
        !etag.startsWith('"') ||
        !etag.endsWith('"')) {
      throw const WebDavException(
        'Máy chủ không cung cấp ETag mạnh, vui lòng chọn chế độ tương thích WebDAV',
      );
    }
    return WebDavRemote(response.bodyBytes, etag);
  }

  /// False means another device won this write; re-read and merge before retry.
  Future<bool> write(Uint8List bytes, String? etag) async {
    if (bytes.length > _limit) {
      throw const WebDavException(
        'Tệp đồng bộ WebDAV vượt giới hạn kích thước',
      );
    }
    var response = await _request(
      'PUT',
      bytes: bytes,
      headers: {
        'content-type': 'application/json; charset=utf-8',
        if (etag == null) 'if-none-match': '*' else 'if-match': etag,
      },
    );
    if (response.statusCode == 409 || response.statusCode == 404) {
      final directory = config.fileUri.resolve('.');
      var path = '';
      for (final segment in directory.pathSegments.where((s) => s.isNotEmpty)) {
        path += '/${Uri.encodeComponent(segment)}';
        final created = await _request(
          'MKCOL',
          uri: directory.replace(path: '$path/'),
        );
        if (![200, 201, 204, 405].contains(created.statusCode)) {
          _fail(created.statusCode);
        }
      }
      response = await _request(
        'PUT',
        bytes: bytes,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          if (etag == null) 'if-none-match': '*' else 'if-match': etag,
        },
      );
    }
    if (response.statusCode == 412) return false;
    if (![200, 201, 204].contains(response.statusCode)) {
      _fail(response.statusCode);
    }
    return true;
  }

  void close() => _client.close();
}
