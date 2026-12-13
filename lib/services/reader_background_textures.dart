import 'package:flutter/foundation.dart';

/// Metadata for one bundled reader paper/background texture in
/// `assets/reader/backgrounds/`.
@immutable
class ReaderBackgroundTexture {
  const ReaderBackgroundTexture({
    required this.fileName,
    required this.label,
    this.isDark = false,
  });

  final String fileName;
  final String label;
  final bool isDark;

  String get assetPath => '${ReaderBackgroundTextures.assetPrefix}$fileName';
}

/// Registry and resolver for the built-in reader texture gallery.
class ReaderBackgroundTextures {
  const ReaderBackgroundTextures._();

  static const assetPrefix = 'assets/reader/backgrounds/';

  /// Legacy Legado `.png` names that were re-encoded as `.webp` in this repo.
  static const legacyAliases = <String, String>{
    '暖色渐变.png': '暖色渐变.webp',
    '竹影之韵.png': '竹影之韵.webp',
    '灰色雾霭.png': '灰色雾霭.webp',
    '秋山书意-日间.png': '秋山书意-日间.webp',
    '秋山书意-夜间.png': '秋山书意-夜间.webp',
  };

  static const all = <ReaderBackgroundTexture>[
    ReaderBackgroundTexture(fileName: '羊皮纸1.jpg', label: 'Giấy da 1'),
    ReaderBackgroundTexture(fileName: '羊皮纸2.jpg', label: 'Giấy da 2'),
    ReaderBackgroundTexture(fileName: '羊皮纸3.jpg', label: 'Giấy da 3'),
    ReaderBackgroundTexture(fileName: '羊皮纸4.jpg', label: 'Giấy da 4'),
    ReaderBackgroundTexture(fileName: '新羊皮纸.jpg', label: 'Giấy da mới'),
    ReaderBackgroundTexture(
      fileName: 'Xanh lá bảo vệ mắt.jpg',
      label: 'Xanh lá bảo vệ mắt',
    ),
    ReaderBackgroundTexture(
      fileName: 'Tranh sơn thủy.jpg',
      label: 'Tranh sơn thủy',
    ),
    ReaderBackgroundTexture(fileName: '竹影之韵.webp', label: 'Vẻ Đẹp Bóng Trúc'),
    ReaderBackgroundTexture(
      fileName: '秋山书意-日间.webp',
      label: 'Núi Thu Ban Ngày',
    ),
    ReaderBackgroundTexture(fileName: '暖色渐变.webp', label: 'Chuyển màu ấm'),
    ReaderBackgroundTexture(
      fileName: '清新时光.jpg',
      label: 'Khoảnh Khắc Tươi Mới',
    ),
    ReaderBackgroundTexture(
      fileName: 'Bãi biển buổi chiều.jpg',
      label: 'Bãi biển buổi chiều',
    ),
    ReaderBackgroundTexture(fileName: '明媚倾城.jpg', label: 'Khuynh thành rực rỡ'),
    ReaderBackgroundTexture(
      fileName: 'Bóng mực sơn thủy.jpg',
      label: 'Bóng mực sơn thủy',
    ),
    ReaderBackgroundTexture(fileName: '灰色雾霭.webp', label: 'Sương Xám'),
    ReaderBackgroundTexture(
      fileName: 'Qidian đọc sách.jpg',
      label: 'Vân giấy ấm sáng',
    ),
    ReaderBackgroundTexture(
      fileName: 'Canvas viền màu.jpg',
      label: 'Canvas viền màu',
    ),
    ReaderBackgroundTexture(
      fileName: '秋山书意-夜间.webp',
      label: 'Núi Thu Ban Đêm',
      isDark: true,
    ),
    ReaderBackgroundTexture(
      fileName: 'Đêm yên tĩnh.jpg',
      label: 'Đêm yên tĩnh',
      isDark: true,
    ),
    ReaderBackgroundTexture(
      fileName: '深宫魅影.jpg',
      label: 'Bóng Ma Thâm Cung',
      isDark: true,
    ),
  ];

  static final Map<String, ReaderBackgroundTexture> _byFileName = {
    for (final texture in all) texture.fileName: texture,
  };

  /// Resolves a stored `bgStr` value (bare filename, legacy `.png` alias, or
  /// full `assets/reader/backgrounds/...` path) to its texture metadata.
  static ReaderBackgroundTexture? find(String raw) {
    final trimmed = raw.trim().replaceAll('\\', '/');
    if (trimmed.isEmpty) return null;
    final stripped = trimmed.startsWith(assetPrefix)
        ? trimmed.substring(assetPrefix.length)
        : trimmed;
    final canonical = legacyAliases[stripped] ?? stripped;
    return _byFileName[canonical];
  }

  /// Resolves a stored `bgStr` value to a bundled Flutter asset path, or `null`
  /// if it does not match any bundled texture.
  static String? resolveAssetPath(String raw) => find(raw)?.assetPath;
}
