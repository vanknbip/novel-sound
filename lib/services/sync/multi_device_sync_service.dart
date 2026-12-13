import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/backup_extras.dart';
import '../../models/library_backup.dart';
import '../../models/reader_marks_backup.dart';
import '../app_theme_style.dart';
import '../backup_snapshot_store.dart';
import '../library_store.dart';
import '../portable_settings_store.dart';
import '../reader_bookmark_store.dart';
import '../reader_underline_store.dart';
import '../shelf_group_store.dart';
import '../shelf_store.dart';
import '../text_replacement_store.dart';
import '../webdav_client.dart';
import '../legacy_webdav_config_store.dart';
import 'sync_document.dart';
import 'sync_capture_work.dart';
import 'sync_snapshot.dart';
import 'sync_transport.dart';
import 'cloud_sync_transport.dart';
import 'sync_settings_store.dart';
import 'upstream_webdav_exchange.dart';

String newSyncIdentity() => List.generate(
  16,
  (_) => Random.secure().nextInt(256),
).map((v) => v.toRadixString(16).padLeft(2, '0')).join();

typedef _PreparedProfile = ({
  String actor,
  SyncDocument document,
  SyncSnapshot baseline,
  int sequence,
  String published,
  DateTime? lastSuccess,
  bool upstreamEstablished,
  Map<String, dynamic>? pending,
});

bool isWebDavProvider(String? provider) =>
    provider == 'webdav' || provider == 'webdav-compat';

class SyncProvider {
  const SyncProvider(this.id, this.title, this.help);
  final String id, title, help;
  bool get available =>
      isWebDavProvider(id) ||
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static const values = [
    SyncProvider(
      'webdav',
      'WebDAV',
      'Kết nối dịch vụ WebDAV và chọn thư mục đồng bộ.',
    ),
    SyncProvider(
      'webdav-compat',
      'Chế độ tương thích WebDAV',
      'Dùng cho các dịch vụ như Jianguoyun không cung cấp ETag mạnh. Mỗi thiết bị ghi ảnh chụp nhanh riêng, mọi thiết bị cần chọn chế độ này.',
    ),
    SyncProvider(
      'ali',
      'Aliyun Drive',
      'Đăng nhập web di động chính thức, dùng thông tin xác thực ủy quyền web đọc ghi trực tiếp, hỗ trợ làm mới token; sau khi đăng nhập có thể xác minh đồng bộ liên tục.',
    ),
    SyncProvider(
      'quark',
      'Ổ đĩa đám mây Quark',
      'Ủy quyền ứng dụng khách chính thức, không cần dán mã ủy quyền, sau khi ủy quyền quay lại ứng dụng này. Ảnh chụp cố định được thay thế qua luân phiên hai vùng; thùng rác Quark có thể giữ ảnh chụp cũ.',
    ),
    SyncProvider(
      'tianyi',
      'Ổ đĩa đám mây Tianyi',
      'Đăng nhập web di động chính thức, dùng gửi ghi đè để lưu ảnh chụp cố định.',
    ),
    SyncProvider(
      'mobile139',
      'China Mobile Cloud',
      'Đăng nhập web di động chính thức, sau khi đăng nhập có thể chạy xác minh đồng bộ liên tục.',
    ),
    SyncProvider(
      'weiyun',
      'Tencent Weiyun',
      'Hỗ trợ lấy API Key từ trang chính thức Weiyun, hoặc đăng nhập trên web chính thức bằng mật khẩu hay quét mã. Snapshot cố định luân phiên hai vùng, chỉ thay thế phân vùng không phải hiện tại.',
    ),
    SyncProvider(
      'ftp',
      'FTP',
      'Sử dụng máy chủ FTP hiện có; tài khoản và tệp được truyền dạng văn bản thuần.',
    ),
    SyncProvider(
      'ftps',
      'FTPS',
      'FTP over TLS, xác minh chứng chỉ máy chủ và mã hóa kết nối dữ liệu.',
    ),
    SyncProvider(
      'smb',
      'SMB',
      'Kết nối thư mục chia sẻ của NAS hoặc máy tính, cần mạng LAN, VPN hoặc mạng có thể truy cập.',
    ),
  ];
  static SyncProvider byId(String id) =>
      values.firstWhere((v) => v.id == id, orElse: () => values.first);
}

class MultiDeviceSyncService extends ChangeNotifier
    with WidgetsBindingObserver
    implements SyncSettingsStore, WebDavSyncSettings {
  MultiDeviceSyncService._();
  static final instance = MultiDeviceSyncService._();

  static const _secrets = FlutterSecureStorage();
  Box<dynamic>? _box;
  bool _ready = false;
  Future<void>? _initializing;
  Map<String, String> _config = {};
  final Map<String, Map<String, String>> _providerConfigs = {};
  WebDavConfig? _legacyWebDav;
  WebDavConfig? get _originalWebDav => _legacyWebDav;
  bool get hasSelectedSyncBackend => _config['unifiedSyncConfirmed'] == 'true';
  @override
  bool get needsWebDavReview =>
      (_originalWebDav?.enabled == true && !hasSelectedSyncBackend) ||
      (isWebDavProvider(_config['provider']) &&
          Uri.tryParse(_config['endpoint'] ?? '')?.scheme != 'https');

  Map<String, String> _savedWebDav() {
    final saved = _providerConfigs['webdav'];
    if (saved != null) return Map.unmodifiable(saved);
    final legacy = _originalWebDav;
    if (legacy != null) {
      return {
        'provider': 'webdav',
        'endpoint': legacy.directory,
        'username': legacy.username,
        'password': legacy.password,
        if (legacy.allowInsecureTls) 'allowInsecureTls': 'true',
      };
    }
    return const {};
  }

  @override
  Map<String, String> get config => Map.unmodifiable(_config);
  @override
  Map<String, String> configFor(String provider) {
    if (provider == 'webdav-compat') {
      final saved = _providerConfigs[provider];
      if (saved != null) return Map.unmodifiable(saved);
      final legacy = Map.of(_savedWebDav())
        ..remove('profile')
        ..remove('allowInsecureTls');
      return Map.unmodifiable({...legacy, 'provider': provider});
    }
    if (provider == 'webdav') {
      if (_config['provider'] == 'webdav') return config;
      return _savedWebDav();
    }
    return Map.unmodifiable(
      _providerConfigs[provider] ?? {'provider': provider, 'enabled': 'false'},
    );
  }

  SyncDocument _document = SyncDocument();
  SyncSnapshot _baseline = SyncSnapshot({});
  String _actor = '', _profile = '';
  int _sequence = 0, _failures = 0;
  String _published = '';
  @override
  String status = 'Chưa cấu hình đồng bộ đa thiết bị';
  @override
  DateTime? lastSuccess;
  @override
  bool get enabled => _config['enabled'] == 'true' && !needsWebDavReview;
  bool get ready => _ready;
  @override
  bool busy = false;
  bool _configuring = false;
  Future<void> _queue = Future.value();
  Future<void>? _running;
  Timer? _timer;
  Timer? _webDavPoll;
  StreamSubscription<BoxEvent>? _historySubscription;
  DateTime? _lastAttempt;
  SyncTransport? _activeTransport;
  UpstreamWebDavExchange? _activeUpstream;
  bool _stopping = false;
  bool _journalDirty = false;
  bool _upstreamEstablished = false;

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> initialize() {
    if (_ready) return Future.value();
    final active = _initializing;
    if (active != null) return active;
    late final Future<void> task;
    task = _initialize().whenComplete(() {
      if (identical(_initializing, task)) _initializing = null;
    });
    _initializing = task;
    return task;
  }

  Future<void> _initialize() async {
    if (!ShelfStore.instance.isReady) {
      throw StateError('Kệ sách trên máy này chưa sẵn sàng');
    }
    _ready = false;
    _config = {};
    _providerConfigs.clear();
    _legacyWebDav = null;
    _pendingRecovery = null;
    try {
      _box ??= await Hive.openBox('multi_device_sync_v1');
      final saved = await _secrets.read(
        key: 'fqapp.multi-device-sync.config.v1',
      );
      if (saved != null) {
        _config = Map<String, String>.from(jsonDecode(saved) as Map);
      }
      final profiles = await _secrets.read(
        key: 'fqapp.multi-device-sync.providers.v1',
      );
      if (profiles != null) {
        final raw = jsonDecode(profiles) as Map;
        for (final entry in raw.entries) {
          _providerConfigs[entry.key as String] = Map<String, String>.from(
            entry.value as Map,
          );
        }
      }
      if (_config['provider'] case final String provider) {
        final cached = _providerConfigs[provider];
        if (cached != null &&
            cached['profile'] == _config['profile'] &&
            cached['password'] != null) {
          _config = {..._config, 'password': cached['password']!};
        }
        _providerConfigs[provider] = Map.of(_config);
      }
      try {
        _legacyWebDav = await LegacyWebDavConfigStore.readSavedConfig();
      } catch (_) {
        // An unavailable legacy setting does not block an existing profile.
      }
      _profile = _config['profile'] ?? '';
      _applyPreparedProfile(
        _readProfileState(_profile) ?? _newPreparedProfile(),
      );
      LibraryStore.instance.keepHistoryForSync = hasSelectedSyncBackend;
      _ready = true;
      if (needsWebDavReview) {
        status = 'Hãy xác nhận cấu hình và thư mục WebDAV HTTPS rồi chuyển sang đồng bộ đa thiết bị';
      }
      _historySubscription = LibraryStore.instance.historyChanges.listen(
        _historyChanged,
      );
      LibraryStore.instance.watchedListenable.addListener(_changed);
      LibraryStore.instance.readTimeListenable.addListener(_readTimeChanged);
      ShelfStore.instance.listenable.addListener(_changed);
      ShelfGroupStore.instance.listenable.addListener(_changed);
      TextReplacementStore.instance.changes.addListener(_changed);
      AppThemeStyleStore.instance.addListener(_changed);
      WidgetsBinding.instance.addObserver(this);
      notifyListeners();
      _updateWebDavPolling(WidgetsBinding.instance.lifecycleState);
      if (enabled) unawaited(_autoSync());
    } catch (error) {
      _ready = false;
      status =
          'Khởi tạo đồng bộ thất bại, việc đọc trên máy không bị ảnh hưởng';
      notifyListeners();
      rethrow;
    }
  }

  _PreparedProfile _newPreparedProfile() => (
    actor: newSyncIdentity(),
    document: SyncDocument(),
    baseline: SyncSnapshot({}),
    sequence: 0,
    published: '',
    lastSuccess: null,
    upstreamEstablished: false,
    pending: null,
  );

  SyncSnapshot _readValidatedSnapshot(Object? raw, String errorMessage) {
    if (raw is! Map) {
      throw FormatException(errorMessage);
    }
    final values = <String, Map<String, dynamic>>{};
    for (final entry in raw.entries) {
      if (entry.key is! String || entry.value is! Map) {
        throw FormatException(errorMessage);
      }
      values[entry.key as String] = Map<String, dynamic>.from(
        entry.value as Map,
      );
    }
    final snapshot = SyncSnapshot(values);
    for (final entry in snapshot.values.entries) {
      SyncSnapshot.validateKey(entry.key, entry.value);
    }
    final normalized = SyncSnapshot.fromBackup(snapshot.toBackup());
    if (syncJson(normalized.values) != syncJson(snapshot.values)) {
      throw FormatException(errorMessage);
    }
    return normalized;
  }

  _PreparedProfile? _readProfileState(String profile) {
    final raw = _box?.get(profile);
    if (raw == null) return null;
    if (raw is! String) {
      throw const FormatException('Trạng thái bản ghi đồng bộ bị hỏng');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Trạng thái bản ghi đồng bộ bị hỏng');
    }
    final saved = Map<String, dynamic>.from(decoded);
    final actor = saved['actor'];
    if (actor is! String || !syncActorPattern.hasMatch(actor)) {
      throw const FormatException('Danh tính thiết bị không hợp lệ');
    }
    final document = saved['document'];
    if (document is! Map) {
      throw const FormatException('Trạng thái bản ghi đồng bộ bị hỏng');
    }
    final normalizedBaseline = _readValidatedSnapshot(
      saved['baseline'],
      'Trạng thái bản ghi đồng bộ bị hỏng',
    );
    final sequence = saved['sequence'];
    final published = saved['published'];
    if (sequence is! int ||
        sequence < 0 ||
        sequence > 9007199254740991 ||
        published is! String) {
      throw const FormatException('Trạng thái bản ghi đồng bộ bị hỏng');
    }
    final timestamp = saved['lastSuccess'];
    if (timestamp != null &&
        (timestamp is! int ||
            timestamp < -8640000000000000 ||
            timestamp > 8640000000000000)) {
      throw const FormatException('Thời gian bản ghi đồng bộ không hợp lệ');
    }
    final savedPending = saved['pending'];
    final normalizedPending = savedPending == null
        ? null
        : _readValidatedSnapshot(
            savedPending,
            'Trạng thái chờ gửi của bản ghi đồng bộ bị hỏng',
          );
    final parsedDocument = SyncDocument.fromJson(
      Map<String, dynamic>.from(document),
    );
    final documentSnapshot = SyncSnapshot.fromDocument(parsedDocument);
    if (syncJson(documentSnapshot.values) != syncJson(parsedDocument.visible)) {
      throw const FormatException(
        'Nguồn hoặc nội dung bản ghi đồng bộ không hợp lệ',
      );
    }
    return (
      actor: actor,
      document: parsedDocument,
      baseline: normalizedBaseline,
      sequence: sequence,
      published: published,
      lastSuccess: timestamp == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(timestamp),
      upstreamEstablished: saved['upstreamEstablished'] == true,
      pending: normalizedPending == null
          ? null
          : Map<String, dynamic>.from(normalizedPending.values),
    );
  }

  void _applyPreparedProfile(_PreparedProfile prepared) {
    _document = prepared.document;
    _baseline = prepared.baseline;
    _actor = prepared.actor;
    _sequence = prepared.sequence;
    _published = prepared.published;
    lastSuccess = prepared.lastSuccess;
    _journalDirty = false;
    _upstreamEstablished = prepared.upstreamEstablished;
    _pendingRecovery = prepared.pending;
    status = enabled ? 'Đang chờ đồng bộ' : 'Chưa bật đồng bộ đa thiết bị';
  }

  static String _encodePreparedProfile(
    _PreparedProfile prepared, {
    required bool includeUpstream,
  }) => jsonEncode({
    'actor': prepared.actor,
    'sequence': prepared.sequence,
    'published': prepared.published,
    'document': prepared.document.toJson(),
    'baseline': prepared.baseline.values,
    'lastSuccess': prepared.lastSuccess?.millisecondsSinceEpoch,
    if (includeUpstream) 'upstreamEstablished': prepared.upstreamEstablished,
    'pending': ?prepared.pending,
  });

  Map<String, dynamic>? _pendingRecovery;
  Future<void> _persist({Map<String, dynamic>? pending}) async {
    final prepared = (
      actor: _actor,
      document: _document,
      baseline: _baseline,
      sequence: _sequence,
      published: _published,
      lastSuccess: lastSuccess,
      upstreamEstablished: _upstreamEstablished,
      pending: pending,
    );
    final includeUpstream = _config['provider'] == 'webdav';
    final encoded = await Isolate.run(
      () => _encodePreparedProfile(prepared, includeUpstream: includeUpstream),
    );
    await _box!.put(_profile, encoded);
    await _box!.flush();
    _journalDirty = false;
  }

  @override
  Future<void> configure(Map<String, String> config) async {
    if (_configuring)
      throw const SyncFailure('Hãy chờ lưu cài đặt đồng bộ hiện tại hoàn tất');
    _configuring = true;
    try {
      await _configure(config);
    } finally {
      _configuring = false;
      _updateWebDavPolling(WidgetsBinding.instance.lifecycleState);
    }
    if (enabled) unawaited(_autoSync());
  }

  Future<void> _configure(Map<String, String> config) async {
    if (!ready)
      throw const SyncFailure('Lưu trữ đồng bộ trên máy này chưa sẵn sàng');
    final submitted = Map<String, String>.of(config);
    final previewRevision = submitted.remove('webdavPreview');
    final key = submitted['provider']!;
    final original = Map<String, String>.of(
      key == 'webdav' ? _savedWebDav() : _providerConfigs[key] ?? {},
    );
    final followsSavedCredential =
        original['profile'] != null &&
        (submitted['password'] ?? '') == (original['password'] ?? '');
    if (_running != null) await _running;
    await _serial(() async {
      final prior = key == 'webdav'
          ? _savedWebDav()
          : _providerConfigs[key] ?? {};
      if (followsSavedCredential && prior['profile'] != original['profile']) {
        throw const SyncFailure(
          'Trạng thái đăng nhập đã thay đổi, vui lòng mở lại cài đặt đồng bộ rồi lưu',
        );
      }
      final effective = {
        ...submitted,
        if (followsSavedCredential) 'password': prior['password'] ?? '',
      };
      final changed = [
        'provider',
        'endpoint',
        'username',
        'password',
        'domain',
        'implicit',
        'folderId',
        'folderParent',
      ].any((key) => effective[key] != prior[key]);
      // Toggling certificate verification on the same server re-verifies via
      // preview without recreating the sync profile/baseline.
      final tlsChanged =
          isWebDavProvider(key) &&
          (effective['allowInsecureTls'] == 'true') !=
              (prior['allowInsecureTls'] == 'true');
      final changingWebDav =
          changed ||
          tlsChanged ||
          key != _config['provider'] ||
          needsWebDavReview;
      if (key == 'webdav' &&
          effective['enabled'] == 'true' &&
          (previewRevision != null || changingWebDav)) {
        if (previewRevision == null ||
            (await _previewWebDav(effective)).revision != previewRevision) {
          throw const SyncFailure(
            'Dữ liệu đồng bộ đã thay đổi, vui lòng xem trước lại rồi lưu',
          );
        }
      }
      final next = {
        ...effective,
        if (effective['enabled'] == 'true') 'unifiedSyncConfirmed': 'true',
        'profile': changed || (prior['profile'] ?? '').isEmpty
            ? newSyncIdentity()
            : prior['profile']!,
      };
      final prepared = await _prepareProfile(next['profile']!);
      final providerConfigs = {..._providerConfigs, key: next};
      final providerConfig = Map<String, String>.of(next);
      // Store the inactive profile first. An interrupted settings save must
      // never point the old in-memory journal at the new destination.
      await _secrets.write(
        key: 'fqapp.multi-device-sync.providers.v1',
        value: jsonEncode(providerConfigs),
      );
      await _secrets.write(
        key: 'fqapp.multi-device-sync.config.v1',
        value: jsonEncode(next),
      );
      _timer?.cancel();
      _captureWork.cancelHistoryDelay();
      _config = next;
      LibraryStore.instance.keepHistoryForSync = hasSelectedSyncBackend;
      _profile = next['profile']!;
      _providerConfigs[key] = providerConfig;
      _applyPreparedProfile(prepared);
      notifyListeners();
    });
  }

  Future<_PreparedProfile> _prepareProfile(String profile) async {
    final box = _box!;
    final existing = _readProfileState(profile);
    if (existing != null) {
      return existing;
    }

    final current = await _current();
    final actor = newSyncIdentity();
    final document = SyncDocument();
    for (final entry in current.values.entries) {
      final value = entry.value;
      final wall = value['time'] ?? value['addedAt'] ?? value['at'];
      document.change(
        entry.key,
        value,
        actor: actor,
        wall: wall is num && wall.isFinite ? wall.toInt() : 0,
      );
    }
    final prepared = (
      actor: actor,
      document: document,
      baseline: current,
      sequence: 0,
      published: '',
      lastSuccess: null,
      upstreamEstablished: false,
      pending: null,
    );
    await box.put(
      profile,
      _encodePreparedProfile(prepared, includeUpstream: true),
    );
    await box.flush();
    return _readProfileState(profile)!;
  }

  @override
  Future<void> setAutoSync(bool value) async {
    if (_config['provider'] == null) return;
    if (value && needsWebDavReview) {
      throw const SyncFailure(
        'Hãy mở lại cài đặt đồng bộ, xác nhận đích rồi mới bật',
      );
    }
    if (!value) {
      _timer?.cancel();
      _activeTransport?.close();
      _activeUpstream?.close();
    }
    await configure({..._config, 'enabled': '$value'});
  }

  Future<void> _saveProviderConfigs() => _secrets.write(
    key: 'fqapp.multi-device-sync.providers.v1',
    value: jsonEncode(_providerConfigs),
  );

  Future<void> saveProviderCredentials(
    String provider,
    Map<String, String> updates, {
    String? profile,
  }) => _serial(() async {
    final prior = _providerConfigs[provider];
    if (prior == null) return;
    final target = profile ?? prior['profile'];
    if (prior['profile'] == target) {
      _providerConfigs[provider] = {...prior, ...updates};
      await _saveProviderConfigs();
    }
    if (_config['provider'] == provider && _config['profile'] == target) {
      _config = {..._config, ...updates};
      await _secrets.write(
        key: 'fqapp.multi-device-sync.config.v1',
        value: jsonEncode(_config),
      );
    }
    notifyListeners();
  });

  SyncTransport transportFor(Map<String, String> config) {
    final provider = config['provider'];
    if (isWebDavProvider(provider)) {
      return WebDavSyncTransport(
        config['endpoint'] ?? '',
        config['username'] ?? '',
        config['password'] ?? '',
        allowInsecureTls: config['allowInsecureTls'] == 'true',
      );
    }
    if ({'ftp', 'ftps', 'smb'}.contains(provider)) {
      return NativeSyncTransport(config);
    }
    return createCloudSyncTransport(
      config,
      (updates) => saveProviderCredentials(
        provider!,
        updates,
        profile: config['profile'],
      ),
    );
  }

  late final _captureWork = CoalescedSyncWork(
    enqueue: (action) => _serial(action),
    run: () async {
      if (!enabled || !ready || _stopping) return;
      try {
        if (await _capture()) _schedule();
      } catch (_) {
        status = 'Ghi nhật ký đồng bộ cục bộ thất bại, bản ghi vẫn được lưu trên máy này';
        _schedule();
        notifyListeners();
      }
    },
  );

  void _changed() {
    if (!enabled || !ready || _stopping) return;
    _captureWork.request();
  }

  void _readTimeChanged() {
    if (!enabled || !ready || _stopping) return;
    _captureWork.requestAfterHistoryIdle();
  }

  void _historyChanged(BoxEvent event) {
    if (!enabled || !ready || _stopping) return;
    if (event.deleted) {
      _changed();
    } else {
      _captureWork.requestAfterHistoryIdle();
    }
  }

  void _schedule() {
    if (_timer?.isActive ?? false) return;
    // Local scans coalesce independently; throttle network writes while a
    // player updates its position every few seconds.
    final elapsed = DateTime.now().difference(_lastAttempt ?? DateTime(2000));
    final wait = elapsed.inSeconds >= 30 ? 2 : 30 - elapsed.inSeconds;
    _timer = Timer(Duration(seconds: wait), () => unawaited(_autoSync()));
  }

  void _updateWebDavPolling(AppLifecycleState? state) {
    final foreground =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (!enabled ||
        !isWebDavProvider(_config['provider']) ||
        _stopping ||
        !foreground) {
      _webDavPoll?.cancel();
      _webDavPoll = null;
      return;
    }
    _webDavPoll ??= Timer.periodic(
      const Duration(minutes: 2),
      (_) => unawaited(_autoSync()),
    );
  }

  Future<SyncSnapshot> _current() async {
    final library = await LibraryStore.instance.backupSnapshot();
    final shelf = ShelfStore.instance.records();
    final stats = ReadingStatsBackup.capture(
      days: LibraryStore.instance.readTimeSnapshot(),
      kinds: LibraryStore.instance.readTimeKindSnapshot(),
    );
    final groups = ShelfGroupStore.instance.isReady
        ? ShelfGroupStore.instance.backupOrganization()
        : const <String, dynamic>{};

    ReaderMarksBackup? marks;
    if (ReaderBookmarkStore.hiveReady || ReaderUnderlineStore.hiveReady) {
      var bookmarks = const <ReaderBookmark>[];
      var paragraphs = const <ReaderUnderline>[];
      var selections = const <ReaderRangeUnderline>[];
      if (ReaderBookmarkStore.hiveReady) {
        try {
          bookmarks = (await ReaderBookmarkStore.instance.backupSnapshot())
              .where((b) => !b.bookId.startsWith('local_'))
              .toList();
        } catch (_) {}
      }
      if (ReaderUnderlineStore.hiveReady) {
        try {
          final underlines = await ReaderUnderlineStore.instance
              .backupSnapshot();
          paragraphs = underlines.paragraphs
              .where((p) => !p.bookId.startsWith('local_'))
              .toList();
          selections = underlines.selections
              .where((s) => !s.bookId.startsWith('local_'))
              .toList();
        } catch (_) {}
      }
      final candidate = ReaderMarksBackup(
        bookmarks: bookmarks,
        paragraphs: paragraphs,
        selections: selections,
      );
      if (!candidate.isEmpty) marks = candidate;
    }

    TextReplacementsBackup? replacements;
    try {
      await TextReplacementStore.instance.load();
      final tr = TextReplacementStore.instance.snapshot;
      if (tr.rules.isNotEmpty) {
        replacements = TextReplacementsBackup(
          enabled: tr.enabled,
          rules: tr.rules,
        );
      }
    } catch (_) {}

    ThemeBackup? themes;
    PortableSettingsBackup? settings;
    try {
      final sp = await SharedPreferences.getInstance();
      final th = PortableSettingsStore.captureTheme(sp);
      if (!th.isEmpty) themes = th;
      final st = PortableSettingsStore.captureSettings(sp);
      if (!st.isEmpty) settings = st;
    } catch (_) {}

    return Isolate.run(
      () => SyncSnapshot.fromBackup(
        LibraryBackup.capture(
          shelf: shelf,
          history: library.history,
          watched: library.watched,
          groups: groups,
          readingMarks: marks,
          readingStats: stats.isEmpty ? null : stats,
          textReplacements: replacements,
          themes: themes,
          settings: settings,
        ),
      ),
    );
  }

  static WebDavConfig _upstreamConfig(Map<String, String> config) =>
      WebDavConfig(
        directory: config['endpoint'] ?? '',
        username: config['username'] ?? '',
        password: config['password'] ?? '',
        enabled: true,
        allowInsecureTls: config['allowInsecureTls'] == 'true',
      );

  @override
  Future<WebDavSyncPreview> previewWebDav(Map<String, String> config) async {
    if (!ready)
      throw const SyncFailure('Lưu trữ đồng bộ trên máy này chưa sẵn sàng');
    return _serial(() => _previewWebDav(config));
  }

  Future<WebDavSyncPreview> _previewWebDav(Map<String, String> config) async {
    final current = await _current();
    final prior = _savedWebDav();
    final sameTarget = [
      'endpoint',
      'username',
      'password',
    ].every((key) => prior[key] == config[key]);
    final saved = sameTarget ? _readProfileState(prior['profile'] ?? '') : null;
    final baseline = saved?.baseline.values ?? const {};
    final document = saved?.document ?? SyncDocument();
    for (final key in {
      ...baseline.keys.cast<String>(),
      ...current.values.keys,
    }) {
      final value = current.values[key];
      if (syncJson(value) == syncJson(baseline[key])) continue;
      document.change(
        key,
        value,
        actor: saved?.actor ?? 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',
        wall:
            (value?['time'] ?? value?['addedAt'] ?? value?['at']) as int? ?? 0,
      );
    }

    late final ({SyncDocument document, LibraryBackup? remote, String revision})
    preview;
    try {
      final upstream = UpstreamWebDavExchange.connect(_upstreamConfig(config));
      try {
        preview = await upstream.preview(
          document,
          requireJournal: saved?.upstreamEstablished == true,
        );
      } finally {
        upstream.close();
      }
    } on WebDavException catch (error) {
      throw SyncFailure(error.message);
    }

    final remote = preview.remote;
    final remoteBackup = remote == null
        ? null
        : SyncSnapshot.fromBackup(remote).toBackup();
    final desired = SyncSnapshot.fromDocument(preview.document);
    final backup = desired.toBackup();
    final localBackup = current.toBackup();
    return WebDavSyncPreview(
      revision: sha256
          .convert(
            utf8.encode(
              syncJson([
                config['endpoint'],
                config['username'],
                config['allowInsecureTls'] == 'true',
                preview.revision,
                current.values,
              ]),
            ),
          )
          .toString(),
      cloudShelf: remoteBackup?.shelf.length ?? 0,
      cloudHistory: remoteBackup?.history.length ?? 0,
      cloudEpisodes: remoteBackup?.episodeCount ?? 0,
      localShelf: localBackup.shelf.length,
      localHistory: localBackup.history.length,
      localEpisodes: localBackup.episodeCount,
      mergedShelf: backup.shelf.length,
      mergedHistory: backup.history.length,
      mergedEpisodes: backup.episodeCount,
      localRemovals: current.values.keys
          .where((key) => !desired.values.containsKey(key))
          .length,
    );
  }

  Future<bool> _capture() async {
    // Explicit sync and in-flight reconciliation already read current history.
    _captureWork.cancelHistoryDelay();
    final snapshot = await _current();
    final pending = _pendingRecovery;
    final captured = await diffLocalSyncCapture(snapshot, _baseline, pending);
    final current = captured.current;
    final firstCapture = _box!.get(_profile) == null;
    final changed = captured.changes.isNotEmpty;
    for (final key in captured.changes.keys) {
      _document.change(
        key,
        current.values[key],
        actor: _actor,
        wall: firstCapture
            ? ((current.values[key]?['time'] ??
                          current.values[key]?['addedAt'] ??
                          current.values[key]?['at'] ??
                          0)
                      as num)
                  .toInt()
            : DateTime.now().millisecondsSinceEpoch,
      );
    }
    _baseline = current;
    _pendingRecovery = null;
    // Also persist recovery reconciliation when it produced no new operation.
    _journalDirty =
        _journalDirty ||
        changed ||
        pending != null ||
        _box!.get(_profile) == null;
    if (_journalDirty) {
      await _persist();
    }
    return changed;
  }

  SyncTransport _transport() {
    return transportFor(_config);
  }

  Future<void> _autoSync() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!enabled ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      return Future.value();
    }
    return sync();
  }

  @override
  Future<void> sync() {
    if (!ready ||
        !hasSelectedSyncBackend ||
        needsWebDavReview ||
        _stopping ||
        _configuring) {
      return Future.value();
    }
    if (_running != null) return _running!;
    final future = _sync();
    _running = future;
    return future.whenComplete(() => _running = null);
  }

  Future<void> _applyMerged(SyncSnapshot desired) async {
    final backup = await prepareMergedSyncApply(desired, _baseline);
    if (backup == null) return;
    // Capture a local pre-sync snapshot before mutating local stores so the
    // user can one-tap roll back any unexpected remote merge.
    BackupSnapshotMeta? snapshot;
    try {
      snapshot = await BackupSnapshotStore.instance.capture(
        reason: 'Ảnh chụp tự động trước khi hợp nhất đồng bộ đám mây',
      );
    } catch (_) {
      // Snapshot directory may be unavailable in isolated test bindings.
    }
    // Write the intent first so a process death cannot turn a downloaded
    // deletion into a fresh local add on next startup.
    await _persist(pending: desired.values);
    _pendingRecovery = desired.values;
    try {
      final shelfApplied = await ShelfStore.instance.applySyncedRecords(
        incoming: backup.shelf,
        acceptsCurrent: (shelf) => SyncSnapshot.fromBackup(
          LibraryBackup.capture(shelf: shelf, history: [], watched: {}),
        ).sameDomain(_baseline, 's|'),
      );
      if (shelfApplied) _baseline.replaceDomain(desired, 's|');
      final libraryApplied = await LibraryStore.instance.applySyncedRecords(
        history: backup.history,
        watched: backup.watched,
        acceptsCurrent: (history, watched) {
          final current = SyncSnapshot.fromBackup(
            LibraryBackup.capture(
              shelf: [],
              history: history,
              watched: watched,
            ),
          );
          return current.sameDomain(_baseline, 'h|') &&
              current.sameDomain(_baseline, 'w|');
        },
      );
      if (libraryApplied) {
        _baseline.replaceDomain(desired, 'h|');
        _baseline.replaceDomain(desired, 'w|');
      }

      // Expanded sync domains: reading stats, groups, marks, rules, themes, settings.
      if (!desired.sameDomain(_baseline, 'rt|')) {
        if (backup.readingStats case final stats? when !stats.isEmpty) {
          await LibraryStore.instance.mergeReadTimeBackup(
            days: stats.days,
            kinds: stats.kinds,
          );
        }
        _baseline.replaceDomain(desired, 'rt|');
      }
      if ((!desired.sameDomain(_baseline, 'gp|') ||
              !desired.sameDomain(_baseline, 'ga|')) &&
          ShelfGroupStore.instance.isReady) {
        if (backup.groups.isNotEmpty) {
          await ShelfGroupStore.instance.mergeBackup(backup.groups);
        }
        _baseline.replaceDomain(desired, 'gp|');
        _baseline.replaceDomain(desired, 'ga|');
      }
      if (!desired.sameDomain(_baseline, 'bm|') ||
          !desired.sameDomain(_baseline, 'up|') ||
          !desired.sameDomain(_baseline, 'ur|')) {
        if (backup.readingMarks case final marks? when !marks.isEmpty) {
          if (ReaderBookmarkStore.hiveReady && marks.bookmarks.isNotEmpty) {
            await ReaderBookmarkStore.instance.mergeBackup(marks.bookmarks);
          }
          if (ReaderUnderlineStore.hiveReady &&
              (marks.paragraphs.isNotEmpty || marks.selections.isNotEmpty)) {
            await ReaderUnderlineStore.instance.mergeBackup(
              marks.paragraphs,
              marks.selections,
            );
          }
        }
        _baseline.replaceDomain(desired, 'bm|');
        _baseline.replaceDomain(desired, 'up|');
        _baseline.replaceDomain(desired, 'ur|');
      }
      if (!desired.sameDomain(_baseline, 'tr|') ||
          !desired.sameDomain(_baseline, 'trm|')) {
        if (backup.textReplacements case final tr? when !tr.isEmpty) {
          await TextReplacementStore.instance.mergeBackup(tr);
        }
        _baseline.replaceDomain(desired, 'tr|');
        _baseline.replaceDomain(desired, 'trm|');
      }
      final themesChanged =
          !desired.sameDomain(_baseline, 'th|') ||
          !desired.sameDomain(_baseline, 'thp|');
      final settingsChanged = !desired.sameDomain(_baseline, 'st|');
      if (themesChanged || settingsChanged) {
        try {
          final sp = await SharedPreferences.getInstance();
          if (themesChanged &&
              backup.themes != null &&
              !backup.themes!.isEmpty) {
            await PortableSettingsStore.applyTheme(sp, backup.themes!);
          }
          if (settingsChanged &&
              backup.settings != null &&
              !backup.settings!.isEmpty) {
            await PortableSettingsStore.applySettings(sp, backup.settings!);
          }
          await PortableSettingsStore.reloadAllInMemoryStores(sp);
        } catch (_) {}
        if (themesChanged) {
          _baseline.replaceDomain(desired, 'th|');
          _baseline.replaceDomain(desired, 'thp|');
        }
        if (settingsChanged) _baseline.replaceDomain(desired, 'st|');
      }

      _pendingRecovery = null;
      await _persist();
      await _capture(); // Capture user writes that raced the conditional apply.
    } catch (_) {
      if (snapshot != null) {
        try {
          await BackupSnapshotStore.instance.rollback(snapshot.id);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Rolls back to a local snapshot while paused inside the serial sync queue
  /// so active auto-sync records the rolled-back state with a newer version.
  Future<void> rollbackToSnapshot(String snapshotId) async {
    if (!ready) {
      await BackupSnapshotStore.instance.rollback(snapshotId);
      return;
    }
    await _serial(() async {
      await BackupSnapshotStore.instance.rollback(snapshotId);
      if (enabled) {
        await _capture();
        _schedule();
      }
    });
  }

  Future<void> _sync() async {
    busy = true;
    status = 'Đang hợp nhất bản ghi đa thiết bị…';
    notifyListeners();
    _timer?.cancel();
    _lastAttempt = DateTime.now();
    SyncTransport? transport;
    try {
      await _serial(_capture);
      if (_config['provider'] == 'webdav') {
        final upstream = UpstreamWebDavExchange.connect(
          _upstreamConfig(_config),
        );
        _activeUpstream = upstream;
        final published = await _serial(() async => _document.copy());
        final merged = await upstream.sync(
          published,
          requireJournal: _upstreamEstablished,
        );
        final serverVersion = await _documentVersion(merged);
        await _serial(() async {
          await _capture();
          final (document, snapshot) = await _reconcileWebDav(
            merged,
            _document,
          );
          _document = document;
          _upstreamEstablished = true;
          await _applyMerged(snapshot);
          lastSuccess = DateTime.now();
          await _persist();
          if (await _documentVersion(_document) != serverVersion) {
            _schedule();
          }
        });
        _failures = 0;
        status = 'Đồng bộ hoàn tất';
        return;
      }
      transport = _transport();
      _activeTransport = transport;
      final exchange = SyncExchange(transport);
      final slots = await exchange.readAll(
        prepare: _config['provider'] != 'webdav-compat',
      );
      late SyncSlot outgoing;
      await _serial(() async {
        await _capture();
        final merged = _document.copy();
        for (final slot in slots.values) {
          merged.merge(slot.document);
        }
        final desired = SyncSnapshot.fromDocument(merged);
        _document = merged;
        if ((slots[_actor]?.sequence ?? 0) > _sequence) {
          _sequence = slots[_actor]!.sequence;
        }
        await _applyMerged(desired);
        outgoing = SyncSlot(_actor, _sequence + 1, _document.copy());
      });
      final fingerprint = sha256
          .convert(utf8.encode(syncJson(outgoing.document.toJson())))
          .toString();
      // Recreate our slots if a user intentionally changed/emptied the folder.
      final didPublish =
          fingerprint != _published || !slots.containsKey(_actor);
      if (didPublish) {
        await exchange.publish(outgoing);
      }
      await _serial(() async {
        if (didPublish) _sequence = outgoing.sequence;
        _published = fingerprint;
        lastSuccess = DateTime.now();
        await _persist();
        if (syncJson(_document.toJson()) !=
            syncJson(outgoing.document.toJson())) {
          _schedule();
        }
      });
      _failures = 0;
      status = 'Đồng bộ hoàn tất';
    } catch (error) {
      _failures++;
      status = error is SyncFailure
          ? error.message
          : error is WebDavException
          ? error.message
          : error is FormatException
          ? error.message
          : 'Đồng bộ chưa hoàn tất, bản ghi trên máy đã được giữ lại';
      if (enabled && !_stopping) {
        _timer = Timer(
          Duration(seconds: min(300, 30 * (1 << min(_failures, 4)))),
          () => unawaited(_autoSync()),
        );
      }
    } finally {
      transport?.close();
      _activeUpstream?.close();
      _activeUpstream = null;
      _activeTransport = null;
      busy = false;
      notifyListeners();
    }
  }

  static Future<String> _documentVersion(SyncDocument document) =>
      Isolate.run(() => syncJson(document.toJson()));

  static Future<(SyncDocument, SyncSnapshot)> _reconcileWebDav(
    SyncDocument merged,
    SyncDocument local,
  ) => Isolate.run(() {
    merged.merge(local);
    return (merged, SyncSnapshot.fromDocument(merged));
  });

  /// Called before closing Hive on desktop, and by integration tests. Cancels
  /// network IO but flushes the local journal; no reading records are removed.
  Future<void> shutdown() async {
    _stopping = true;
    _captureWork.cancelHistoryDelay();
    _timer?.cancel();
    _webDavPoll?.cancel();
    _activeTransport?.close();
    _activeUpstream?.close();
    await _running;
    if (_box == null) return;
    await _historySubscription?.cancel();
    _historySubscription = null;
    LibraryStore.instance.watchedListenable.removeListener(_changed);
    LibraryStore.instance.readTimeListenable.removeListener(_readTimeChanged);
    ShelfStore.instance.listenable.removeListener(_changed);
    ShelfGroupStore.instance.listenable.removeListener(_changed);
    TextReplacementStore.instance.changes.removeListener(_changed);
    AppThemeStyleStore.instance.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    if (enabled) await _serial(_capture);
    _timer?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateWebDavPolling(state);
    if (state == AppLifecycleState.resumed) unawaited(_autoSync());
    if (state == AppLifecycleState.paused) _changed();
  }
}
