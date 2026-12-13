import 'dart:convert';

import 'package:flutter/foundation.dart';

/// TXT table-of-contents chapter splitting rule, compatible with Legado's
/// `txtTocRule.json` schema (`id`, `name`, `rule`, `example`, `serialNumber`,
/// `enable`).
@immutable
class TxtTocRule {
  const TxtTocRule({
    required this.id,
    required this.name,
    required this.rule,
    this.example = '',
    this.serialNumber = 0,
    this.enable = true,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final String rule;
  final String example;
  final int serialNumber;
  final bool enable;
  final bool builtIn;

  static const autoRuleId = 'auto';
  static const legacyDefaultId = 'builtin_legacy_default';

  static const builtInRules = <TxtTocRule>[
    TxtTocRule(
      id: legacyDefaultId,
      name: 'Chương tổng hợp (mặc định tương thích)',
      rule:
          r'^\s*(?:第[0-9０-９零〇一二三四五六七八九十百千万两]+[章节回卷部集篇].*|'
          r'[0-9]{1,5}[.、 ]+\S.*|'
          r'卷[0-9０-９零〇一二三四五六七八九十百千万两]+.*|'
          r'序章|序言|楔子|前言|后记|尾声|番外(?:第.*)?|正文)\s*$',
      example: 'Chương một Khởi đầu / 001 Mở đầu / Quyển một',
      serialNumber: 0,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_zh_standard',
      name: 'Chương tiếng Trung tiêu chuẩn (第X章/节/回/卷)',
      rule:
          r'^[ \t\u3000]*(?:第[0-9０-９零〇一二三四五六七八九十百千万两壹贰叁肆伍陆柒捌玖拾佰仟萬]+[章节回卷部集篇讲].*|'
          r'序章.*|序言.*|楔子.*|前言.*|后记.*|尾声.*|番外.*)$',
      example: 'Chương một trăm hai mươi ba Phong khởi vân dũng',
      serialNumber: 1,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_numeric_dot',
      name: 'Số thứ tự dạng số (1. / 001、/ 1 tiêu đề)',
      rule: r'^[ \t\u3000]*[0-9０-９]{1,5}[.、．:：\s]+\S.*$',
      example: '001. Khởi hành / 12, Mạch ngầm',
      serialNumber: 2,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_zh_num_list',
      name: 'Số thứ tự bằng chữ số Trung Quốc (Một, / Mười hai Tiêu đề)',
      rule: r'^[ \t\u3000]*[零〇一二三四五六七八九十百千万两]{1,6}[、.．:：\s]+\S.*$',
      example: 'Một, Lần đầu gặp gỡ / Mười hai Mưa núi sắp đến',
      serialNumber: 3,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_bracket',
      name: 'Chương trong ngoặc (/(một)/(1))',
      rule: r'^[ \t\u3000]*[\[【（(]\s*(?:第?[0-9０-９零〇一二三四五六七八九十百千万两]+[章节回卷部集篇]?|[0-9]{1,5})\s*[\]】）)].*$',
      example: '【Chương 1】Gió nổi / (01) Khúc dạo đầu',
      serialNumber: 4,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_english',
      name: 'Tiếng Anh Chapter / Section / Part',
      rule: r'(?i)^[ \t\u3000]*(?:chapter|section|part|book|prologue|epilogue)\b.*$',
      example: 'Chapter 1: The Beginning',
      serialNumber: 5,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_markdown',
      name: 'Tiêu đề Markdown (# / ## tiêu đề)',
      rule: r'^[ \t]*#{1,4}[ \t]+\S.*$',
      example: '# Chương 1 Thanh Phong',
      serialNumber: 6,
      enable: true,
      builtIn: true,
    ),
    TxtTocRule(
      id: 'builtin_volume_chapter',
      name: 'Quyển và chương (Quyển một / Chương một)',
      rule: r'^[ \t\u3000]*(?:第?[0-9０-９零〇一二三四五六七八九十百千万两]+[卷部集].*|第[0-9０-９零〇一二三四五六七八九十百千万两]+[章节回篇].*)$',
      example: 'Quyển một Thiếu niên du / Chương một Xuất sơn',
      serialNumber: 7,
      enable: true,
      builtIn: true,
    ),
  ];

  TxtTocRule copyWith({
    String? id,
    String? name,
    String? rule,
    String? example,
    int? serialNumber,
    bool? enable,
    bool? builtIn,
  }) => TxtTocRule(
    id: id ?? this.id,
    name: name ?? this.name,
    rule: rule ?? this.rule,
    example: example ?? this.example,
    serialNumber: serialNumber ?? this.serialNumber,
    enable: enable ?? this.enable,
    builtIn: builtIn ?? this.builtIn,
  );

  void validateStructure() {
    if (id.trim().isEmpty)
      throw const FormatException('ID quy tắc không được để trống');
    if (name.trim().isEmpty)
      throw const FormatException('Tên quy tắc không được để trống');
    if (rule.trim().isEmpty)
      throw const FormatException(
        'Biểu thức chính quy mục lục không được trống',
      );
    if (name.length > 200 || rule.length > 2048 || example.length > 500) {
      throw const FormatException('Trường quy tắc vượt giới hạn độ dài');
    }
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'rule': rule,
    if (example.isNotEmpty) 'example': example,
    'serialNumber': serialNumber,
    'enable': enable,
    if (builtIn) 'builtIn': true,
  };

  /// Exports standard Legado `txtTocRule.json` entry with numeric `id`.
  Map<String, Object> toLegadoJson({int? orderIndex}) {
    final numericId = int.tryParse(id);
    return {
      'id': numericId ?? _stableNumericId(id),
      if (numericId == null) 'fqId': id,
      'name': name,
      'rule': rule,
      'example': example,
      'serialNumber': orderIndex ?? serialNumber,
      'enable': enable,
    };
  }

  static int _stableNumericId(String raw) {
    var hash = 0x811c9dc5;
    for (final unit in raw.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  factory TxtTocRule.fromJson(Object? value, {String? fallbackId}) {
    if (value is! Map)
      throw const FormatException('Định dạng quy tắc mục lục TXT không hợp lệ');
    final rawFqId = value['fqId'];
    final rawId = value['id'];
    final String id;
    if (rawFqId is String && rawFqId.trim().isNotEmpty) {
      id = rawFqId.trim();
    } else if (rawId is String && rawId.trim().isNotEmpty) {
      id = rawId.trim();
    } else if (rawId is int) {
      id = rawId.toString();
    } else if (fallbackId != null && fallbackId.isNotEmpty) {
      id = fallbackId;
    } else {
      throw const FormatException('Quy tắc mục lục TXT thiếu ID');
    }

    final rawName = value['name'];
    final rawRule = value['rule'];
    if (rawName is! String || rawRule is! String) {
      throw const FormatException(
        'Tên quy tắc mục lục TXT hoặc biểu thức chính quy không hợp lệ',
      );
    }
    final rawExample = value['example'];
    final rawSerial = value['serialNumber'];
    final rawEnable = value['enable'];
    final rawBuiltIn = value['builtIn'];

    final parsed = TxtTocRule(
      id: id,
      name: rawName.trim(),
      rule: rawRule.trim(),
      example: rawExample is String ? rawExample.trim() : '',
      serialNumber: rawSerial is num && rawSerial.isFinite
          ? rawSerial.toInt()
          : 0,
      enable: rawEnable is bool ? rawEnable : true,
      builtIn: rawBuiltIn == true,
    );
    parsed.validateStructure();
    return parsed;
  }
}

class TxtTocRuleCodec {
  const TxtTocRuleCodec._();

  static const maxImportBytes = 2 * 1024 * 1024;

  static ({List<TxtTocRule> rules, int skipped}) decodeImport(String rawText) {
    final cleaned = rawText.startsWith('\uFEFF')
        ? rawText.substring(1).trim()
        : rawText.trim();
    if (cleaned.isEmpty) throw const FormatException('Nội dung nhập trống');
    if (utf8.encode(cleaned).length > maxImportBytes) {
      throw const FormatException('Tệp nhập vượt quá giới hạn 2 MB');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(cleaned);
    } on FormatException {
      throw const FormatException('Không phải tệp quy tắc mục lục JSON hợp lệ');
    }
    final List<Object?> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map && decoded['rules'] is List) {
      items = decoded['rules'] as List;
    } else if (decoded is Map && decoded.containsKey('rule')) {
      items = [decoded];
    } else {
      throw const FormatException(
        'Cấu trúc JSON quy tắc mục lục TXT không nhận diện được',
      );
    }
    final rules = <TxtTocRule>[];
    final ids = <String>{};
    var skipped = 0;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < items.length; i++) {
      try {
        var rule = TxtTocRule.fromJson(
          items[i],
          fallbackId: 'toc-import-${stamp + i}',
        ).copyWith(builtIn: false);
        if (!ids.add(rule.id)) {
          final unique = '${rule.id}-${stamp + i}';
          ids.add(unique);
          rule = rule.copyWith(id: unique);
        }
        rules.add(rule);
      } catch (_) {
        skipped++;
      }
    }
    if (rules.isEmpty)
      throw const FormatException('Không tìm thấy quy tắc mục lục TXT hợp lệ');
    return (rules: rules, skipped: skipped);
  }

  static String encodeLegadoJson(List<TxtTocRule> rules) {
    final list = [
      for (var i = 0; i < rules.length; i++)
        rules[i].toLegadoJson(orderIndex: i),
    ];
    return const JsonEncoder.withIndent('  ').convert(list);
  }
}
