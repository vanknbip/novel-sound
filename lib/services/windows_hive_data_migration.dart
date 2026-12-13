import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'app_log.dart';

/// Startup-only, byte-preserving relocation before any Hive boxes are opened.
/// A verified staging directory is renamed atomically; its manifest records
/// exactly which originals may be removed, including on a subsequent launch.
class WindowsHiveDataMigration {
  WindowsHiveDataMigration._(this.directory, this._source, this._manifest);

  final Directory directory;
  final Directory? _source;
  final Map<String, String> _manifest;
  String? warning;

  static const _markerName = '.migration-v1.json';
  static const _userWarning =
      'Di chuyển thư mục dữ liệu Windows chưa hoàn thành, tệp gốc đã được giữ lại.'
      'Đừng xóa thủ công các tệp này để tránh mất kệ sách, tiến độ đọc, cài đặt hoặc cache;'
      'Hãy đóng các cửa sổ phiên bản cũ khác rồi khởi động lại ứng dụng và thử lại.';
  static String? _pendingUserWarning;

  // Keep historical names here when stores are renamed or removed. Documents
  // is shared with other apps: an extension or prefix alone is not ownership.
  static const legacyBoxNames = <String>{
    'shelf',
    'history',
    'read_time',
    'watched_episodes',
    'digg',
    'guide',
    'shelf_groups_v1',
    'chapter_cache_v1',
    'chapter_cache_catalog_v1',
    'chapter_offline_images_v1',
    'home_feed_cache_v1',
    'rank_cache_v1',
    'reader_bookmarks_v1',
    'reader_underlines_v1',
    'pending_local_marks_v1',
    'audio_download_v1',
    'drama_download_v1',
    'download_resume_v1',
    'multi_device_sync_v1',
    'webdav_sync_state',
    'bookcharacterprofiles',
    'bookcharacters',
    'ai_settings_v1',
    'ai_formal_v1',
    'ai_runs_v1',
    'ai_requests_v1',
    'ai_feedback_chapter_v1',
    'ai_prompts_v1',
    'ai_candidates_v1',
    'ai_trials_v1',
    'ai_trial_results_v1',
    'ai_usage_aggregate_v1',
    'ai_pending_bindings_v1',
    'ai_chapter_status_v1',
    'ai_meta_v1',
  };

  static String? takePendingUserWarning() {
    final warning = _pendingUserWarning;
    _pendingUserWarning = null;
    return warning;
  }

  static bool _isOwnedName(String name) {
    if (p.basename(name) != name) return false;
    final extension = p.extension(name).toLowerCase();
    if (!{'.hive', '.hivec', '.lock'}.contains(extension)) return false;
    var box = p.basenameWithoutExtension(name).toLowerCase();
    if (box.endsWith('_enc')) box = box.substring(0, box.length - 4);
    return legacyBoxNames.contains(box);
  }

  static List<File> _files(Directory directory) {
    if (!directory.existsSync()) return [];
    return directory
        .listSync(followLinks: false)
        .whereType<File>()
        .where((file) => _isOwnedName(p.basename(file.path)))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  /// Failures before the directory switch use the intact legacy directory.
  /// Once `hive` exists it is canonical: errors must never silently switch back
  /// to stale Documents data. Even fresh installs get a durable manifest.
  static Future<WindowsHiveDataMigration> prepare({
    required Future<Directory> Function() documentsDirectory,
    required Future<Directory> Function() supportDirectory,
  }) async {
    _pendingUserWarning = null;
    final documents = await documentsDirectory();
    // If support cannot be resolved, we cannot tell whether migration already
    // committed. Let the startup retry screen handle it rather than show stale
    // or empty data as a successful launch.
    final support = await supportDirectory();
    final target = Directory(p.join(support.path, 'hive'));
    await support.create(recursive: true);
    final guard = await File(p.join(support.path, '.hive-migration.lock'))
        .open(mode: FileMode.append);
    try {
      await guard.lock(FileLock.exclusive);
      if (await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        final json = jsonDecode(
          await File(p.join(target.path, _markerName)).readAsString(),
        ) as Map<String, dynamic>;
        if (json['version'] != 1)
          throw const FormatException('Phiên bản thư mục dữ liệu không rõ');
        final manifest = Map<String, String>.from(json['files'] as Map);
        if (manifest.keys.any((name) => !_isOwnedName(name))) {
          throw const FormatException(
            'Danh sách chuyển thư mục dữ liệu chứa tệp không xác định',
          );
        }
        final migration = WindowsHiveDataMigration._(
          target,
          Directory(json['source'] as String),
          manifest,
        );
        await migration._checkRemainingCopies();
        return migration;
      }

      final locks = <String, RandomAccessFile>{};
      final stage = Directory(p.join(support.path, '.hive-migration-v1'));
      var legacy = _files(documents);
      try {
        // Use the same nonblocking OS locks as Hive. Never snapshot a box
        // still being written by an older process. Missing locks are created
        // only for already-existing app data boxes, never on fresh installs.
        final boxNames = legacy
            .map((f) => p.basenameWithoutExtension(f.path))
            .toSet();
        for (final box in boxNames.toList()..sort()) {
          final lock = await File(p.join(documents.path, '$box.lock'))
              .open(mode: FileMode.append);
          locks['$box.lock'] = lock;
          await lock.lock(FileLock.exclusive);
        }
        legacy = _files(documents);
        // An interrupted staging copy is disposable: Documents is still the
        // source of truth until the single same-volume directory rename.
        if (await stage.exists()) await stage.delete(recursive: true);
        await stage.create();
        final manifest = <String, String>{};
        Future<String> digestSource(File source) async {
          final lock = locks[p.basename(source.path)];
          if (lock == null) return _digest(source);
          // Windows disallows reading a locked range through a second handle.
          await lock.setPosition(0);
          return sha256
              .convert(await lock.read(await lock.length()))
              .toString();
        }

        for (final source in legacy) {
          final name = p.basename(source.path);
          final digest = await digestSource(source);
          manifest[name] = digest;
          // Lock files contain no user records; Hive recreates them on open.
          if (name.endsWith('.lock')) continue;
          final copy = await source.copy(p.join(stage.path, name));
          final raf = await copy.open(mode: FileMode.append);
          try {
            await raf.flush();
          } finally {
            await raf.close();
          }
          if (await _digest(copy) != digest) {
            throw FileSystemException(
              'Kiểm tra sao chép tệp Hive thất bại',
              source.path,
            );
          }
        }
        for (final source in legacy) {
          if (await digestSource(source) != manifest[p.basename(source.path)]) {
            throw FileSystemException(
              'Dữ liệu cũ đã thay đổi trong quá trình chuyển',
              source.path,
            );
          }
        }
        await File(p.join(stage.path, _markerName)).writeAsString(
          jsonEncode({
            'version': 1,
            'source': documents.absolute.path,
            'files': manifest,
          }),
          flush: true,
        );
        await stage.rename(target.path);
        return WindowsHiveDataMigration._(target, documents, manifest);
      } catch (error, stack) {
        // No partial file was ever published at target. Keep staging for the
        // next retry; never delete or overwrite any source on this path.
        AppLog.w('hive', _userWarning, error: error, stack: stack);
        if (legacy.isEmpty) rethrow; // Fresh installs must not write Documents.
        _pendingUserWarning = _userWarning;
        return WindowsHiveDataMigration._(documents, null, const {})
          ..warning = _userWarning;
      } finally {
        for (final lock in locks.values.toList().reversed) {
          await lock.close();
        }
      }
    } finally {
      await guard.close();
    }
  }

  Future<bool> _hasCopy(String name) async {
    if (await File(p.join(directory.path, name)).exists()) return true;
    if (name.endsWith('.hivec') &&
        await File(p.join(directory.path, p.setExtension(name, '.hive')))
            .exists()) {
      return true;
    }
    // The existing encrypted migration may have converted and deleted _enc.
    final plain = name.replaceFirst('_enc.', '.');
    return plain != name &&
        (await File(p.join(directory.path, plain)).exists() ||
            await File(p.join(directory.path, p.setExtension(plain, '.hive')))
                .exists());
  }

  Future<void> _checkRemainingCopies() async {
    for (final name in _manifest.keys.where((n) => !n.endsWith('.lock'))) {
      if (await File(p.join(_source!.path, name)).exists() &&
          !await _hasCopy(name)) {
        throw FileSystemException(
          'Thư mục hỗ trợ ứng dụng thiếu hộp dữ liệu đã di chuyển, tệp gốc đã được giữ lại. Vui lòng không xóa thủ công, kiểm tra thư mục rồi thử lại.',
          p.join(directory.path, name),
        );
      }
    }
  }

  /// Delete only the recorded snapshot, under the same OS locks used by Hive.
  /// Never touch changed originals or files introduced after the migration.
  Future<void> complete() async {
    if (_source == null || _manifest.isEmpty) return;
    await _checkRemainingCopies();
    var incomplete = false;
    final boxes = _manifest.keys.map(p.basenameWithoutExtension).toSet();
    for (final box in boxes) {
      final names = _manifest.keys.where(
        (n) => p.basenameWithoutExtension(n) == box,
      );
      if (!names.any((n) => File(p.join(_source.path, n)).existsSync())) {
        continue;
      }
      final lockFile = File(p.join(_source.path, '$box.lock'));
      final hadLockFile = await lockFile.exists();
      RandomAccessFile? lock;
      var locked = false;
      try {
        lock = await lockFile.open(mode: FileMode.append);
        await lock.lock(FileLock.exclusive);
        locked = true;
        for (final name in names.where((n) => !n.endsWith('.lock'))) {
          final source = File(p.join(_source.path, name));
          if (!await source.exists()) continue;
          if (await _digest(source) != _manifest[name] ||
              !await _hasCopy(name)) {
            incomplete = true;
            continue;
          }
          await source.delete();
        }
      } catch (error, stack) {
        incomplete = true;
        AppLog.w(
          'hive',
          'Tệp dữ liệu cũ tạm thời chưa dọn dẹp, giữ tệp gốc',
          error: error,
          stack: stack,
        );
      } finally {
        await lock?.close();
      }
      // Windows cannot delete a locked file. Close only after deleting its
      // data; a changed/live box keeps its lock and all unverified originals.
      if (locked &&
          !await File(p.join(_source.path, '$box.hive')).exists() &&
          !await File(p.join(_source.path, '$box.hivec')).exists()) {
        try {
          if (await lockFile.exists()) {
            final expected = _manifest['$box.lock'];
            if (!hadLockFile ||
                expected == null ||
                await _digest(lockFile) == expected) {
              await lockFile.delete();
            } else {
              incomplete = true;
            }
          }
        } catch (error, stack) {
          incomplete = true;
          AppLog.w(
            'hive',
            'Tệp khóa cũ tạm thời chưa dọn dẹp',
            error: error,
            stack: stack,
          );
        }
      }
    }
    if (incomplete) {
      warning = _pendingUserWarning =
          'Dữ liệu đã chuyển đến thư mục hỗ trợ ứng dụng, tệp cũ trong thư mục gốc tài liệu đã thay đổi hoặc không dọn dẹp được.'
          'Đừng xóa thủ công các tệp này; hãy đóng cửa sổ phiên bản cũ rồi khởi động lại ứng dụng và thử lại, khi cần hãy sao lưu và kiểm tra nhật ký ứng dụng.';
    }
  }

  static Future<String> _digest(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();
}
