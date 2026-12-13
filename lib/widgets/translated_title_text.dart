import 'package:material_ui/material_ui.dart';

import '../services/list_title_translation.dart';

/// Tên truyện trong danh sách: hiển thị nguyên văn trước, bản dịch Việt
/// về thì thay tại chỗ (xem [ListTitleTranslator]). Cùng tham số trình
/// bày như [Text] ở các điểm dùng: style/maxLines/overflow giữ nguyên
/// nên chiều cao dòng không đổi, tiêu đề dịch dài hơn bị ellipsis như
/// nguyên văn. Tính năng tắt hoặc tiêu đề không có chữ Hán thì y hệt
/// [Text] thường.
class TranslatedTitleText extends StatefulWidget {
  const TranslatedTitleText(
    this.title, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  final String title;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  @override
  State<TranslatedTitleText> createState() => _TranslatedTitleTextState();
}

class _TranslatedTitleTextState extends State<TranslatedTitleText> {
  final _translator = ListTitleTranslator.instance;

  @override
  void initState() {
    super.initState();
    _translator.addListener(_onTranslated);
    _translator.request(widget.title);
  }

  @override
  void didUpdateWidget(TranslatedTitleText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _translator.request(widget.title);
    }
  }

  @override
  void dispose() {
    _translator.removeListener(_onTranslated);
    super.dispose();
  }

  void _onTranslated() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      _translator.cached(widget.title) ?? widget.title,
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
    );
  }
}
