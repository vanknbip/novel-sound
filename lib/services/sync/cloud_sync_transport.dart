import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'sync_document.dart';
import 'sync_folder_name.dart';
import 'sync_transport.dart';
import 'weiyun_hash.dart';
import '../platform_channel.dart';

import 'package:flutter/services.dart';

typedef SaveSyncCredentials = Future<void> Function(
  Map<String, String> updates,
);
SyncTransport createCloudSyncTransport(
  Map<String, String> config,
  SaveSyncCredentials save,
) {
  switch (config['provider']) {
    case 'weiyun':
      return WeiyunSyncTransport(config);
    case 'ali':
      return AliSyncTransport(config, save);
    case 'quark':
    case 'tianyi':
    case 'mobile139':
      return AndroidCloudSyncTransport(config, save);
    default:
      throw const SyncFailure(
        'Đồng bộ liên tục của dịch vụ này chưa mở, vui lòng chọn WebDAV hoặc dịch vụ đã tích hợp trước',
      );
  }
}

class AndroidCloudSyncTransport implements SyncTransport {
  AndroidCloudSyncTransport(this.config, this.save);
  final Map<String, String> config;
  final SaveSyncCredentials save;
  static const channel = AppMethodChannel('fqapp/cloud_storage');
  String? session;

  /// 最近一次已知的凭据串：避免每次操作都写一遍安全存储。
  String? _savedCredentials;

  Future<T?> call<T>(
    String method, [
    Map<String, dynamic> values = const {},
  ]) async {
    if (!Platform.isAndroid) {
      throw const SyncFailure(
        'Đăng nhập và đồng bộ ổ đĩa đám mây này hiện được cung cấp trên Android',
      );
    }
    try {
      final result = await channel.invokeMethod<T>(method, {
        'session': session,
        ...values,
      });
      // 服务端可能在任意一次调用里轮换 token，例如夸克的长效 token 过期后自动刷新。
      // 原生侧按设计不落盘，只能在这里把新凭据交回安全存储；否则下次启动
      // 仍拿旧的 refresh_token 去用，用户又得重新授权。
      if (method != 'open' && method != 'close' && method != 'credentials') {
        await _persistRotated();
      }
      return result;
    } on PlatformException catch (error) {
      throw SyncFailure(
        error.message ??
            'Yêu cầu ổ đĩa mạng thất bại, vui lòng đăng nhập lại rồi thử lại',
      );
    }
  }

  Future<void> _persistRotated() async {
    final id = session;
    if (id == null) return;
    try {
      final current = await channel.invokeMethod<String>('credentials', {
        'session': id,
      });
      if (current == null || current.isEmpty || current == _savedCredentials) {
        return;
      }
      await save({'password': current});
      _savedCredentials = current;
    } catch (_) {
      // 写安全存储失败不该让同步失败：本次会话内 token 仍然可用。
    }
  }

  Future<void> open() async {
    if (session != null) return;
    final opened = await call<Map>('open', {
      'provider': config['provider'],
      'password': config['password'],
      'forceRefresh': config['forceRefresh'] == 'true',
    });
    if (opened == null)
      throw const SyncFailure('Không thể tạo phiên ổ đĩa mạng');
    session = opened['session'] as String;
    // Persist a rotated token before any folder operation can fail.
    final credentials = opened['credentials'] as String;
    await save({'password': credentials});
    _savedCredentials = credentials;
  }

  @override
  Future<void> prepare() async {
    await open();
    if ((config['folderId'] ?? '').isNotEmpty) {
      await call('selectFolder', {'folderId': config['folderId']});
    } else {
      await call('prepare', {'folder': _folder(config)});
    }
  }

  @override
  Future<List<String>> list() async =>
      (await call<List>('list') ?? []).cast<String>();
  @override
  Future<Uint8List?> read(String name) {
    checkSlotName(name);
    return call<Uint8List>('read', {'name': name});
  }

  @override
  Future<void> write(String name, Uint8List bytes) async {
    checkSlotName(name);
    await call('write', {'name': name, 'bytes': bytes});
  }

  @override
  void close() {
    if (session != null) {
      call('close').catchError((Object _) => null);
      session = null;
    }
  }
}

class CloudHttp {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  Future<({int status, Uint8List bytes})> send(
    String method,
    String address, {
    Map<String, String> headers = const {},
    Uint8List? bytes,
  }) => _send(method, address, headers: headers, bytes: bytes, redirects: 0);

  Future<({int status, Uint8List bytes})> _send(
    String method,
    String address, {
    required Map<String, String> headers,
    Uint8List? bytes,
    required int redirects,
  }) async {
    final uri = Uri.parse(address);
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      throw const SyncFailure('Đĩa đám mây trả về kết nối không an toàn');
    }
    try {
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 30));
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      if (!headers.keys.any((name) => name.toLowerCase() == 'user-agent')) {
        req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 fqapp/1.0');
      }
      if (bytes != null) {
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final response = await req.close().timeout(const Duration(seconds: 45));
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 45))) {
        buffer.add(chunk);
        if (buffer.length > syncMaxBytes)
          throw const SyncFailure(
            'Phản hồi đĩa đám mây vượt giới hạn kích thước',
          );
      }
      // Signed downloads also redirect when callers supplied a Referer or a
      // file cookie. Bound the chain, and strip credentials across origins.
      if ([301, 302, 303, 307, 308].contains(response.statusCode) &&
          method == 'GET') {
        final next = response.headers.value('location');
        if (next != null) {
          if (redirects >= 5)
            throw const SyncFailure(
              'Chuyển hướng tải xuống từ đĩa đám mây quá nhiều lần',
            );
          final target = uri.resolve(next);
          final forwarded = target.origin == uri.origin
              ? headers
              : {
                  for (final entry in headers.entries)
                    if ({
                      'accept',
                      'range',
                      'referer',
                    }.contains(entry.key.toLowerCase()))
                      entry.key: entry.value,
                };
          return await _send(
            'GET',
            target.toString(),
            headers: forwarded,
            redirects: redirects + 1,
          );
        }
      }
      return (status: response.statusCode, bytes: buffer.takeBytes());
    } on SyncFailure {
      rethrow;
    } catch (_) {
      throw const SyncFailure(
        'Kết nối đĩa đám mây thất bại, vui lòng kiểm tra mạng hoặc đăng nhập lại',
      );
    }
  }

  Future<Map<String, dynamic>> json(
    String method,
    String url, {
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final r = await send(
      method,
      url,
      headers: {'Content-Type': 'application/json', ...headers},
      bytes: body == null
          ? null
          : Uint8List.fromList(utf8.encode(jsonEncode(body))),
    );
    if (r.status < 200 || r.status >= 300) {
      throw SyncFailure(
        'Yêu cầu giao diện đĩa đám mây thất bại (HTTP ${r.status}), có thể cần đăng nhập lại',
      );
    }
    try {
      return r.bytes.isEmpty
          ? {}
          : Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bytes)) as Map);
    } catch (_) {
      throw const SyncFailure('Nội dung đĩa đám mây trả về không hợp lệ');
    }
  }

  void close() => client.close(force: true);
}

String _folder(Map<String, String> config) {
  final folder = config['endpoint']?.trim();
  final name = folder == null || folder.isEmpty
      ? defaultSyncFolderName
      : folder;
  validateSyncFolderName(name);
  return name;
}

class WeiyunSyncTransport implements SyncTransport {
  WeiyunSyncTransport(this.config);
  final Map<String, String> config;
  final http = CloudHttp();
  String parent = '', directory = '', fileParent = '';
  int request = 0;
  String get token {
    final text = config['password'] ?? '';
    final found = RegExp(
      r'(?:WEIYUN_)?MCP_TOKEN\s*[=:]\s*["\x27]?([A-Za-z0-9_.-]{16,2048})(?=["\x27\s;]|$)',
      caseSensitive: false,
    ).firstMatch(text);
    final value = found?.group(1) ?? text.trim();
    if (!RegExp(r'^[A-Za-z0-9_.-]{16,2048}$').hasMatch(value)) {
      throw const SyncFailure(
        'Chưa nhận diện được API Key Weiyun, vui lòng dán API Key đầy đủ sao chép từ trang web chính thức của Weiyun',
      );
    }
    return value;
  }

  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    final result = await http.json(
      'POST',
      'https://www.weiyun.com/api/v3/mcpserver',
      headers: {'WyHeader': 'mcp_token=$token'},
      body: {
        'jsonrpc': '2.0',
        'id': ++request,
        'method': 'tools/call',
        'params': {'name': 'weiyun.$name', 'arguments': arguments},
      },
    );
    if (result['error'] != null)
      throw const SyncFailure('Ủy quyền Weiyun hoặc yêu cầu API thất bại');
    final envelope = result['result'] as Map;
    if (envelope['isError'] == true) {
      throw const SyncFailure(
        'Weiyun từ chối yêu cầu, hãy kiểm tra thư mục ủy quyền và Token',
      );
    }
    for (final item in envelope['content'] as List) {
      if (item['type'] != 'text') continue;
      final data = Map<String, dynamic>.from(
        jsonDecode(item['text'] as String) as Map,
      );
      final error = data['error'];
      final code = data['code'] == null ? 0 : int.tryParse('${data['code']}');
      if ((error != null && error != '' && error != false && error != 0) ||
          code != 0) {
        throw SyncFailure(
          'Thao tác $name trên Weiyun thất bại (mã dịch vụ ${code ?? 'Không rõ'}), hãy kiểm tra thư mục ủy quyền',
        );
      }
      return data;
    }
    throw const SyncFailure('Phản hồi Weiyun không hợp lệ');
  }

  Future<List<Map<String, dynamic>>> entries({bool root = false}) async {
    final all = <Map<String, dynamic>>[];
    const pageSize = 50; // Official MCP list limit.
    for (var offset = 0; offset < 10000; offset += pageSize) {
      final r = await call('list', {
        'limit': pageSize,
        'offset': offset,
        'get_type': 0,
        if (!root) 'dir_key': directory,
        if (!root) 'pdir_key': parent,
      });
      if (root) parent = r['pdir_key'] as String? ?? '';
      if (!root &&
          r['pdir_key'] is String &&
          (r['pdir_key'] as String).isNotEmpty) {
        fileParent = r['pdir_key'] as String;
      }
      final dirs = (r['dir_list'] as List? ?? []).cast<Map>();
      final files = (r['file_list'] as List? ?? []).cast<Map>();
      all.addAll([...dirs, ...files].map((e) => Map<String, dynamic>.from(e)));
      final finish = r['finish_flag'];
      if (finish == true ||
          finish == 1 ||
          finish == '1' ||
          (finish == null && dirs.length + files.length < pageSize)) {
        return all;
      }
    }
    throw const SyncFailure(
      'Thư mục ủy quyền Weiyun có quá nhiều mục, hãy chọn thư mục chuyên dụng',
    );
  }

  @override
  Future<void> prepare() async {
    if (directory.isNotEmpty) return;
    if ((config['folderId'] ?? '').isNotEmpty) {
      directory = config['folderId']!;
      parent = config['folderParent'] ?? '';
      if (parent.isEmpty)
        throw const SyncFailure('Hãy chọn thư mục đồng bộ Weiyun');
      return;
    }
    final roots = await entries(root: true);
    final name = _folder(config);
    final existing = roots.where((e) => e['dir_name'] == name).toList();
    if (existing.length > 1)
      throw const SyncFailure(
        'Weiyun có thư mục đồng bộ trùng tên, hãy đổi tên thư mục',
      );
    directory = existing.isEmpty
        ? (await call('create_dir', {
                'pdir_key': parent,
                'dir_name': name,
              }))['dir_key']
              as String
        : existing.single['dir_key'] as String;
    if (parent.isEmpty || directory.isEmpty) {
      throw const SyncFailure('Weiyun chưa cấp quyền thư mục tệp');
    }
  }

  @override
  Future<List<String>> list() async =>
      (await entries()).map((e) => e['filename']).whereType<String>().toList();
  @override
  Future<Uint8List?> read(String name) async {
    checkSlotName(name);
    final matches = (await entries())
        .where((e) => e['filename'] == name)
        .toList();
    if (matches.isEmpty) return null;
    if (matches.length > 1)
      throw const SyncFailure(
        'Weiyun tạo snapshot trùng tên, tạm dừng đồng bộ để tránh ghi đè',
      );
    final r = await call('download', {
      'items': [
        {
          'file_id': matches.single['file_id'],
          'pdir_key': fileParent.isEmpty ? directory : fileParent,
        },
      ],
    });
    final item = (r['items'] as List).first as Map;
    final response = await http.send(
      'GET',
      item['https_download_url'] as String,
      headers: {'Cookie': item['cookie'] as String? ?? ''},
    );
    if (response.status != 200)
      throw const SyncFailure('Tải snapshot Weiyun thất bại');
    return response.bytes;
  }

  @override
  Future<void> write(String name, Uint8List bytes) async {
    checkSlotName(name);
    final prior = (await entries())
        .where((entry) => entry['filename'] == name)
        .toList();
    if (prior.length > 1)
      throw const SyncFailure('Weiyun có snapshot trùng tên, đã dừng thay thế');
    if (prior.isNotEmpty) {
      // The MCP upload tool has no overwrite option. SyncExchange targets only
      // the inactive a/b snapshot, leaving the committed counterpart intact.
      // Remove only this exact app-owned slot, without accumulating trash.
      await call('delete', {
        'file_list': [
          {
            'file_id': prior.single['file_id'],
            'pdir_key': fileParent.isEmpty ? directory : fileParent,
          },
        ],
        'delete_completely': true,
      });
      var removed = false;
      for (var attempt = 0; attempt < 6; attempt++) {
        if (!(await entries()).any((entry) => entry['filename'] == name)) {
          removed = true;
          break;
        }
        if (attempt < 5) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
      if (!removed)
        throw const SyncFailure(
          'Phân vùng cũ của Weiyun chưa cập nhật, vui lòng thử lại sau',
        );
    }
    final hashes = weiyunUploadHashes(bytes);
    final pre = {
      'filename': name,
      'file_size': bytes.length,
      'pdir_key': directory,
      ...hashes,
    };
    for (var round = 0; round < 512; round++) {
      final r = await call('upload', pre);
      if (r['file_exist'] == true || r['upload_state'] == 2) return;
      final channels = r['channel_list'] as List? ?? [];
      final writable = channels
          .cast<Map>()
          .where((c) => (c['len'] as num) > 0)
          .toList();
      if (writable.isEmpty)
        throw const SyncFailure('Weiyun không trả về kênh tải lên');
      final channel = writable.first;
      final offset = channel['offset'] as int;
      final end = min(bytes.length, offset + (channel['len'] as int));
      if (offset < 0 || end <= offset)
        throw const SyncFailure('Phạm vi tải lên Weiyun không hợp lệ');
      final sent = await call('upload', {
        'filename': name,
        'file_size': bytes.length,
        'file_sha': hashes['file_sha'],
        'block_sha_list': [],
        'check_sha': hashes['check_sha'],
        'upload_key': r['upload_key'],
        'channel_list': channels,
        'channel_id': channel['id'],
        'ex': r['ex'],
        'file_data': base64Encode(bytes.sublist(offset, end)),
      });
      if (sent['upload_state'] == 2) return;
    }
    throw const SyncFailure('Tải lên Weiyun chưa hoàn thành');
  }

  @override
  void close() => http.close();
}

class AliSyncTransport implements SyncTransport {
  AliSyncTransport(this.config, this.save);
  final Map<String, String> config;
  final SaveSyncCredentials save;
  final http = CloudHttp();
  String access = '', drive = '', directory = '';
  Map<String, String> get headers => {
    'Authorization': 'Bearer $access',
    'Origin': 'https://www.alipan.com',
    'Referer': 'https://www.alipan.com/',
  };
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final result = await http.json(
      'POST',
      'https://api.alipan.com$path',
      headers: headers,
      body: body,
    );
    if (result['code'] != null)
      throw const SyncFailure(
        'API Aliyun Drive từ chối yêu cầu, hãy đăng nhập lại',
      );
    return result;
  }

  Future<List<Map<String, dynamic>>> entries(String parent) async {
    final entries = <Map<String, dynamic>>[];
    String marker = '';
    for (var page = 0; page < 50; page++) {
      final r = await post('/v2/file/list', {
        'drive_id': drive,
        'parent_file_id': parent,
        'limit': 200,
        'marker': marker,
        'order_by': 'name',
        'order_direction': 'ASC',
      });
      entries.addAll(
        (r['items'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      marker = r['next_marker'] as String? ?? '';
      if (marker.isEmpty) return entries;
    }
    throw const SyncFailure(
      'Thư mục Aliyun có quá nhiều mục, vui lòng chọn thư mục đồng bộ chuyên dụng',
    );
  }

  Future<void> authenticate() async {
    if (drive.isNotEmpty) return;
    Map token;
    try {
      token = jsonDecode(config['password'] ?? '') as Map;
    } catch (_) {
      throw const SyncFailure('Hãy đăng nhập qua trang web Aliyun Drive trước');
    }
    access = token['access_token'] as String? ?? '';
    final refresh = token['refresh_token'] as String?;
    if (refresh != null && refresh.isNotEmpty) {
      final r = await http.json(
        'POST',
        'https://auth.alipan.com/v2/account/token',
        body: {'refresh_token': refresh, 'grant_type': 'refresh_token'},
      );
      if (r['access_token'] is! String)
        throw const SyncFailure(
          'Đăng nhập Aliyun đã hết hạn, vui lòng đăng nhập lại',
        );
      access = r['access_token'] as String;
      await save({'password': jsonEncode(r)});
    }
    drive = (await post('/v2/user/get', {}))['default_drive_id'] as String;
  }

  @override
  Future<void> prepare() async {
    if (directory.isNotEmpty) return;
    await authenticate();
    if ((config['folderId'] ?? '').isNotEmpty) {
      directory = config['folderId']!;
      return;
    }
    final name = _folder(config);
    final folders = (await entries('root'))
        .where((e) => e['name'] == name)
        .toList();
    if (folders.length > 1)
      throw const SyncFailure('Aliyun có thư mục đồng bộ trùng tên');
    if (folders.isNotEmpty && folders.single['type'] != 'folder') {
      throw const SyncFailure('Mục cùng tên không phải thư mục');
    }
    directory = folders.isEmpty
        ? (await post('/adrive/v2/file/createWithFolders', {
                'drive_id': drive,
                'parent_file_id': 'root',
                'name': name,
                'type': 'folder',
                'check_name_mode': 'refuse',
              }))['file_id']
              as String
        : folders.single['file_id'] as String;
  }

  @override
  Future<List<String>> list() async =>
      (await entries(directory))
          .map((e) => e['name'])
          .whereType<String>()
          .where(syncSlotPattern.hasMatch)
          .toList();
  @override
  Future<Uint8List?> read(String name) async {
    checkSlotName(name);
    final files = (await entries(directory))
        .where((e) => e['name'] == name)
        .toList();
    if (files.isEmpty) return null;
    if (files.length > 1)
      throw const SyncFailure(
        'Aliyun tạo bản chụp trùng tên, đã tạm dừng đồng bộ',
      );
    final url =
        (await post('/v2/file/get_download_url', {
              'drive_id': drive,
              'file_id': files.single['file_id'],
              'expire_sec': 600,
            }))['url']
            as String;
    // These OSS V4 links sign Ali's legacy official download Referer.
    // Substituting the current alipan.com web origin invalidates the signature.
    final r = await http.send(
      'GET',
      url,
      headers: {'Referer': 'https://www.aliyundrive.com/'},
    );
    if (r.status != 200) {
      final diagnostic = utf8.decode(
        r.bytes.take(4096).toList(),
        allowMalformed: true,
      );
      final code = RegExp(r'<Code>([A-Za-z][A-Za-z0-9_.-]{0,63})</Code>')
          .firstMatch(diagnostic)
          ?.group(1);
      throw SyncFailure(
        'Tải snapshot Ali thất bại (HTTP ${r.status}${code == null ? '' : ', $code'})',
      );
    }
    return r.bytes;
  }

  @override
  Future<void> write(String name, Uint8List bytes) async {
    checkSlotName(name);
    // Overwrite only the inactive fixed slot. Never implement repeated sync by
    // trashing and recreating files: that would grow the user's recycle bin.
    final prior = (await entries(directory))
        .where((e) => e['name'] == name)
        .toList();
    if (prior.length > 1)
      throw const SyncFailure(
        'Aliyun có bản chụp trùng tên, đã tạm dừng đồng bộ',
      );
    final created = await post('/adrive/v2/file/createWithFolders', {
      'drive_id': drive,
      'parent_file_id': directory,
      'name': name,
      'type': 'file',
      'size': bytes.length,
      'check_name_mode': 'overwrite',
      'content_hash_name': 'none',
      'proof_version': 'v1',
      'part_info_list': [
        {'part_number': 1},
      ],
    });
    if (created['rapid_upload'] != true) {
      final parts = created['part_info_list'] as List;
      if (parts.length != 1)
        throw const SyncFailure(
          'Ali trả về phân mảnh tải lên không được hỗ trợ',
        );
      final r = await http.send(
        'PUT',
        parts.single['upload_url'] as String,
        bytes: bytes,
      );
      if (r.status < 200 || r.status >= 300) {
        throw const SyncFailure('Tải bản chụp Aliyun lên thất bại');
      }
      await post('/v2/file/complete', {
        'drive_id': drive,
        'file_id': created['file_id'],
        'upload_id': created['upload_id'],
      });
    }
  }

  @override
  void close() => http.close();
}
