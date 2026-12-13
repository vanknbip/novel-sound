import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../services/audio_playback_choice.dart';
import '../../services/system_tts.dart';
import '../home/home_design.dart';
import 'audio_quick_rows.dart';

/// Shared voice selector sheet used by both [SystemTtsSettingsPage] and
/// [showTtsLiveControlSheet]. Prioritizes Chinese local voices and displays a
/// graceful hint when the active TTS engine does not expose a voice list.
Future<String?> showSystemTtsVoiceSheet(
  BuildContext context, {
  required List<SystemTtsVoice> voices,
  required String? selectedVoice,
  VoidCallback? onOpenSystemSettings,
}) async {
  // Returns '' for engine default, non-empty voice name, or null on cancel.
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final palette = HomePalette.of(sheetContext);
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
          ),
          child: Column(
            key: const ValueKey('tts-voice-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Chọn giọng đọc thành tiếng',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(LucideIcons.x, size: 18),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      key: const ValueKey('tts-voice-option-default'),
                      leading: Icon(
                        selectedVoice == null
                            ? LucideIcons.check
                            : LucideIcons.audio_lines,
                        size: 18,
                      ),
                      title: const Text('Giọng mặc định của engine'),
                      subtitle: const Text(
                        'Theo hệ thống hoặc giọng tiếng Trung mặc định đã chọn trong engine',
                      ),
                      selected: selectedVoice == null,
                      onTap: () => Navigator.pop(sheetContext, ''),
                    ),
                    if (voices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Engine hiện tại không trả về danh sách giọng đọc tùy chọn (một số engine bên thứ ba như MultiTTS chỉ hỗ trợ đổi giọng trong ứng dụng engine).',
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.muted,
                                height: 1.5,
                              ),
                            ),
                            if (onOpenSystemSettings != null) ...[
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () {
                                  Navigator.pop(sheetContext);
                                  onOpenSystemSettings();
                                },
                                icon: const Icon(
                                  LucideIcons.settings_2,
                                  size: 15,
                                ),
                                label: const Text(
                                  'Mở cài đặt giọng nói hệ thống',
                                ),
                              ),
                            ],
                          ],
                        ),
                      )
                    else
                      for (final voice in voices)
                        ListTile(
                          key: ValueKey('tts-voice-option-${voice.name}'),
                          leading: Icon(
                            selectedVoice == voice.name
                                ? LucideIcons.check
                                : (voice.network
                                      ? LucideIcons.cloud
                                      : LucideIcons.audio_lines),
                            size: 18,
                          ),
                          title: Text(
                            voice.displayLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            voice.locale.isEmpty
                                ? voice.name
                                : '${voice.locale}${voice.isChinese ? ' · ưu tiên tiếng Trung' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          selected: selectedVoice == voice.name,
                          onTap: () => Navigator.pop(sheetContext, voice.name),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Live in-reader control sheet for an active [SystemTtsPlayback] session:
/// mid-narration speed, pitch, voice selection, and sleep timer countdown.
Future<void> showTtsLiveControlSheet(
  BuildContext context,
  SystemTtsPlayback tts,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => _TtsLiveControlSheet(tts: tts),
  );
}

class _TtsLiveControlSheet extends StatefulWidget {
  const _TtsLiveControlSheet({required this.tts});
  final SystemTtsPlayback tts;

  @override
  State<_TtsLiveControlSheet> createState() => _TtsLiveControlSheetState();
}

class _TtsLiveControlSheetState extends State<_TtsLiveControlSheet> {
  static const _ratePresets = <double>[0.8, 1.0, 1.2, 1.5, 2.0];
  static const _timerPresets =
      <({String key, String label, SleepTimerChoice choice})>[
        (key: 'off', label: 'Đóng', choice: SleepTimerChoice.off()),
        (
          key: 'chapter',
          label: 'Nghe hết chương này',
          choice: SleepTimerChoice.endOfChapter(),
        ),
        (key: '15', label: '15 phút', choice: SleepTimerChoice.minutes(15)),
        (key: '30', label: '30 phút', choice: SleepTimerChoice.minutes(30)),
        (key: '60', label: '60 phút', choice: SleepTimerChoice.minutes(60)),
      ];

  List<SystemTtsVoice> _voices = const [];
  bool _loadingVoices = true;
  double? _draggingRate;
  double? _draggingPitch;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVoices());
  }

  Future<void> _loadVoices() async {
    final list = await SystemTts.voices(engine: widget.tts.engine);
    if (!mounted) return;
    setState(() {
      _voices = list;
      _loadingVoices = false;
    });
  }

  Future<void> _pickVoice() async {
    final chosen = await showSystemTtsVoiceSheet(
      context,
      voices: _voices,
      selectedVoice: widget.tts.voice,
      onOpenSystemSettings: () => unawaited(SystemTts.openSettings()),
    );
    if (!mounted || chosen == null) return;
    await widget.tts.setLiveVoice(chosen.isEmpty ? null : chosen);
  }

  String _voiceLabel(String? currentVoice) {
    if (currentVoice == null || currentVoice.isEmpty)
      return 'Giọng mặc định của engine';
    for (final v in _voices) {
      if (v.name == currentVoice) return v.displayLabel;
    }
    return currentVoice;
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: ListenableBuilder(
          listenable: widget.tts,
          builder: (context, _) {
            final tts = widget.tts;
            final rate = _draggingRate ?? tts.rate;
            final pitch = _draggingPitch ?? tts.pitch;
            final timerText = sleepTimerLabel(
              atChapterEnd: tts.sleepAtChapterEnd,
              remaining: tts.sleepRemaining,
            );
            return SingleChildScrollView(
              key: const ValueKey('tts-live-control-sheet'),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Điều khiển đọc thành tiếng của hệ thống',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(LucideIcons.x, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Tốc độ đọc thành tiếng (có hiệu lực ngay)',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${rate.toStringAsFixed(1)}×',
                        key: const ValueKey('tts-live-rate-value'),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: HomePalette.accentOf(context),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    key: const ValueKey('tts-live-rate-slider'),
                    value: rate.clamp(0.5, 3.0),
                    min: 0.5,
                    max: 3.0,
                    divisions: 25,
                    label: '${rate.toStringAsFixed(1)}×',
                    onChanged: (v) => setState(() => _draggingRate = v),
                    onChangeEnd: (v) {
                      setState(() => _draggingRate = null);
                      unawaited(tts.setLiveRate(v));
                    },
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final preset in _ratePresets)
                        ChoiceChip(
                          key: ValueKey('tts-live-rate-$preset'),
                          label: Text('${preset.toStringAsFixed(1)}×'),
                          selected: (rate - preset).abs() < 0.05,
                          onSelected: (_) => unawaited(tts.setLiveRate(preset)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Cao độ đọc thành tiếng',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${pitch.toStringAsFixed(1)}×',
                        key: const ValueKey('tts-live-pitch-value'),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: HomePalette.accentOf(context),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    key: const ValueKey('tts-live-pitch-slider'),
                    value: pitch.clamp(0.5, 2.0),
                    min: 0.5,
                    max: 2.0,
                    divisions: 15,
                    label: '${pitch.toStringAsFixed(1)}×',
                    onChanged: (v) => setState(() => _draggingPitch = v),
                    onChangeEnd: (v) {
                      setState(() => _draggingPitch = null);
                      unawaited(tts.setLivePitch(v));
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Hẹn giờ tắt',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        timerText,
                        key: const ValueKey('tts-live-timer-label'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tts.hasSleepTimer
                              ? HomePalette.accentOf(context)
                              : palette.muted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final item in _timerPresets)
                        ChoiceChip(
                          key: ValueKey('tts-timer-${item.key}'),
                          label: Text(item.label),
                          selected: tts.sleepChoice == item.choice,
                          onSelected: (_) => tts.setSleepTimer(item.choice),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  ListTile(
                    key: const ValueKey('tts-live-voice-row'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(LucideIcons.audio_lines, size: 20),
                    title: const Text('Giọng đọc thành tiếng'),
                    subtitle: Text(
                      _loadingVoices
                          ? 'Đang đọc giọng đọc của engine…'
                          : _voiceLabel(tts.voice),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(LucideIcons.chevron_right, size: 16),
                    onTap: _pickVoice,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
