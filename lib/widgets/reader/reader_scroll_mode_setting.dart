import 'package:material_ui/material_ui.dart';

import '../../services/reader_preferences.dart';
import 'settings/reader_settings_widgets.dart';

class ReaderScrollModeSetting extends StatelessWidget {
  const ReaderScrollModeSetting({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final ReaderScrollChapterMode value;
  final ValueChanged<ReaderScrollChapterMode> onChanged;

  @override
  Widget build(BuildContext context) => ReaderSettingsRow(
    key: const ValueKey('reader-scroll-chapter-mode'),
    label: 'Xuyên chương',
    child: ReaderSettingsChipRow(
      children: [
        for (final mode in const [
          ReaderScrollChapterMode.joined,
          ReaderScrollChapterMode.replace,
        ])
          ReaderSettingsChip(
            key: ValueKey('reader-cross-chapter-${mode.name}'),
            label: mode == ReaderScrollChapterMode.joined
                ? 'Ghép bằng đường phân cách'
                : 'Chuyển trực tiếp',
            selected: value == mode,
            onTap: () => onChanged(mode),
          ),
      ],
    ),
  );
}
