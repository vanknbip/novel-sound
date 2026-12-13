import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'app_log.dart';
import 'boss_key_preferences.dart';
import 'desktop_platform.dart';
import 'native_player.dart';
import 'playback_hotkey_preferences.dart';

/// Current runtime status of the desktop boss key service.
@immutable
class BossKeyStatus {
  const BossKeyStatus({
    this.globalHotkeySupported = true,
    this.backend = 'unknown',
    this.registered = false,
    this.activeShortcut,
    this.hidden = false,
    this.errorMessage,
  });

  final bool globalHotkeySupported;
  final String backend;
  final bool registered;
  final BossKeyShortcut? activeShortcut;
  final bool hidden;
  final String? errorMessage;

  BossKeyStatus copyWith({
    bool? globalHotkeySupported,
    String? backend,
    bool? registered,
    BossKeyShortcut? activeShortcut,
    bool clearActiveShortcut = false,
    bool? hidden,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) => BossKeyStatus(
    globalHotkeySupported: globalHotkeySupported ?? this.globalHotkeySupported,
    backend: backend ?? this.backend,
    registered: registered ?? this.registered,
    activeShortcut: clearActiveShortcut
        ? null
        : (activeShortcut ?? this.activeShortcut),
    hidden: hidden ?? this.hidden,
    errorMessage: clearErrorMessage
        ? null
        : (errorMessage ?? this.errorMessage),
  );
}

/// Outcome of enabling, disabling, or updating the boss key shortcut.
@immutable
class BossKeyApplyResult {
  const BossKeyApplyResult.success() : ok = true, errorMessage = null;
  const BossKeyApplyResult.failure(this.errorMessage) : ok = false;

  final bool ok;
  final String? errorMessage;
}

/// Native global-hotkey bridge (Windows Win32 `RegisterHotKey`, Linux X11 `XGrabKey`).
abstract class BossKeyNativeBridge {
  Future<({bool globalHotkey, String backend})> capabilities();
  Future<void> register(BossKeyShortcut shortcut);
  Future<void> unregister();
  void setTriggerHandler(Future<void> Function()? onTriggered);
}

/// Desktop window visibility and taskbar control for the boss key.
abstract class BossKeyWindowControl {
  Future<bool> isVisible();
  Future<void> hide();
  Future<void> restore();
}

class MethodChannelDesktopHotkeyBridge implements BossKeyNativeBridge {
  MethodChannelDesktopHotkeyBridge({this.playback = false});

  final bool playback;
  static const _channel = MethodChannel('fqapp/boss_key');
  static final _handlers = <bool, Future<void> Function()>{};

  @override
  Future<({bool globalHotkey, String backend})> capabilities() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('capabilities');
    return (
      globalHotkey: map?['globalHotkey'] == true,
      backend: map?['backend'] is String
          ? map!['backend'] as String
          : 'unknown',
    );
  }

  @override
  Future<void> register(BossKeyShortcut shortcut) async {
    await _channel.invokeMethod<void>(
      playback ? 'registerPlayback' : 'register',
      shortcut.toPlatformArgs(),
    );
  }

  @override
  Future<void> unregister() async {
    await _channel.invokeMethod<void>(
      playback ? 'unregisterPlayback' : 'unregister',
    );
  }

  @override
  void setTriggerHandler(Future<void> Function()? onTriggered) {
    if (onTriggered == null) {
      _handlers.remove(playback);
    } else {
      _handlers[playback] = onTriggered;
    }
    if (_handlers.isEmpty) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTriggered') {
        await _handlers[false]?.call();
      } else if (call.method == 'onPlaybackTriggered') {
        await _handlers[true]?.call();
      }
      return null;
    });
  }
}

class _WindowManagerBossKeyControl implements BossKeyWindowControl {
  @override
  Future<bool> isVisible() => windowManager.isVisible();

  @override
  Future<void> hide() async {
    await windowManager.hide();
    await windowManager.setSkipTaskbar(true);
  }

  @override
  Future<void> restore() async {
    await windowManager.setSkipTaskbar(false);
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }
}

/// Coordinates desktop global hotkey registration, window hiding/restoration,
/// and pausing active media playback (drama video, audiobook, system TTS).
class BossKeyService {
  BossKeyService._();

  static final BossKeyService instance = BossKeyService._();

  static const _triggerDebounce = Duration(milliseconds: 300);

  /// Registered by `AudioPlaybackScope` so audiobook and system-TTS sessions
  /// pause through their own controllers (updating UI and SMTC/MPRIS cleanly).
  static Future<void> Function()? pauseAudioScope;

  BossKeyNativeBridge _bridge = MethodChannelDesktopHotkeyBridge();
  BossKeyWindowControl _windowControl = _WindowManagerBossKeyControl();
  Future<void> Function()? _pausePlaybackOverride;
  DateTime Function() _clock = DateTime.now;
  bool Function() _platformSupported = () => isMediaDesktop;

  final ValueNotifier<BossKeyStatus> status = ValueNotifier<BossKeyStatus>(
    const BossKeyStatus(),
  );

  bool _initialized = false;
  bool _toggling = false;
  int _recordingDepth = 0;
  DateTime? _lastTriggerAt;
  Future<void>? _opQueue;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final previous = _opQueue;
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
      if (identical(_opQueue, tail)) _opQueue = null;
    });
    _opQueue = tail;
    return completer.future;
  }

  /// Queries native capabilities and registers the saved shortcut if enabled.
  ///
  /// Never throws on startup: failures are surfaced through [status] and logs.
  Future<void> initialize() => _serialize(() async {
    if (!_platformSupported()) return;
    await BossKeyPreferences.instance.load();
    _bridge.setTriggerHandler(handleTriggered);
    _initialized = true;

    try {
      final caps = await _bridge.capabilities();
      status.value = status.value.copyWith(
        globalHotkeySupported: caps.globalHotkey,
        backend: caps.backend,
      );
      if (!caps.globalHotkey) {
        if (BossKeyPreferences.instance.enabled.value) {
          status.value = status.value.copyWith(
            registered: false,
            clearActiveShortcut: true,
            errorMessage: _unsupportedMessage(caps.backend),
          );
        }
        return;
      }
    } on MissingPluginException {
      status.value = status.value.copyWith(
        globalHotkeySupported: false,
        backend: 'missing',
        registered: false,
        clearActiveShortcut: true,
        errorMessage:
            'Môi trường desktop hiện tại chưa kết nối kênh phím tắt toàn cục',
      );
      return;
    } catch (error, stack) {
      AppLog.w(
        'boss-key',
        'Truy vấn khả năng phím ẩn nhanh thất bại',
        error: error,
        stack: stack,
      );
    }

    if (BossKeyPreferences.instance.enabled.value && _recordingDepth == 0) {
      final shortcut = BossKeyPreferences.instance.shortcut.value;
      try {
        await _bridge.register(shortcut);
        status.value = status.value.copyWith(
          registered: true,
          activeShortcut: shortcut,
          clearErrorMessage: true,
        );
      } catch (error, stack) {
        final message = _describeError(error, shortcut);
        AppLog.w(
          'boss-key',
          'Đăng ký phím sếp khi khởi động thất bại: $message',
          error: error,
          stack: stack,
        );
        status.value = status.value.copyWith(
          registered: false,
          clearActiveShortcut: true,
          errorMessage: message,
        );
      }
    }
  });

  /// Enables or disables the global boss key.
  ///
  /// Enabling registers the native hotkey first so a conflicting or unsupported
  /// session never leaves the switch enabled without a working recovery key.
  Future<BossKeyApplyResult> setEnabled(bool enabled) => _serialize(() async {
    if (!_platformSupported()) {
      return const BossKeyApplyResult.failure(
        'Nền tảng hiện tại không hỗ trợ phím boss',
      );
    }
    if (!_initialized) {
      await _ensureInitializedInsideQueue();
    }
    final prefs = BossKeyPreferences.instance;
    final shortcut = prefs.shortcut.value;

    if (!enabled) {
      try {
        await _bridge.unregister();
      } catch (error, stack) {
        AppLog.w(
          'boss-key',
          'Hủy đăng ký phím ẩn nhanh thất bại',
          error: error,
          stack: stack,
        );
      }
      final saved = await prefs.setEnabled(false);
      status.value = status.value.copyWith(
        registered: false,
        clearActiveShortcut: true,
        clearErrorMessage: true,
      );
      if (!saved) {
        return const BossKeyApplyResult.failure(
          'Phím sếp đã tắt nhưng không lưu được cài đặt',
        );
      }
      return const BossKeyApplyResult.success();
    }

    if (!status.value.globalHotkeySupported) {
      final message = _unsupportedMessage(status.value.backend);
      status.value = status.value.copyWith(
        registered: false,
        clearActiveShortcut: true,
        errorMessage: message,
      );
      return BossKeyApplyResult.failure(message);
    }

    final validation = shortcut.validationError;
    if (validation != null) {
      status.value = status.value.copyWith(errorMessage: validation);
      return BossKeyApplyResult.failure(validation);
    }

    final conflict = await _playbackShortcutConflict(shortcut);
    if (conflict != null) return BossKeyApplyResult.failure(conflict);

    try {
      await _bridge.register(shortcut);
    } catch (error, stack) {
      final message = _describeError(error, shortcut);
      AppLog.w(
        'boss-key',
        'Bật phím sếp thất bại: $message',
        error: error,
        stack: stack,
      );
      final isUnsupported =
          error is PlatformException && error.code == 'UNSUPPORTED_DISPLAY';
      status.value = status.value.copyWith(
        globalHotkeySupported: isUnsupported
            ? false
            : status.value.globalHotkeySupported,
        registered: false,
        clearActiveShortcut: true,
        errorMessage: message,
      );
      return BossKeyApplyResult.failure(message);
    }

    final saved = await prefs.setEnabled(true);
    if (!saved) {
      try {
        await _bridge.unregister();
      } catch (_) {}
      status.value = status.value.copyWith(
        registered: false,
        clearActiveShortcut: true,
        errorMessage: 'Không thể lưu trạng thái công tắc phím ẩn nhanh',
      );
      return const BossKeyApplyResult.failure(
        'Không thể lưu trạng thái công tắc phím ẩn nhanh',
      );
    }

    status.value = status.value.copyWith(
      registered: true,
      activeShortcut: shortcut,
      clearErrorMessage: true,
    );
    return const BossKeyApplyResult.success();
  });

  /// Updates the configured shortcut.
  ///
  /// When the boss key is enabled and not currently suspended for recording,
  /// attempts to register [shortcut] before persisting so a conflicting key
  /// leaves the previous working binding untouched.
  Future<BossKeyApplyResult> updateShortcut(BossKeyShortcut shortcut) =>
      _serialize(() async {
        final validation = shortcut.validationError;
        if (validation != null) {
          return BossKeyApplyResult.failure(validation);
        }
        final prefs = BossKeyPreferences.instance;
        await prefs.load();
        final conflict = await _playbackShortcutConflict(shortcut);
        if (conflict != null) return BossKeyApplyResult.failure(conflict);
        final previous = prefs.shortcut.value;
        final enabled = prefs.enabled.value;

        if (enabled && _platformSupported()) {
          if (!_initialized) {
            await _ensureInitializedInsideQueue();
          }
          if (!status.value.globalHotkeySupported) {
            return BossKeyApplyResult.failure(
              _unsupportedMessage(status.value.backend),
            );
          }
          try {
            await _bridge.register(shortcut);
          } catch (error, stack) {
            final message = _describeError(error, shortcut);
            AppLog.w(
              'boss-key',
              'Thay phím ẩn nhanh thất bại: $message',
              error: error,
              stack: stack,
            );
            return BossKeyApplyResult.failure(message);
          }
        }

        final saved = await prefs.setShortcut(shortcut);
        if (!saved) {
          if (enabled && _platformSupported()) {
            if (_recordingDepth == 0) {
              try {
                await _bridge.register(previous);
              } catch (_) {}
            } else {
              try {
                await _bridge.unregister();
              } catch (_) {}
            }
          }
          return const BossKeyApplyResult.failure(
            'Không thể lưu cài đặt phím tắt mới',
          );
        }

        if (enabled && _platformSupported()) {
          status.value = status.value.copyWith(
            registered: true,
            activeShortcut: shortcut,
            clearErrorMessage: true,
          );
        }
        return const BossKeyApplyResult.success();
      });

  /// Suspends the active global hotkey while the user records a new shortcut.
  Future<void> beginRecording() => _serialize(() async {
    _recordingDepth++;
    if (_recordingDepth == 1 &&
        status.value.registered &&
        _platformSupported()) {
      try {
        await _bridge.unregister();
      } catch (error, stack) {
        AppLog.w(
          'boss-key',
          'Tạm dừng phím boss trước khi ghi thất bại',
          error: error,
          stack: stack,
        );
      }
      status.value = status.value.copyWith(
        registered: false,
        clearActiveShortcut: true,
      );
    }
  });

  /// Resumes the global hotkey after shortcut recording finishes.
  Future<BossKeyApplyResult> endRecording() => _serialize(() async {
    if (_recordingDepth == 0) return const BossKeyApplyResult.success();
    _recordingDepth--;
    if (_recordingDepth > 0) return const BossKeyApplyResult.success();

    if (!_platformSupported() || !BossKeyPreferences.instance.enabled.value) {
      return const BossKeyApplyResult.success();
    }
    if (!status.value.globalHotkeySupported) {
      return BossKeyApplyResult.failure(
        _unsupportedMessage(status.value.backend),
      );
    }

    final shortcut = BossKeyPreferences.instance.shortcut.value;
    if (status.value.registered && status.value.activeShortcut == shortcut) {
      return const BossKeyApplyResult.success();
    }
    try {
      await _bridge.register(shortcut);
      status.value = status.value.copyWith(
        registered: true,
        activeShortcut: shortcut,
        clearErrorMessage: true,
      );
      return const BossKeyApplyResult.success();
    } catch (error, stack) {
      final message = _describeError(error, shortcut);
      AppLog.w(
        'boss-key',
        'Khôi phục đăng ký phím boss thất bại: $message',
        error: error,
        stack: stack,
      );
      status.value = status.value.copyWith(
        registered: false,
        clearActiveShortcut: true,
        errorMessage: message,
      );
      return BossKeyApplyResult.failure(message);
    }
  });

  /// Handles a native global hotkey trigger.
  ///
  /// When the window is visible, pauses all active playback (drama video,
  /// audiobook, system TTS) and hides the window including its taskbar entry.
  /// Pressing the boss key again restores and focuses the window while keeping
  /// playback paused.
  Future<void> handleTriggered() async {
    if (!_platformSupported()) return;
    if (_recordingDepth > 0 || _toggling) return;
    if (!BossKeyPreferences.instance.enabled.value && !status.value.hidden) {
      return;
    }

    final now = _clock();
    final last = _lastTriggerAt;
    if (last != null && now.difference(last) < _triggerDebounce) {
      return;
    }
    _lastTriggerAt = now;
    _toggling = true;
    try {
      final currentlyHidden = status.value.hidden;
      var visible = !currentlyHidden;
      if (!currentlyHidden) {
        try {
          visible = await _windowControl.isVisible();
        } catch (error, stack) {
          AppLog.w(
            'boss-key',
            'Kiểm tra khả năng hiển thị cửa sổ thất bại',
            error: error,
            stack: stack,
          );
          visible = true;
        }
      }

      if (visible && !currentlyHidden) {
        final pause = BossKeyPreferences.instance.pauseWhenHidden.value;
        DesktopPlatform.bossKeyKeepsPlayback = !pause;
        try {
          if (pause) await _pauseAllPlayback();
          await _windowControl.hide();
        } catch (_) {
          DesktopPlatform.bossKeyKeepsPlayback = false;
          rethrow;
        }
        status.value = status.value.copyWith(hidden: true);
      } else {
        await _windowControl.restore();
        DesktopPlatform.bossKeyKeepsPlayback = false;
        status.value = status.value.copyWith(hidden: false);
      }
    } catch (error, stack) {
      AppLog.w(
        'boss-key',
        'Phím sếp chuyển trạng thái cửa sổ thất bại',
        error: error,
        stack: stack,
      );
    } finally {
      _toggling = false;
    }
  }

  /// Releases the global hotkey before desktop app shutdown.
  Future<void> shutdown() => _serialize(() async {
    if (!_platformSupported()) return;
    _bridge.setTriggerHandler(null);
    if (status.value.registered || _initialized) {
      try {
        await _bridge.unregister();
      } catch (error, stack) {
        AppLog.w(
          'boss-key',
          'Hủy đăng ký phím sếp trước khi thoát thất bại',
          error: error,
          stack: stack,
        );
      }
    }
    _initialized = false;
    DesktopPlatform.bossKeyKeepsPlayback = false;
    _recordingDepth = 0;
    status.value = status.value.copyWith(
      registered: false,
      clearActiveShortcut: true,
      hidden: false,
    );
  });

  Future<void> _ensureInitializedInsideQueue() async {
    await BossKeyPreferences.instance.load();
    _bridge.setTriggerHandler(handleTriggered);
    _initialized = true;
    try {
      final caps = await _bridge.capabilities();
      status.value = status.value.copyWith(
        globalHotkeySupported: caps.globalHotkey,
        backend: caps.backend,
      );
    } on MissingPluginException {
      status.value = status.value.copyWith(
        globalHotkeySupported: false,
        backend: 'missing',
      );
    } catch (_) {
      // Keep optimistic default; register() will surface any concrete error.
    }
  }

  Future<void> _pauseAllPlayback() async {
    final override = _pausePlaybackOverride;
    if (override != null) {
      try {
        await override();
      } catch (error, stack) {
        AppLog.w(
          'boss-key',
          'Callback tạm dừng phát của phím sếp thất bại',
          error: error,
          stack: stack,
        );
      }
      return;
    }
    try {
      await pauseAudioScope?.call();
    } catch (error, stack) {
      AppLog.w(
        'boss-key',
        'Phím sếp tạm dừng nghe sách/đọc thành tiếng thất bại',
        error: error,
        stack: stack,
      );
    }
    try {
      await NativePlayer.pauseOthers();
    } catch (error, stack) {
      AppLog.w(
        'boss-key',
        'Phím sếp tạm dừng trình phát video/âm thanh thất bại',
        error: error,
        stack: stack,
      );
    }
  }

  Future<String?> _playbackShortcutConflict(BossKeyShortcut shortcut) async {
    final prefs = PlaybackHotkeyPreferences.instance;
    await prefs.load();
    return prefs.enabled.value && prefs.shortcut.value == shortcut
        ? 'Phím tắt ${shortcut.formatLabel()} đã dùng cho phát/tạm dừng toàn cục, hãy chọn tổ hợp phím khác'
        : null;
  }

  String _unsupportedMessage(String backend) {
    if (backend == 'wayland') {
      return 'Hiện là phiên Wayland, chưa hỗ trợ phím boss toàn cục sau khi ẩn; hãy chuyển sang phiên X11 hoặc đặt GDK_BACKEND=x11';
    }
    return 'Phiên desktop hiện tại không hỗ trợ phím tắt toàn cục';
  }

  String _describeError(Object error, BossKeyShortcut shortcut) {
    if (error is MissingPluginException) {
      return 'Môi trường desktop hiện tại chưa kết nối kênh phím tắt toàn cục';
    }
    if (error is PlatformException) {
      switch (error.code) {
        case 'HOTKEY_CONFLICT':
          return 'Phím tắt ${shortcut.formatLabel()} đã bị ứng dụng khác chiếm, hãy đổi tổ hợp phím khác';
        case 'UNSUPPORTED_DISPLAY':
          return error.message?.isNotEmpty == true
              ? error.message!
              : _unsupportedMessage('wayland');
        case 'INVALID_ARGUMENT':
          return error.message?.isNotEmpty == true
              ? error.message!
              : 'Bố cục bàn phím hiện tại không hỗ trợ ${shortcut.formatLabel()}';
        default:
          return error.message?.isNotEmpty == true
              ? error.message!
              : 'Đăng ký phím tắt toàn cục ${shortcut.formatLabel()} thất bại';
      }
    }
    return 'Đăng ký phím tắt toàn cục ${shortcut.formatLabel()} thất bại';
  }

  @visibleForTesting
  void resetForTest({
    BossKeyNativeBridge? bridge,
    BossKeyWindowControl? windowControl,
    Future<void> Function()? pausePlayback,
    DateTime Function()? clock,
    bool Function()? platformSupported,
  }) {
    _bridge.setTriggerHandler(null);
    _bridge = bridge ?? MethodChannelDesktopHotkeyBridge();
    _windowControl = windowControl ?? _WindowManagerBossKeyControl();
    _pausePlaybackOverride = pausePlayback;
    _clock = clock ?? DateTime.now;
    _platformSupported = platformSupported ?? (() => isMediaDesktop);
    _initialized = false;
    DesktopPlatform.bossKeyKeepsPlayback = false;
    _toggling = false;
    _recordingDepth = 0;
    _lastTriggerAt = null;
    _opQueue = null;
    status.value = const BossKeyStatus();
  }
}
