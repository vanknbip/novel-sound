enum ComicReadingMode {
  inherit('Mặc định'),
  strip('Truyện tranh dọc'),
  stripWithGaps('Truyện tranh dọc (khoảng trắng giữa các trang)'),
  pageLeftToRight('Một trang (trái sang phải)'),
  pageRightToLeft('Một trang (phải sang trái)'),
  pageVertical('Một trang (dọc)');

  const ComicReadingMode(this.label);

  final String label;

  bool get isPaged => switch (this) {
    pageLeftToRight || pageRightToLeft || pageVertical => true,
    _ => false,
  };

  double get pageGap => this == stripWithGaps ? 8 : 0;

  static ComicReadingMode? parse(Object? value) {
    for (final mode in values) {
      if (mode.name == value) return mode;
    }
    return null;
  }
}
