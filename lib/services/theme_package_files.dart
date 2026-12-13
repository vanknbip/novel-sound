import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'app_theme_style.dart';
import 'legado_theme_importer.dart';
import 'platform_channel.dart';
import 'theme_font_registry.dart';
import 'theme_package.dart';

class ThemeImportOutcome {
  const ThemeImportOutcome({
    required this.package,
    this.sourceFormat = 'fqapp-theme',
    this.ignoredCategories = const [],
  });

  final ThemePackage package;
  final String sourceFormat;
  final List<String> ignoredCategories;
}

/// Portable theme files and private background images. Saving a returned theme
/// in the library remains the caller's responsibility.
class ThemePackageFiles {
  ThemePackageFiles({Future<Directory> Function()? supportDirectory})
    : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  static const maxImageBytes = 10 * 1024 * 1024;
  static const maxImagePixels = 32 * 1000 * 1000;
  static const maxImageEdge = 1440;
  static const maxPackageBytes = 32 * 1024 * 1024;
  static const _reader = AppMethodChannel('fqapp/reader');
  static const _files = AppMethodChannel('fqapp/library_backup');
  static const _backgroundKeys = ['dayBackground', 'nightBackground'];
  static final _ownedName = RegExp(
    r'^theme-(?:font-)?[0-9a-f]{32}\.(?:png|ttf)$',
  );
  final Future<Directory> Function() _supportDirectory;

  /// Picks an arbitrary image through the platform picker, normalizes it to a
  /// safe PNG, and stores it in the app-owned theme directory.
  Future<String?> pickImageAsset() async {
    final selected = await _reader.invokeMapMethod<String, dynamic>(
      'pickImage',
      {'maxBytes': maxImageBytes},
    );
    if (selected == null) return null;
    final raw = selected['bytes'];
    Uint8List bytes;
    if (raw is Uint8List) {
      bytes = raw;
    } else if (raw is List<int>) {
      _checkImageLength(raw.length);
      bytes = Uint8List.fromList(raw);
    } else {
      final path = selected['path'];
      if (path is! String || path.isEmpty) {
        throw const FormatException(
          'Không thể đọc ảnh đã chọn, vui lòng chọn lại',
        );
      }
      bytes = await _readImage(File(path));
    }
    final normalized = await normalizeImage(bytes);
    return _writeImage(normalized);
  }

  /// Picks a `.ttf` / `.otf` font file, validates its binary header and size,
  /// stores it in the app-owned directory, and registers it with [FontLoader].
  Future<({String path, String family})?> pickFontAsset() async {
    final bytes = await _files.invokeMethod<Uint8List>('openBackup', {
      'maxBytes': ThemeFontRegistry.maxFontBytes,
    });
    if (bytes == null) return null;
    if (!ThemeFontRegistry.isValidFontBytes(bytes)) {
      throw const FormatException(
        'Không hỗ trợ tệp phông chữ này, vui lòng chọn phông TTF hoặc OTF hợp lệ',
      );
    }
    final id = _randomId();
    final path = await _writeFont(bytes, id: id);
    final family = 'theme-font-${id.substring(0, 12)}';
    await ThemeFontRegistry.ensureLoaded(family: family, path: path);
    return (path: path, family: family);
  }

  /// Cancellation returns null. Platform picker errors reach the UI unchanged.
  Future<ThemeBackgroundSpec?> pickBackground(
    ThemeBackgroundSpec previous,
  ) async {
    final path = await pickImageAsset();
    if (path == null) return null;
    return ThemeBackgroundSpec(
      path: path,
      blur: previous.blur,
      dim: previous.dim,
    );
  }

  Future<bool> exportPackage(ThemePackage package) async {
    final bytes = await encodePackage(package);
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return await _files.invokeMethod<bool>('saveBackup', {
          'name': 'fqapp-theme-$stamp.json',
          'bytes': bytes,
        }) ??
        false;
  }

  Future<bool> exportLegadoZip(ThemePackage package) async {
    final bytes = await encodeLegadoZip(package);
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return await _files.invokeMethod<bool>('saveBackup', {
          'name': 'legado-theme-$stamp.zip',
          'bytes': bytes,
        }) ??
        false;
  }

  Future<Uint8List> encodeLegadoZip(ThemePackage package) async {
    final presentation = package.presentation(Brightness.light);
    Future<Uint8List?> readOwnedPng(String? path, String label) async {
      if (path == null || path.isEmpty) return null;
      final file = await _ownedFile(path);
      if (file == null) {
        throw FormatException(
          '$label không còn khả dụng, vui lòng chọn lại rồi xuất',
        );
      }
      return normalizeImage(await _readImage(file));
    }

    final dayBytes = await readOwnedPng(
      presentation.dayBackground.path,
      'Ảnh nền ban ngày của chủ đề giao diện',
    );
    final nightBytes = await readOwnedPng(
      presentation.nightBackground.path,
      'Ảnh nền ban đêm của chủ đề giao diện',
    );
    final defaultCoverBytes = await readOwnedPng(
      presentation.covers.defaultCoverPath,
      'Ảnh bìa mặc định',
    );
    final coverAlbumBytes = <Uint8List>[];
    for (final albumPath in presentation.covers.albumPaths) {
      final bytes = await readOwnedPng(albumPath, 'Ảnh bộ sưu tập bìa');
      if (bytes != null) coverAlbumBytes.add(bytes);
    }
    final containerBgBytes = <String, Uint8List>{};
    for (final slot in ThemeContainersSpec.slots) {
      final bytes = await readOwnedPng(
        presentation.containers.forSlot(slot).path,
        'Ảnh nền khung chứa',
      );
      if (bytes != null) containerBgBytes[slot] = bytes;
    }
    final navIconBytes = <String, Uint8List>{};
    for (final entry in presentation.navigation.customIcons.entries) {
      final bytes = await readOwnedPng(
        entry.value,
        'Biểu tượng điều hướng tùy chỉnh',
      );
      if (bytes != null) navIconBytes[entry.key] = bytes;
    }
    Uint8List? fontBytes;
    final fontPath = presentation.typography.customFontPath;
    if (fontPath != null && fontPath.isNotEmpty) {
      final file = await _ownedFile(fontPath);
      if (file == null) {
        throw const FormatException(
          'Tệp phông chữ tùy chỉnh của chủ đề giao diện đã không khả dụng, vui lòng chọn lại rồi xuất',
        );
      }
      final rawFont = await file.readAsBytes();
      if (!ThemeFontRegistry.isValidFontBytes(rawFont)) {
        throw const FormatException(
          'Tệp phông chữ tùy chỉnh của chủ đề giao diện không hợp lệ',
        );
      }
      fontBytes = rawFont;
    }
    final bytes = LegadoThemeImporter.encodePortableZip(
      package,
      dayBackgroundBytes: dayBytes,
      nightBackgroundBytes: nightBytes,
      defaultCoverBytes: defaultCoverBytes,
      coverAlbumBytes: coverAlbumBytes,
      containerBackgroundBytes: containerBgBytes,
      navIconBytes: navIconBytes,
      fontBytes: fontBytes,
    );
    _checkPackageLength(bytes.length);
    return bytes;
  }

  Future<ThemePackage?> importPackage() async =>
      (await importPackageWithReport())?.package;

  Future<ThemeImportOutcome?> importPackageWithReport({
    AppThemeStyle fallbackBaseStyle = AppThemeStyle.classic,
  }) async {
    final bytes = await _files.invokeMethod<Uint8List>('openBackup', {
      'maxBytes': maxPackageBytes,
    });
    return bytes == null
        ? null
        : decodePackageWithReport(bytes, fallbackBaseStyle: fallbackBaseStyle);
  }

  /// Replaces only understood local path fields with embedded image/font data.
  /// Unknown extension JSON survives without being interpreted as a resource.
  Future<Uint8List> encodePackage(ThemePackage package) async {
    final json = _jsonObject(package.toJson());
    _validatePackage(json);
    final presentation = _presentation(json);
    if (presentation != null) {
      for (final key in _backgroundKeys) {
        final background = presentation[key];
        if (background is! Map<String, dynamic>) continue;
        final path = background.remove('path');
        background.remove('image');
        final encoded = await _encodeEmbeddedImage(
          path,
          'Ảnh nền chủ đề giao diện',
        );
        if (encoded != null) background['image'] = encoded;
      }

      final covers = presentation['covers'];
      if (covers is Map<String, dynamic>) {
        final defaultPath = covers.remove('defaultCoverPath');
        covers.remove('defaultCoverImage');
        final encodedDefault = await _encodeEmbeddedImage(
          defaultPath,
          'Ảnh bìa mặc định',
        );
        if (encodedDefault != null) {
          covers['defaultCoverImage'] = encodedDefault;
        }
        final rawAlbums = covers.remove('albumPaths');
        covers.remove('albumImages');
        if (rawAlbums != null) {
          if (rawAlbums is! List ||
              rawAlbums.length > ThemeCoverSpec.maxAlbumImages) {
            throw const FormatException(
              'Cài đặt bộ sưu tập bìa không hợp lệ hoặc vượt quá số lượng tối đa',
            );
          }
          final encodedAlbums = <Map<String, dynamic>>[];
          for (final item in rawAlbums) {
            final encoded = await _encodeEmbeddedImage(
              item,
              'Ảnh bộ sưu tập bìa',
            );
            if (encoded != null) encodedAlbums.add(encoded);
          }
          if (encodedAlbums.isNotEmpty) covers['albumImages'] = encodedAlbums;
        }
      }

      final containers = presentation['containers'];
      if (containers is Map<String, dynamic>) {
        for (final slot in ThemeContainersSpec.slots) {
          final slotMap = containers[slot];
          if (slotMap is! Map<String, dynamic>) continue;
          final path = slotMap.remove('path');
          slotMap.remove('image');
          final encoded = await _encodeEmbeddedImage(
            path,
            'Ảnh nền khung chứa',
          );
          if (encoded != null) slotMap['image'] = encoded;
        }
      }

      final navigation = presentation['navigation'];
      if (navigation is Map<String, dynamic>) {
        final rawIcons = navigation.remove('customIcons');
        navigation.remove('customIconImages');
        if (rawIcons != null) {
          if (rawIcons is! Map) {
            throw const FormatException(
              'Cài đặt biểu tượng điều hướng tùy chỉnh không hợp lệ',
            );
          }
          final encodedIcons = <String, Map<String, dynamic>>{};
          for (final slot in ThemeNavigationSpec.iconSlots) {
            final encoded = await _encodeEmbeddedImage(
              rawIcons[slot],
              'Biểu tượng điều hướng tùy chỉnh',
            );
            if (encoded != null) encodedIcons[slot] = encoded;
          }
          if (encodedIcons.isNotEmpty) {
            navigation['customIconImages'] = encodedIcons;
          }
        }
      }

      final typography = presentation['typography'];
      if (typography is Map<String, dynamic>) {
        final fontPath = typography.remove('customFontPath');
        typography.remove('customFontFamily');
        typography.remove('customFont');
        if (fontPath != null && fontPath != '') {
          if (fontPath is! String) {
            throw const FormatException(
              'Đường dẫn phông chữ tùy chỉnh của chủ đề giao diện không hợp lệ, vui lòng chọn lại',
            );
          }
          final fontBytes = await _readOwnedFont(fontPath);
          typography['customFont'] = {
            'encoding': 'base64',
            'mediaType': _fontMediaType(fontBytes),
            'data': base64Encode(fontBytes),
          };
        }
      }
    }
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({'format': 'fqapp-theme', 'version': 1, 'package': json}),
      ),
    );
    _checkPackageLength(bytes.length);
    return bytes;
  }

  /// Fully validates and normalizes all embedded images and fonts before
  /// writing any files. Imported path strings are discarded, never opened on
  /// this device.
  Future<ThemePackage> decodePackage(Uint8List bytes) async =>
      (await decodePackageWithReport(bytes)).package;

  Future<ThemeImportOutcome> decodePackageWithReport(
    Uint8List bytes, {
    AppThemeStyle fallbackBaseStyle = AppThemeStyle.classic,
  }) async {
    _checkPackageLength(bytes.length);
    if (LegadoThemeImporter.looksLikeZip(bytes)) {
      return _decodeLegadoZip(bytes, fallbackBaseStyle: fallbackBaseStyle);
    }
    late Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const FormatException(
        'Tệp chủ đề giao diện không phải JSON hợp lệ hoặc gói chủ đề ZIP',
      );
    }
    final standalone = LegadoThemeImporter.tryParseStandaloneJson(
      decoded,
      fallbackBaseStyle: fallbackBaseStyle,
    );
    if (standalone != null) {
      final extensions = standalone.presentation.mergeExtensions({
        'legado_import': standalone.metadataExtension,
        if (!standalone.metadata.isEmpty)
          'metadata': standalone.metadata.toJson(),
        if (standalone.seed != null) 'seed': standalone.seed!.toJson(),
      });
      return ThemeImportOutcome(
        package: ThemePackage(
          id: 'custom.${_randomId()}',
          name: _formatImportedName(standalone.name),
          baseStyle: standalone.baseStyle,
          light: standalone.light,
          dark: standalone.dark,
          radius: standalone.radius,
          extensions: extensions,
        ),
        sourceFormat: standalone.sourceFormat,
        ignoredCategories: standalone.ignoredCategories,
      );
    }
    final envelope = _jsonObject(decoded);
    if (envelope['format'] != 'fqapp-theme' || envelope['version'] != 1) {
      throw const FormatException(
        'Không hỗ trợ định dạng hoặc phiên bản tệp chủ đề giao diện này',
      );
    }
    final json = _jsonObject(envelope['package']);
    _validatePackage(json);
    final presentation = _presentation(json);
    final normalized = <String, Uint8List>{};
    Uint8List? normalizedDefaultCover;
    final normalizedAlbums = <Uint8List>[];
    final normalizedContainers = <String, Uint8List>{};
    final normalizedNavIcons = <String, Uint8List>{};
    Uint8List? validatedFont;
    if (presentation != null) {
      for (final key in _backgroundKeys) {
        final background = presentation[key];
        if (background is! Map<String, dynamic>) continue;
        background.remove('path');
        final image = background.remove('image');
        if (image == null) continue;
        normalized[key] = await _decodeEmbeddedImage(
          image,
          'Ảnh nền nhúng trong chủ đề giao diện',
        );
      }

      final covers = presentation['covers'];
      if (covers is Map<String, dynamic>) {
        covers.remove('defaultCoverPath');
        covers.remove('albumPaths');
        final defaultImage = covers.remove('defaultCoverImage');
        if (defaultImage != null) {
          normalizedDefaultCover = await _decodeEmbeddedImage(
            defaultImage,
            'Ảnh bìa mặc định nhúng trong chủ đề giao diện',
          );
        }
        final albumImages = covers.remove('albumImages');
        if (albumImages != null) {
          if (albumImages is! List ||
              albumImages.length > ThemeCoverSpec.maxAlbumImages) {
            throw const FormatException(
              'Định dạng bộ sưu tập bìa nhúng trong chủ đề giao diện không hợp lệ hoặc vượt giới hạn số lượng',
            );
          }
          for (final item in albumImages) {
            normalizedAlbums.add(
              await _decodeEmbeddedImage(
                item,
                'Ảnh bộ sưu tập bìa nhúng trong chủ đề giao diện',
              ),
            );
          }
        }
      }

      final containers = presentation['containers'];
      if (containers is Map<String, dynamic>) {
        for (final slot in ThemeContainersSpec.slots) {
          final slotMap = containers[slot];
          if (slotMap is! Map<String, dynamic>) continue;
          slotMap.remove('path');
          final image = slotMap.remove('image');
          if (image == null) continue;
          normalizedContainers[slot] = await _decodeEmbeddedImage(
            image,
            'Ảnh nền vùng chứa nhúng trong chủ đề giao diện',
          );
        }
      }

      final navigation = presentation['navigation'];
      if (navigation is Map<String, dynamic>) {
        navigation.remove('customIcons');
        final iconImages = navigation.remove('customIconImages');
        if (iconImages != null) {
          if (iconImages is! Map) {
            throw const FormatException(
              'Định dạng biểu tượng điều hướng nhúng trong chủ đề giao diện không hợp lệ',
            );
          }
          for (final entry in iconImages.entries) {
            final slot = entry.key;
            if (slot is! String ||
                !ThemeNavigationSpec.iconSlots.contains(slot)) {
              continue;
            }
            if (entry.value == null) continue;
            normalizedNavIcons[slot] = await _decodeEmbeddedImage(
              entry.value,
              'Biểu tượng điều hướng nhúng trong chủ đề giao diện',
            );
          }
        }
      }

      final typography = presentation['typography'];
      if (typography is Map<String, dynamic>) {
        typography.remove('customFontPath');
        typography.remove('customFontFamily');
        final embeddedFont = typography.remove('customFont');
        if (embeddedFont != null) {
          validatedFont = _decodeEmbeddedFont(embeddedFont);
        }
      }
    }
    json['id'] = 'custom.${_randomId()}';
    json['name'] = _formatImportedName(json['name'] as String);
    final created = <String>[];
    try {
      for (final entry in normalized.entries) {
        final path = await _writeImage(entry.value);
        created.add(path);
        (presentation![entry.key] as Map<String, dynamic>)['path'] = path;
      }
      if (normalizedDefaultCover != null) {
        final path = await _writeImage(normalizedDefaultCover);
        created.add(path);
        (presentation!['covers'] as Map<String, dynamic>)['defaultCoverPath'] =
            path;
      }
      if (normalizedAlbums.isNotEmpty) {
        final albumPaths = <String>[];
        for (final albumBytes in normalizedAlbums) {
          final path = await _writeImage(albumBytes);
          created.add(path);
          albumPaths.add(path);
        }
        (presentation!['covers'] as Map<String, dynamic>)['albumPaths'] =
            albumPaths;
      }
      if (normalizedContainers.isNotEmpty) {
        final containers = presentation!['containers'] as Map<String, dynamic>;
        for (final entry in normalizedContainers.entries) {
          final path = await _writeImage(entry.value);
          created.add(path);
          (containers[entry.key] as Map<String, dynamic>)['path'] = path;
        }
      }
      if (normalizedNavIcons.isNotEmpty) {
        final navIcons = <String, String>{};
        for (final entry in normalizedNavIcons.entries) {
          final path = await _writeImage(entry.value);
          created.add(path);
          navIcons[entry.key] = path;
        }
        (presentation!['navigation'] as Map<String, dynamic>)['customIcons'] =
            navIcons;
      }
      if (validatedFont != null) {
        final fontId = _randomId();
        final fontPath = await _writeFont(validatedFont, id: fontId);
        created.add(fontPath);
        final fontFamily = 'theme-font-${fontId.substring(0, 12)}';
        await ThemeFontRegistry.ensureLoaded(
          family: fontFamily,
          path: fontPath,
        );
        final typography = presentation!['typography'] as Map<String, dynamic>;
        typography['customFontPath'] = fontPath;
        typography['customFontFamily'] = fontFamily;
      }
      return ThemeImportOutcome(package: ThemePackage.fromJson(json)!);
    } catch (_) {
      await discardDraftBackgrounds(created, retainedPackages: const []);
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> _encodeEmbeddedImage(
    Object? rawPath,
    String label,
  ) async {
    if (rawPath == null || rawPath == '') return null;
    if (rawPath is! String) {
      throw FormatException('Đường dẫn $label không hợp lệ, vui lòng chọn lại');
    }
    final file = await _ownedFile(rawPath);
    if (file == null) {
      throw FormatException(
        '$label không còn khả dụng, vui lòng chọn lại rồi xuất',
      );
    }
    final bytes = await normalizeImage(await _readImage(file));
    return {
      'encoding': 'base64',
      'mediaType': 'image/png',
      'data': base64Encode(bytes),
    };
  }

  Future<Uint8List> _decodeEmbeddedImage(Object? image, String label) async {
    if (image is! Map ||
        image['encoding'] != 'base64' ||
        !const [
          'image/png',
          'image/jpeg',
          'image/webp',
          'image/gif',
          'image/bmp',
        ].contains(image['mediaType']) ||
        image['data'] is! String) {
      throw FormatException('Định dạng $label không hợp lệ');
    }
    final data = image['data'] as String;
    if (data.length > ((maxImageBytes + 2) ~/ 3) * 4) {
      throw FormatException('$label vượt quá 10 MB, vui lòng nén rồi thử lại');
    }
    late Uint8List imageBytes;
    try {
      imageBytes = base64Decode(data);
    } on FormatException {
      throw FormatException('Dữ liệu $label bị hỏng');
    }
    return normalizeImage(imageBytes);
  }

  Future<Uint8List> _readOwnedFont(String path) async {
    final file = await _ownedFile(path);
    if (file == null) {
      throw const FormatException(
        'Tệp phông chữ tùy chỉnh của chủ đề giao diện đã không khả dụng, vui lòng chọn lại rồi xuất',
      );
    }
    try {
      final length = await file.length();
      if (length <= 0 || length > ThemeFontRegistry.maxFontBytes) {
        throw const FormatException(
          'Tệp phông chữ tùy chỉnh của chủ đề giao diện rỗng hoặc vượt quá 12 MB',
        );
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (bytes.length + chunk.length > ThemeFontRegistry.maxFontBytes) {
          throw const FormatException(
            'Tệp phông chữ tùy chỉnh của chủ đề giao diện vượt quá 12 MB',
          );
        }
        bytes.add(chunk);
      }
      final rawFont = bytes.takeBytes();
      if (!ThemeFontRegistry.isValidFontBytes(rawFont)) {
        throw const FormatException(
          'Tệp phông chữ tùy chỉnh của chủ đề giao diện không hợp lệ',
        );
      }
      return rawFont;
    } on FileSystemException {
      throw const FormatException(
        'Không thể đọc tệp phông chữ tùy chỉnh của chủ đề giao diện, vui lòng chọn lại',
      );
    }
  }

  static Uint8List _decodeEmbeddedFont(Object? font) {
    if (font is! Map ||
        font['encoding'] != 'base64' ||
        !const [
          'font/ttf',
          'font/otf',
          'font/collection',
          'application/octet-stream',
        ].contains(font['mediaType']) ||
        font['data'] is! String) {
      throw const FormatException(
        'Định dạng phông chữ nhúng trong chủ đề giao diện không hợp lệ',
      );
    }
    final data = font['data'] as String;
    if (data.length > ((ThemeFontRegistry.maxFontBytes + 2) ~/ 3) * 4) {
      throw const FormatException(
        'Phông chữ nhúng trong chủ đề giao diện vượt quá 12 MB',
      );
    }
    late Uint8List fontBytes;
    try {
      fontBytes = base64Decode(data);
    } on FormatException {
      throw const FormatException(
        'Dữ liệu phông chữ nhúng trong chủ đề giao diện bị hỏng',
      );
    }
    if (!ThemeFontRegistry.isValidFontBytes(fontBytes)) {
      throw const FormatException(
        'Tệp phông chữ nhúng trong chủ đề giao diện không hợp lệ',
      );
    }
    return fontBytes;
  }

  static String _fontMediaType(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x4F &&
        bytes[1] == 0x54 &&
        bytes[2] == 0x54 &&
        bytes[3] == 0x4F) {
      return 'font/otf';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x74 &&
        bytes[1] == 0x74 &&
        bytes[2] == 0x63 &&
        bytes[3] == 0x66) {
      return 'font/collection';
    }
    return 'font/ttf';
  }

  Future<ThemeImportOutcome> _decodeLegadoZip(
    Uint8List bytes, {
    required AppThemeStyle fallbackBaseStyle,
  }) async {
    final draft = LegadoThemeImporter.parseZip(
      bytes,
      fallbackBaseStyle: fallbackBaseStyle,
    );
    final normalizedDay = draft.dayBackgroundBytes != null
        ? await normalizeImage(draft.dayBackgroundBytes!)
        : null;
    final normalizedNight = draft.nightBackgroundBytes != null
        ? await normalizeImage(draft.nightBackgroundBytes!)
        : null;
    final normalizedDefaultCover = draft.defaultCoverBytes != null
        ? await normalizeImage(draft.defaultCoverBytes!)
        : null;
    final normalizedAlbums = <Uint8List>[];
    for (final albumBytes in draft.coverAlbumBytes) {
      normalizedAlbums.add(await normalizeImage(albumBytes));
    }
    final normalizedContainers = <String, Uint8List>{};
    for (final entry in draft.containerBackgroundBytes.entries) {
      normalizedContainers[entry.key] = await normalizeImage(entry.value);
    }
    final normalizedNavIcons = <String, Uint8List>{};
    for (final entry in draft.navIconBytes.entries) {
      normalizedNavIcons[entry.key] = await normalizeImage(entry.value);
    }
    Uint8List? validatedFont;
    if (draft.fontBytes != null) {
      if (!ThemeFontRegistry.isValidFontBytes(draft.fontBytes!)) {
        throw const FormatException(
          'Tệp phông chữ trong gói nén chủ đề giao diện không hợp lệ hoặc vượt quá 12 MB',
        );
      }
      validatedFont = draft.fontBytes;
    }

    final created = <String>[];
    try {
      String? dayPath;
      String? nightPath;
      if (normalizedDay != null) {
        dayPath = await _writeImage(normalizedDay);
        created.add(dayPath);
      }
      if (normalizedNight != null) {
        nightPath = await _writeImage(normalizedNight);
        created.add(nightPath);
      }
      String? defaultCoverPath;
      if (normalizedDefaultCover != null) {
        defaultCoverPath = await _writeImage(normalizedDefaultCover);
        created.add(defaultCoverPath);
      }
      final albumPaths = <String>[];
      for (final albumBytes in normalizedAlbums) {
        final path = await _writeImage(albumBytes);
        created.add(path);
        albumPaths.add(path);
      }
      var containers = draft.presentation.containers;
      for (final entry in normalizedContainers.entries) {
        final path = await _writeImage(entry.value);
        created.add(path);
        containers = containers.withSlot(
          entry.key,
          containers.forSlot(entry.key).copyWith(path: path),
        );
      }
      final navIcons = <String, String>{};
      for (final entry in normalizedNavIcons.entries) {
        final path = await _writeImage(entry.value);
        created.add(path);
        navIcons[entry.key] = path;
      }
      String? fontPath;
      String? fontFamily;
      if (validatedFont != null) {
        final fontId = _randomId();
        fontPath = await _writeFont(validatedFont, id: fontId);
        created.add(fontPath);
        fontFamily = 'theme-font-${fontId.substring(0, 12)}';
        await ThemeFontRegistry.ensureLoaded(
          family: fontFamily,
          path: fontPath,
        );
      }
      final presentation = draft.presentation.copyWith(
        dayBackground: ThemeBackgroundSpec(
          path: dayPath,
          blur: draft.presentation.dayBackground.blur,
          dim: draft.presentation.dayBackground.dim,
        ),
        nightBackground: ThemeBackgroundSpec(
          path: nightPath,
          blur: draft.presentation.nightBackground.blur,
          dim: draft.presentation.nightBackground.dim,
        ),
        covers: draft.presentation.covers.copyWith(
          defaultCoverPath: defaultCoverPath,
          albumPaths: albumPaths,
        ),
        containers: containers,
        navigation: draft.presentation.navigation.copyWith(
          customIcons: navIcons,
        ),
        typography: draft.presentation.typography.copyWith(
          customFontPath: fontPath,
          customFontFamily: fontFamily,
        ),
      );
      final extensions = presentation.mergeExtensions({
        'legado_import': draft.metadataExtension,
        if (!draft.metadata.isEmpty) 'metadata': draft.metadata.toJson(),
        if (draft.seed != null) 'seed': draft.seed!.toJson(),
      });
      final package = ThemePackage(
        id: 'custom.${_randomId()}',
        name: _formatImportedName(draft.name),
        baseStyle: draft.baseStyle,
        light: draft.light,
        dark: draft.dark,
        radius: draft.radius,
        extensions: extensions,
      );
      return ThemeImportOutcome(
        package: package,
        sourceFormat: draft.sourceFormat,
        ignoredCategories: draft.ignoredCategories,
      );
    } catch (_) {
      await discardDraftBackgrounds(created, retainedPackages: const []);
      rethrow;
    }
  }

  static String _formatImportedName(String raw) {
    // The model's limit is UTF-16 length; take whole graphemes within it.
    var name = '';
    for (final grapheme in raw.trim().characters) {
      if (name.length + grapheme.length > 37) break;
      name += grapheme;
    }
    return '$name (bản sao)'.trim();
  }

  /// Deletes only files created by this service, and only when none of the
  /// supplied saved/draft packages still references them. Call after a library
  /// save/delete succeeds, or on editor cancellation, with current references.
  Future<void> discardDraftBackgrounds(
    Iterable<String?> paths, {
    required Iterable<ThemePackage> retainedPackages,
  }) async {
    final retained = <String>{};
    for (final package in retainedPackages) {
      for (final path in package.presentation(Brightness.light).allAssetPaths) {
        final file = await _ownedFile(path);
        if (file != null) retained.add(file.path);
      }
    }
    for (final path in paths.toSet()) {
      if (path == null || path.isEmpty) continue;
      final file = await _ownedFile(path);
      if (file != null && !retained.contains(file.path)) await file.delete();
    }
  }

  /// CPU-heavy raster decoding and re-encoding runs away from the UI isolate.
  static Future<Uint8List> normalizeImage(Uint8List bytes) async {
    _checkImageLength(bytes.length);
    return compute(_normalizeThemeBackground, bytes);
  }

  Future<Directory> _directory() async {
    final support = await _supportDirectory();
    return Directory(
      '${support.path}${Platform.pathSeparator}theme-backgrounds',
    ).create(recursive: true);
  }

  Future<String> _writeFont(Uint8List bytes, {required String id}) async {
    File? created;
    try {
      final root = await _directory();
      final file = File(
        '${root.path}${Platform.pathSeparator}theme-font-$id.ttf',
      );
      await file.create(exclusive: true);
      created = file;
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } on FileSystemException {
      if (created != null && await created.exists()) await created.delete();
      throw const FormatException(
        'Không thể lưu tệp phông chữ chủ đề giao diện, vui lòng kiểm tra dung lượng lưu trữ khả dụng',
      );
    }
  }

  Future<String> _writeImage(Uint8List bytes) async {
    File? created;
    try {
      final root = await _directory();
      final file = File(
        '${root.path}${Platform.pathSeparator}theme-${_randomId()}.png',
      );
      await file.create(exclusive: true);
      created = file;
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } on FileSystemException {
      if (created != null && await created.exists()) await created.delete();
      throw const FormatException(
        'Không thể lưu ảnh nền chủ đề giao diện, vui lòng kiểm tra dung lượng lưu trữ khả dụng',
      );
    }
  }

  Future<File?> _ownedFile(String path) async {
    try {
      final root = await _directory();
      final file = File(path);
      if (!_ownedName.hasMatch(file.uri.pathSegments.last)) return null;
      final resolvedRoot = await root.resolveSymbolicLinks();
      final resolved = File(await file.resolveSymbolicLinks());
      if (resolved.parent.path != resolvedRoot) return null;
      return resolved;
    } on FileSystemException {
      return null;
    }
  }

  static Future<Uint8List> _readImage(File file) async {
    try {
      _checkImageLength(await file.length());
      // The stream cap also covers a file growing after its size was checked.
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        _checkImageLength(bytes.length + chunk.length);
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } on FileSystemException {
      throw const FormatException(
        'Không thể đọc ảnh nền chủ đề giao diện, vui lòng chọn lại',
      );
    }
  }

  static void _checkImageLength(int length) {
    if (length <= 0 || length > maxImageBytes) {
      throw const FormatException(
        'Ảnh nền trống hoặc vượt quá 10 MB, vui lòng chọn ảnh nhỏ hơn',
      );
    }
  }

  static void _checkPackageLength(int length) {
    if (length <= 0 || length > maxPackageBytes) {
      throw const FormatException(
        'Tệp chủ đề giao diện rỗng hoặc vượt quá 32 MB, vui lòng dùng ảnh hoặc phông chữ nhỏ hơn',
      );
    }
  }

  static String _randomId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}

Map<String, dynamic> _jsonObject(Object? raw) {
  final copied = _copyJson(raw, 0);
  if (copied is! Map<String, dynamic>) {
    throw const FormatException(
      'Tệp chủ đề giao diện thiếu đối tượng dữ liệu hợp lệ',
    );
  }
  return copied;
}

Object? _copyJson(Object? raw, int depth) {
  if (depth > 40)
    throw const FormatException('Dữ liệu chủ đề giao diện lồng quá sâu');
  if (raw == null || raw is bool || raw is String) return raw;
  if (raw is num && raw.isFinite) return raw;
  if (raw is List) {
    return [for (final value in raw) _copyJson(value, depth + 1)];
  }
  if (raw is Map && raw.keys.every((key) => key is String)) {
    return <String, dynamic>{
      for (final entry in raw.entries)
        entry.key as String: _copyJson(entry.value, depth + 1),
    };
  }
  throw const FormatException(
    'Dữ liệu chủ đề giao diện chứa giá trị không được hỗ trợ',
  );
}

Map<String, dynamic>? _presentation(Map<String, dynamic> json) {
  final extensions = json['extensions'];
  if (extensions is! Map<String, dynamic>) return null;
  final presentation = extensions['presentation'];
  return presentation is Map<String, dynamic> ? presentation : null;
}

void _validatePackage(Map<String, dynamic> json) {
  if (ThemePackage.fromJson(json) == null ||
      (json.containsKey('extensions') &&
          json['extensions'] is! Map<String, dynamic>)) {
    throw const FormatException(
      'Tên, màu sắc, bo góc hoặc phiên bản chủ đề giao diện không hợp lệ',
    );
  }
  final extensions = json['extensions'];
  if (extensions is! Map<String, dynamic> ||
      !extensions.containsKey('presentation')) {
    return;
  }
  final presentation = _presentation(json);
  if (presentation == null) {
    throw const FormatException(
      'Định dạng cài đặt giao diện chủ đề không hợp lệ',
    );
  }
  for (final key in ThemePackageFiles._backgroundKeys) {
    if (!presentation.containsKey(key)) continue;
    final background = presentation[key];
    if (background is! Map<String, dynamic> ||
        !_range(background, 'blur', 0, 24) ||
        !_range(background, 'dim', 0, .85)) {
      throw const FormatException(
        'Cài đặt làm mờ nền hoặc lớp phủ chủ đề giao diện không hợp lệ',
      );
    }
  }
  if (presentation.containsKey('dock')) {
    final dock = presentation['dock'];
    if (dock is! Map<String, dynamic> ||
        (dock.containsKey('floating') && dock['floating'] is! bool) ||
        !_range(dock, 'opacity', .25, 1) ||
        !_range(dock, 'bottomInset', 0, 40) ||
        (dock.containsKey('position') &&
            !const ['left', 'center', 'right'].contains(dock['position']))) {
      throw const FormatException(
        'Cài đặt vị trí hoặc độ trong suốt thanh dưới của chủ đề giao diện không hợp lệ',
      );
    }
  }
  if (presentation.containsKey('navigation')) {
    final navigation = presentation['navigation'];
    if (navigation is! Map<String, dynamic> ||
        !_stringValue(navigation, 'iconSet') ||
        !_stringValue(navigation, 'launcherIcon')) {
      throw const FormatException(
        'Cài đặt biểu tượng điều hướng chủ đề giao diện không hợp lệ',
      );
    }
  }
  if (presentation.containsKey('typography')) {
    final typography = presentation['typography'];
    if (typography is! Map<String, dynamic> ||
        !_stringValue(typography, 'fontFamily')) {
      throw const FormatException(
        'Cài đặt phông chữ chủ đề giao diện không hợp lệ',
      );
    }
  }
  if (presentation.containsKey('covers')) {
    final covers = presentation['covers'];
    if (covers is! Map<String, dynamic> ||
        !_stringValue(covers, 'shape') ||
        (covers.containsKey('overlay') && covers['overlay'] is! bool) ||
        (covers.containsKey('rotateAlbum') && covers['rotateAlbum'] is! bool)) {
      throw const FormatException(
        'Cài đặt kiểu bìa chủ đề giao diện không hợp lệ',
      );
    }
  }
  if (presentation.containsKey('containers')) {
    final containers = presentation['containers'];
    if (containers is! Map<String, dynamic>) {
      throw const FormatException(
        'Cài đặt nền vùng chứa chủ đề giao diện không hợp lệ',
      );
    }
    for (final slot in ThemeContainersSpec.slots) {
      if (!containers.containsKey(slot)) continue;
      final spec = containers[slot];
      if (spec is! Map<String, dynamic> ||
          !_range(spec, 'blur', 0, 24) ||
          !_range(spec, 'opacity', .25, 1) ||
          !_range(spec, 'glassBlur', 0, 24)) {
        throw const FormatException(
          'Cài đặt làm mờ hoặc độ trong suốt vùng chứa chủ đề giao diện không hợp lệ',
        );
      }
    }
  }
  if (presentation.containsKey('effects')) {
    final effects = presentation['effects'];
    if (effects is! Map<String, dynamic> ||
        !_stringValue(effects, 'mode') ||
        (effects.containsKey('gradient') && effects['gradient'] is! bool)) {
      throw const FormatException(
        'Cài đặt hiệu ứng nền chủ đề giao diện không hợp lệ',
      );
    }
  }
}

bool _stringValue(Map<String, dynamic> map, String key) =>
    !map.containsKey(key) || map[key] is String;

bool _range(Map<String, dynamic> map, String key, num min, num max) {
  if (!map.containsKey(key)) return true;
  final value = map[key];
  return value is num && value.isFinite && value >= min && value <= max;
}

Uint8List _normalizeThemeBackground(Uint8List bytes) {
  try {
    img.Decoder.defaultMaxPixels = ThemePackageFiles.maxImagePixels;
    // Limit input to raster formats also accepted by the platform picker.
    final decoders = <img.Decoder>[
      img.JpegDecoder(maxPixels: ThemePackageFiles.maxImagePixels),
      img.PngDecoder(maxPixels: ThemePackageFiles.maxImagePixels),
      img.WebPDecoder(),
      img.GifDecoder(),
      img.BmpDecoder(maxPixels: ThemePackageFiles.maxImagePixels),
    ];
    final decoder = decoders.where((d) => d.isValidFile(bytes)).firstOrNull;
    final info = decoder?.startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) {
      throw const FormatException(
        'Không hỗ trợ ảnh nền này, vui lòng chọn ảnh PNG, JPG hoặc WebP',
      );
    }
    if (info.width * info.height > ThemePackageFiles.maxImagePixels) {
      throw const FormatException(
        'Ảnh nền vượt quá 32 triệu pixel, vui lòng thu nhỏ rồi thử lại',
      );
    }
    final decoded = decoder!.decodeFrame(0);
    if (decoded == null)
      throw const FormatException('Ảnh nền bị hỏng hoặc không giải mã được');
    final oriented = img.bakeOrientation(decoded);
    final wide = oriented.width >= oriented.height;
    final normalized =
        oriented.width > ThemePackageFiles.maxImageEdge ||
            oriented.height > ThemePackageFiles.maxImageEdge
        ? img.copyResize(
            oriented,
            width: wide ? ThemePackageFiles.maxImageEdge : null,
            height: wide ? null : ThemePackageFiles.maxImageEdge,
          )
        : oriented;
    // Do not include source filenames, EXIF or textual metadata in exports.
    normalized.exif = img.ExifData();
    normalized.textData = null;
    normalized.iccProfile = null;
    final output = img.encodePng(normalized, singleFrame: true);
    ThemePackageFiles._checkImageLength(output.length);
    return output;
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException(
      'Ảnh nền bị hỏng, kích thước quá lớn hoặc không thể giải mã, vui lòng đổi ảnh khác',
    );
  }
}
