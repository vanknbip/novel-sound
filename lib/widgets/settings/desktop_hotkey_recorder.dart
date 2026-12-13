import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/boss_key_preferences.dart';
import '../../services/boss_key_service.dart';
import '../../services/playback_hotkey_preferences.dart';
import '../../services/playback_hotkey_service.dart';
import '../home/home_design.dart';

class DesktopHotkeyRecorderDialog extends StatefulWidget {
  const DesktopHotkeyRecorderDialog({
    super.key,
    required this.initialShortcut,
    this.playback = false,
  });

  final BossKeyShortcut initialShortcut;
  final bool playback;
  BossKeyShortcut get defaultShortcut => playback
      ? PlaybackHotkeyPreferences.defaultShortcut
      : BossKeyShortcut.defaultShortcut;

  @override
  State<DesktopHotkeyRecorderDialog> createState() =>
      _DesktopHotkeyRecorderDialogState();
}

class _DesktopHotkeyRecorderDialogState
    extends State<DesktopHotkeyRecorderDialog> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'boss-key-recorder');
  late BossKeyShortcut _candidate = widget.initialShortcut;
  bool _capturedNew = false;
  String? _error;
  bool _saving = false;
  bool _recordingReady = false;
  String? _heldModifiersText;

  @override
  void initState() {
    super.initState();
    unawaited(_beginRecording());
  }

  Future<void> _beginRecording() async {
    try {
      await Future.wait([
        BossKeyService.instance.beginRecording(),
        PlaybackHotkeyService.instance.beginRecording(),
      ]);
      if (mounted) setState(() => _recordingReady = true);
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Không thể tạm dừng phím tắt toàn cục, vui lòng đóng rồi thử lại',
        );
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    unawaited(BossKeyService.instance.endRecording());
    unawaited(PlaybackHotkeyService.instance.endRecording());
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (_saving || !_recordingReady) return KeyEventResult.handled;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;

    if (event is KeyUpEvent) {
      final held = _formatHeldModifiers(pressed);
      if (held != _heldModifiersText) {
        setState(() => _heldModifiersText = held);
      }
      return KeyEventResult.handled;
    }

    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final logical = event.logicalKey;
    final hasModifier =
        pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight) ||
        pressed.contains(LogicalKeyboardKey.control) ||
        pressed.contains(LogicalKeyboardKey.altLeft) ||
        pressed.contains(LogicalKeyboardKey.altRight) ||
        pressed.contains(LogicalKeyboardKey.alt) ||
        pressed.contains(LogicalKeyboardKey.shiftLeft) ||
        pressed.contains(LogicalKeyboardKey.shiftRight) ||
        pressed.contains(LogicalKeyboardKey.shift) ||
        pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight) ||
        pressed.contains(LogicalKeyboardKey.meta);

    if (logical == LogicalKeyboardKey.escape && !hasModifier) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }

    if (BossKeyShortcut.isModifierLogicalKey(logical)) {
      final effective = {...pressed, logical};
      setState(() {
        _heldModifiersText = _formatHeldModifiers(effective);
        _error = null;
      });
      return KeyEventResult.handled;
    }

    final captured = BossKeyShortcut.fromKeyEvent(event, pressedKeys: pressed);
    if (captured == null) {
      setState(() {
        _heldModifiersText = null;
        _error = 'Tạm thời không hỗ trợ phím này, vui lòng đổi sang chữ cái, số hoặc phím chức năng';
      });
      return KeyEventResult.handled;
    }

    setState(() {
      _heldModifiersText = null;
      _candidate = captured;
      _capturedNew = true;
      _error = captured.validationError;
    });
    return KeyEventResult.handled;
  }

  String? _formatHeldModifiers(Set<LogicalKeyboardKey> pressed) {
    final parts = <String>[
      if (pressed.contains(LogicalKeyboardKey.controlLeft) ||
          pressed.contains(LogicalKeyboardKey.controlRight) ||
          pressed.contains(LogicalKeyboardKey.control))
        'Ctrl',
      if (pressed.contains(LogicalKeyboardKey.altLeft) ||
          pressed.contains(LogicalKeyboardKey.altRight) ||
          pressed.contains(LogicalKeyboardKey.alt))
        'Alt',
      if (pressed.contains(LogicalKeyboardKey.shiftLeft) ||
          pressed.contains(LogicalKeyboardKey.shiftRight) ||
          pressed.contains(LogicalKeyboardKey.shift))
        'Shift',
      if (pressed.contains(LogicalKeyboardKey.metaLeft) ||
          pressed.contains(LogicalKeyboardKey.metaRight) ||
          pressed.contains(LogicalKeyboardKey.meta))
        Theme.of(context).platform == TargetPlatform.windows ? 'Win' : 'Super',
    ];
    return parts.isEmpty ? null : '${parts.join(' + ')} + ...';
  }

  Future<void> _save() async {
    if (_saving) return;
    final validation = _candidate.validationError;
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = widget.playback
        ? await PlaybackHotkeyService.instance.updateShortcut(_candidate)
        : await BossKeyService.instance.updateShortcut(_candidate);
    if (!mounted) return;
    if (result.ok) {
      Navigator.of(context).pop(_candidate);
      return;
    }
    setState(() {
      _saving = false;
      _error = result.errorMessage ?? 'Đặt phím tắt thất bại, vui lòng thử lại';
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final canSave = _recordingReady && !_saving && _candidate.isValid;
    final display = _heldModifiersText ?? _candidate.formatLabel();

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.playback
              ? 'Đặt phím tắt phát/tạm dừng toàn cục'
              : 'Đặt phím sếp',
        ),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Nhấn trực tiếp tổ hợp phím mong muốn (ví dụ Alt + Q, Ctrl + Shift + H hoặc F9). Nhấn Esc để hủy.',
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
              const SizedBox(height: 16),
              Container(
                key: const ValueKey('boss-key-recorder-display'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 20,
                ),
                decoration: BoxDecoration(
                  color: palette.soft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _error != null
                        ? Theme.of(context).colorScheme.error
                        : palette.line,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  display,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: palette.ink,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (_error != null)
                Text(
                  _error!,
                  key: const ValueKey('boss-key-recorder-error'),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(context).colorScheme.error,
                  ),
                )
              else
                Text(
                  _capturedNew ? 'Nhấn “Lưu” để áp dụng ngay' : 'Trong lúc ghi đã tạm treo phím boss và phím phát toàn cục, sẽ không kích hoạt nhầm',
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    setState(() {
                      _candidate = widget.defaultShortcut;
                      _capturedNew = true;
                      _heldModifiersText = null;
                      _error = null;
                    });
                    _focusNode.requestFocus();
                  },
            child: const Text('Khôi phục mặc định'),
          ),
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Hủy'),
          ),
          FilledButton(
            key: const ValueKey('boss-key-recorder-save'),
            onPressed: canSave ? _save : null,
            child: _saving
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Lưu'),
          ),
        ],
      ),
    );
  }
}
