import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../services/reader_preferences.dart';
import 'reader_listen_capsule.dart';
import 'reader_theme.dart';

/// The transport and speed layers replace classic chapter selection together.
class ReaderClassicListeningControls extends StatefulWidget {
  const ReaderClassicListeningControls({
    super.key,
    required this.preset,
    required this.playback,
  });

  final ReaderThemePreset preset;
  final ReaderMenuPlayback playback;

  @override
  State<ReaderClassicListeningControls> createState() =>
      _ReaderClassicListeningControlsState();
}

class _ReaderClassicListeningControlsState
    extends State<ReaderClassicListeningControls> {
  double? _seek;

  @override
  Widget build(BuildContext context) {
    final playback = widget.playback;
    final rate = playback.rate.clamp(.5, 3.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Column(
          key: const ValueKey('reader-classic-playback-layer'),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _button(
                  'previous-sentence',
                  LucideIcons.skip_back,
                  'Câu trước',
                  playback.onPreviousSentence,
                ),
                _button(
                  'toggle',
                  playback.playing ? LucideIcons.pause : LucideIcons.play,
                  playback.playing
                      ? 'Tạm dừng đọc thành tiếng'
                      : 'Tiếp tục đọc thành tiếng',
                  playback.onToggle,
                ),
                _button(
                  'stop',
                  LucideIcons.square,
                  'Dừng đọc thành tiếng',
                  playback.onStop,
                ),
                _button(
                  'next-sentence',
                  LucideIcons.skip_forward,
                  'Câu tiếp theo',
                  playback.onNextSentence,
                ),
                _button(
                  'more',
                  LucideIcons.ellipsis,
                  'Tùy chọn đọc thành tiếng',
                  playback.onMore,
                ),
              ],
            ),
            Row(
              children: [
                _button(
                  'listen-previous-chapter',
                  LucideIcons.chevron_first,
                  'Chương trước',
                  playback.onPreviousChapter,
                ),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: Slider(
                      key: const ValueKey('reader-classic-listen-seek'),
                      value: (_seek ?? playback.progress).clamp(0, 1),
                      semanticFormatterCallback: (value) =>
                          'Tiến độ đọc thành tiếng ${(value * 100).round()}%',
                      onChanged: playback.onSeek == null
                          ? null
                          : (value) => setState(() => _seek = value),
                      onChangeEnd: playback.onSeek == null
                          ? null
                          : (value) {
                              setState(() => _seek = null);
                              playback.onSeek!(value);
                            },
                    ),
                  ),
                ),
                _button(
                  'listen-next-chapter',
                  LucideIcons.chevron_last,
                  'Chương tiếp theo',
                  playback.onNextChapter,
                ),
              ],
            ),
          ],
        ),
        Column(
          key: const ValueKey('reader-classic-speed-layer'),
          children: [
            Row(
              children: [
                _button(
                  'rate-minus',
                  LucideIcons.minus,
                  'Giảm tốc độ nói',
                  playback.onRate != null && rate > .5
                      ? () => playback.onRate!(_stepRate(rate, -1))
                      : null,
                ),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: Slider(
                      key: const ValueKey('reader-classic-rate-slider'),
                      min: .5,
                      max: 3,
                      divisions: 25,
                      value: rate,
                      semanticFormatterCallback: (value) =>
                          'Tốc độ nói ${value.toStringAsFixed(1)} lần',
                      onChanged: playback.onRate,
                    ),
                  ),
                ),
                _button(
                  'rate-plus',
                  LucideIcons.plus,
                  'Tăng tốc độ đọc',
                  playback.onRate != null && rate < 3
                      ? () => playback.onRate!(_stepRate(rate, 1))
                      : null,
                ),
              ],
            ),
            Text(
              'Tốc độ nói ${rate.toStringAsFixed(1)}×',
              key: const ValueKey('reader-classic-rate-value'),
              style: TextStyle(
                color: widget.preset.paletteOf(context).textColor,
                fontSize: 12,
              ),
            ),
            if (playback.onSleepMinutes != null)
              Row(
                key: const ValueKey('reader-classic-sleep-layer'),
                children: [
                  Icon(
                    LucideIcons.timer,
                    size: 20,
                    color: widget.preset.paletteOf(context).textColor,
                  ),
                  Expanded(
                    child: SizedBox(
                      height: 40,
                      child: Slider(
                        key: const ValueKey('reader-classic-sleep-slider'),
                        max: 180,
                        divisions: 180,
                        value: playback.sleepMinutes.clamp(0, 180).toDouble(),
                        semanticFormatterCallback: (value) => value == 0
                            ? 'Tắt hẹn giờ'
                            : 'Đóng sau ${value.round()} phút',
                        onChanged: (value) =>
                            playback.onSleepMinutes!(value.round()),
                      ),
                    ),
                  ),
                  Text(
                    playback.sleepAtChapterEnd
                        ? 'Nghe hết chương này'
                        : playback.sleepMinutes == 0
                        ? 'Hẹn giờ tắt'
                        : '${playback.sleepMinutes} phút',
                    style: TextStyle(
                      color: widget.preset.paletteOf(context).textColor,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  double _stepRate(double rate, int direction) =>
      ((rate * 10).round() + direction).clamp(5, 30) / 10;

  Widget _button(
    String key,
    IconData icon,
    String label,
    VoidCallback? onTap,
  ) => IconButton(
    key: ValueKey('reader-classic-$key'),
    tooltip: label,
    onPressed: onTap,
    icon: Icon(icon, size: 24),
    style: IconButton.styleFrom(
      foregroundColor: widget.preset.paletteOf(context).textColor,
      disabledForegroundColor: widget.preset.paletteOf(context).mutedTextColor,
      minimumSize: const Size(40, 40),
      padding: const EdgeInsets.all(8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );
}
