import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_log.dart';
import 'boss_key_preferences.dart';
import 'boss_key_service.dart';
import 'desktop_platform.dart';
import 'native_player.dart';
import 'playback_hotkey_preferences.dart';

/// A separate native registration. Recording suspends both desktop shortcuts.
class PlaybackHotkeyService {
  PlaybackHotkeyService._();

  static final instance = PlaybackHotkeyService._();
  final status = ValueNotifier(const BossKeyStatus());
  BossKeyNativeBridge _bridge = MethodChannelDesktopHotkeyBridge(
    playback: true,
  );
  bool Function() _platformSupported = () => isMediaDesktop;
  Future<void> Function() _togglePlayback = NativePlayer.toggleActivePlayback;
  DateTime Function() _clock = DateTime.now;
  DateTime? _lastTrigger;
  Future<void>? _queue;
  bool _initialized = false;
  int _recording = 0;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final previous = _queue;
    final completer = Completer<T>();
    Future<void> run() async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    }

    late final Future<void> tail;
    final next = previous == null ? run() : previous.then((_) => run());
    tail = next.catchError((Object _) {}).whenComplete(() {
      if (identical(_queue, tail)) _queue = null;
    });
    _queue = tail;
    return completer.future;
  }

  Future<void> initialize() => _serialize(() async {
    if (!_platformSupported()) return;
    try {
      await _prepare();
      if (PlaybackHotkeyPreferences.instance.enabled.value) {
        final result = await _apply(enabled: true, persist: false);
        if (!result.ok) {
          status.value = status.value.copyWith(
            errorMessage: result.errorMessage,
          );
        }
      }
    } catch (error, stack) {
      AppLog.w(
        'playback-hotkey',
        'Khởi tạo phím tắt phát toàn cục thất bại',
        error: error,
        stack: stack,
      );
      status.value = status.value.copyWith(errorMessage: _describe(error));
    }
  });

  Future<void> _prepare() async {
    await PlaybackHotkeyPreferences.instance.load();
    await BossKeyPreferences.instance.load();
    if (_initialized) return;
    _bridge.setTriggerHandler(handleTriggered);
    final caps = await _bridge.capabilities();
    status.value = status.value.copyWith(
      globalHotkeySupported: caps.globalHotkey,
      backend: caps.backend,
    );
    _initialized = true;
  }

  Future<BossKeyApplyResult> setEnabled(bool enabled) =>
      _serialize(() => _apply(enabled: enabled));

  Future<BossKeyApplyResult> updateShortcut(BossKeyShortcut shortcut) =>
      _serialize(() => _apply(shortcut: shortcut));

  Future<BossKeyApplyResult> _apply({
    bool? enabled,
    BossKeyShortcut? shortcut,
    bool persist = true,
  }) async {
    if (!_platformSupported()) {
      return const BossKeyApplyResult.failure(
        'Nền tảng hiện tại không hỗ trợ phím tắt phát toàn cục',
      );
    }
    final prefs = PlaybackHotkeyPreferences.instance;
    final previous = status.value;
    try {
      await _prepare();
      final nextEnabled = enabled ?? prefs.enabled.value;
      final nextShortcut = shortcut ?? prefs.shortcut.value;
      final validation = nextShortcut.validationError;
      if (validation != null) return BossKeyApplyResult.failure(validation);
      if ((nextShortcut.key == 'F11' && !nextShortcut.hasAnyModifier) ||
          (nextShortcut.key == 'B' &&
              nextShortcut.ctrl &&
              !nextShortcut.alt &&
              !nextShortcut.shift &&
              !nextShortcut.meta)) {
        return const BossKeyApplyResult.failure(
          'Phím tắt này đã được dùng cho toàn màn hình hoặc mục lục của trình đọc, vui lòng chọn tổ hợp phím khác',
        );
      }
      if ((nextEnabled || shortcut != null) &&
          BossKeyPreferences.instance.enabled.value &&
          nextShortcut == BossKeyPreferences.instance.shortcut.value) {
        return const BossKeyApplyResult.failure(
          'Phím tắt này đã được dùng cho phím sếp, vui lòng chọn tổ hợp phím khác',
        );
      }
      if (nextEnabled) {
        if (!status.value.globalHotkeySupported) {
          return const BossKeyApplyResult.failure(
            'Phiên desktop hiện tại không hỗ trợ phím tắt toàn cục; với Wayland hãy chuyển sang X11',
          );
        }
        await _bridge.register(nextShortcut);
        if (_recording > 0) await _bridge.unregister();
      } else {
        await _bridge.unregister();
      }
      if (persist) {
        final saved = shortcut != null
            ? await prefs.setShortcut(nextShortcut)
            : await prefs.setEnabled(nextEnabled);
        if (!saved)
          throw StateError('Không lưu được cài đặt phím tắt phát toàn cục');
      }
      status.value = status.value.copyWith(
        registered: nextEnabled && _recording == 0,
        activeShortcut: nextEnabled && _recording == 0 ? nextShortcut : null,
        clearActiveShortcut: !nextEnabled || _recording > 0,
        clearErrorMessage: true,
      );
      return const BossKeyApplyResult.success();
    } catch (error, stack) {
      // Restoring the old registration also handles a preference-write failure.
      try {
        if (previous.registered && previous.activeShortcut != null) {
          await _bridge.register(previous.activeShortcut!);
        } else {
          await _bridge.unregister();
        }
        status.value = previous.copyWith(errorMessage: _describe(error));
      } catch (_) {
        status.value = previous.copyWith(
          registered: false,
          clearActiveShortcut: true,
          errorMessage: 'Khôi phục phím tắt cũ thất bại, hãy bật lại phím tắt phát toàn cục',
        );
      }
      AppLog.w(
        'playback-hotkey',
        'Đặt phím tắt phát toàn cục thất bại',
        error: error,
        stack: stack,
      );
      return BossKeyApplyResult.failure(status.value.errorMessage);
    }
  }

  Future<void> beginRecording() => _serialize(() async {
    _recording++;
    if (_recording != 1 || !status.value.registered) return;
    await _bridge.unregister();
    status.value = status.value.copyWith(
      registered: false,
      clearActiveShortcut: true,
    );
  });

  Future<BossKeyApplyResult> endRecording() => _serialize(() async {
    if (_recording == 0) return const BossKeyApplyResult.success();
    _recording--;
    if (_recording > 0 || !PlaybackHotkeyPreferences.instance.enabled.value) {
      return const BossKeyApplyResult.success();
    }
    return _apply(enabled: true, persist: false);
  });

  Future<void> handleTriggered() async {
    if (!_platformSupported() ||
        _recording > 0 ||
        !status.value.registered ||
        !PlaybackHotkeyPreferences.instance.enabled.value) {
      return;
    }
    final now = _clock();
    if (_lastTrigger != null &&
        now.difference(_lastTrigger!) < const Duration(milliseconds: 300)) {
      return;
    }
    _lastTrigger = now;
    try {
      await _togglePlayback();
    } catch (error, stack) {
      AppLog.w(
        'playback-hotkey',
        'Chuyển trạng thái phát thất bại',
        error: error,
        stack: stack,
      );
    }
  }

  Future<void> shutdown() => _serialize(() async {
    _bridge.setTriggerHandler(null);
    if (_platformSupported() && _initialized) await _bridge.unregister();
    _initialized = false;
    _recording = 0;
    status.value = const BossKeyStatus();
  });

  String _describe(Object error) {
    if (error is MissingPluginException)
      return 'Môi trường desktop hiện tại chưa kết nối kênh phím tắt toàn cục';
    if (error is PlatformException) {
      if (error.code == 'HOTKEY_CONFLICT')
        return 'Phím tắt này đã bị ứng dụng khác hoặc phím sếp chiếm, hãy đổi tổ hợp phím';
      return error.message ?? 'Đăng ký phím tắt phát toàn cục thất bại';
    }
    return 'Không lưu hoặc đăng ký được phím tắt phát toàn cục, vui lòng thử lại';
  }

  @visibleForTesting
  void resetForTest({
    BossKeyNativeBridge? bridge,
    Future<void> Function()? togglePlayback,
    bool Function()? platformSupported,
    DateTime Function()? clock,
  }) {
    _bridge.setTriggerHandler(null);
    _bridge = bridge ?? MethodChannelDesktopHotkeyBridge(playback: true);
    _togglePlayback = togglePlayback ?? NativePlayer.toggleActivePlayback;
    _platformSupported = platformSupported ?? (() => isMediaDesktop);
    _clock = clock ?? DateTime.now;
    _lastTrigger = null;
    _initialized = false;
    _recording = 0;
    _queue = null;
    status.value = const BossKeyStatus();
  }
}
