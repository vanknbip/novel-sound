import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../services/reader_characters.dart';
import '../../services/reader_device.dart';
import '../../services/reader_highlight_rules.dart';
import 'reader_rule_rendering.dart';

Future<void> showReaderCharacterSheet(
  BuildContext context, {
  required String bookName,
  required String bookAuthor,
  String? bookUrl,
  required Future<ReaderBackgroundImage?> Function() onPickImage,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _CharacterSheet(
    bookName: bookName,
    bookAuthor: bookAuthor,
    bookUrl: bookUrl,
    onPickImage: onPickImage,
  ),
);

Future<void> showReaderCharacterCard(
  BuildContext context, {
  required ReaderCharacter character,
  required Future<ReaderBackgroundImage?> Function() onPickImage,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) =>
      _CharacterCard(character: character, onPickImage: onPickImage),
);

class _CharacterSheet extends StatefulWidget {
  const _CharacterSheet({
    required this.bookName,
    required this.bookAuthor,
    this.bookUrl,
    required this.onPickImage,
  });
  final String bookName;
  final String bookAuthor;
  final String? bookUrl;
  final Future<ReaderBackgroundImage?> Function() onPickImage;
  @override
  State<_CharacterSheet> createState() => _CharacterSheetState();
}

class _CharacterSheetState extends State<_CharacterSheet> {
  final _store = ReaderCharacterStore.instance;
  String? _workKey;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = await _store.ensureProfile(
        bookName: widget.bookName,
        bookAuthor: widget.bookAuthor,
        latestBookUrl: widget.bookUrl,
      );
      if (mounted) setState(() => _workKey = profile.workKey);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  void _message(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _edit([ReaderCharacter? character]) async {
    if (_workKey == null) return;
    final result = await showModalBottomSheet<ReaderCharacter>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _CharacterEditor(
        character:
            character ??
            ReaderCharacter({
              'workKey': _workKey,
              'sortOrder': _store.characters(_workKey!).length,
            }),
        onPickImage: widget.onPickImage,
      ),
    );
    if (result != null) {
      try {
        await _store.putCharacter(result);
      } catch (error) {
        _message(error);
      }
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .9,
    child: _error != null
        ? Center(child: Text('Đọc hồ sơ nhân vật thất bại: $_error'))
        : _workKey == null
        ? const Center(child: CircularProgressIndicator())
        : ListenableBuilder(
            listenable: _store,
            builder: (context, _) {
              final profile = _store.profile(_workKey!);
              final characters = _store.characters(_workKey!);
              return DefaultTabController(
                length: 3,
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            'Nhân vật · ${profile?.bookName ?? widget.bookName}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Tạo nhân vật mới',
                          onPressed: () => _edit(),
                          icon: const Icon(Icons.person_add_outlined),
                        ),
                      ],
                    ),
                    const TabBar(
                      tabs: [
                        Tab(text: 'Nhân vật'),
                        Tab(text: 'Đánh dấu họ tên'),
                        Tab(text: 'Hồ sơ tác phẩm'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Tổng cộng ${characters.length} nhân vật',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: _import,
                                    child: const Text('Nhập'),
                                  ),
                                  TextButton(
                                    onPressed: _export,
                                    child: const Text('Xuất'),
                                  ),
                                ],
                              ),
                              if (characters.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text(
                                    'Thêm tên, biệt danh và giới thiệu nhân vật. Sau khi bật nhân vật, tên trong nội dung có thể được tô sáng theo cài đặt đánh dấu và mở chân dung nhân vật.',
                                  ),
                                ),
                              for (final character in characters)
                                Card(
                                  child: ListTile(
                                    leading: _portrait(
                                      character.config.text('avatarUri'),
                                      44,
                                    ),
                                    title: Text(character.name),
                                    subtitle: Text(
                                      character.displayIntro,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onTap: () => showReaderCharacterCard(
                                      context,
                                      character: character,
                                      onPickImage: widget.onPickImage,
                                    ),
                                    trailing: PopupMenuButton<String>(
                                      onSelected: (value) async {
                                        switch (value) {
                                          case 'edit':
                                            await _edit(character);
                                          case 'enabled':
                                            try {
                                              await _store.putCharacter(
                                                character.copyWith({
                                                  'enabled': !character.enabled,
                                                }),
                                              );
                                            } catch (error) {
                                              _message(error);
                                            }
                                          case 'delete':
                                            if (await _confirm(
                                              context,
                                              'Xóa nhân vật',
                                              'Xóa “${character.name}”?',
                                            )) {
                                              await _store.deleteCharacter(
                                                character,
                                              );
                                            }
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        const PopupMenuItem(
                                          value: 'edit',
                                          child: Text('Chỉnh sửa nhân vật'),
                                        ),
                                        PopupMenuItem(
                                          value: 'enabled',
                                          child: Text(
                                            character.enabled
                                                ? 'Tắt đánh dấu tên'
                                                : 'Bật đánh dấu họ tên',
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'delete',
                                          child: Text('Xóa nhân vật'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          _CharacterMarkSettings(store: _store),
                          ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              if (profile != null) ...[
                                SwitchListTile(
                                  title: const Text(
                                    'Bật nhân vật của tác phẩm này',
                                  ),
                                  value: profile.enabled,
                                  onChanged: (value) => _store.upsertProfile(
                                    profile.copyWith({'enabled': value}),
                                  ),
                                ),
                                ListTile(
                                  title: const Text('Tên sách'),
                                  subtitle: Text(profile.bookName),
                                ),
                                ListTile(
                                  title: const Text('Tác giả'),
                                  subtitle: Text(profile.bookAuthor),
                                ),
                                ListTile(
                                  title: const Text('Địa chỉ sách gần đây'),
                                  subtitle: Text(
                                    profile.config.text('latestBookUrl'),
                                  ),
                                  onTap: () async {
                                    final value = await _input(
                                      context,
                                      'Địa chỉ sách gần đây',
                                      profile.config.text('latestBookUrl'),
                                    );
                                    if (value != null) {
                                      await _store.upsertProfile(
                                        profile.copyWith({
                                          'latestBookUrl': value,
                                        }),
                                      );
                                    }
                                  },
                                ),
                                ListTile(
                                  title: const Text('Mã định danh tác phẩm'),
                                  subtitle: SelectableText(profile.workKey),
                                ),
                                ListTile(
                                  title: const Text('Số lượng nhân vật'),
                                  subtitle: Text(
                                    '${profile.config.integer('characterCount')}',
                                  ),
                                ),
                                ListTile(
                                  title: const Text('Tạo / Cập nhật'),
                                  subtitle: Text(
                                    '${_date(profile.config.integer('createdAt'))}\n${_date(profile.config.integer('updatedAt'))}',
                                  ),
                                ),
                              ],
                              const Divider(),
                              const Text('Hồ sơ tác phẩm đã lưu'),
                              for (final item in _store.profiles)
                                ListTile(
                                  title: Text(item.bookName),
                                  subtitle: Text(
                                    '${item.bookAuthor} · ${item.config.integer('characterCount')} nhân vật',
                                  ),
                                  selected: item.workKey == _workKey,
                                  onTap: () =>
                                      setState(() => _workKey = item.workKey),
                                  trailing: IconButton(
                                    tooltip:
                                        'Xóa tất cả nhân vật của tác phẩm này',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      if (!await _confirm(
                                        context,
                                        'Xóa hồ sơ tác phẩm',
                                        'Xóa 《${item.bookName}》 và tất cả nhân vật của nó?',
                                      )) {
                                        return;
                                      }
                                      await _store.deleteProfile(item.workKey);
                                      if (mounted && _workKey == item.workKey) {
                                        setState(() => _workKey = null);
                                        await _load();
                                      }
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
  );

  Future<void> _import() async {
    final value = await _input(
      context,
      'Nhập mảng JSON nhân vật',
      '',
      multiline: true,
    );
    if (value == null) return;
    try {
      final raw = jsonDecode(value);
      final list = raw is List
          ? raw
          : raw is Map
          ? raw['characters']
          : null;
      if (list is! List) throw const FormatException('Cần mảng nhân vật');
      final count = await _store.importCharacters(
        _workKey!,
        list
            .whereType<Map>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(),
        source: 'imported',
      );
      _message('Đã nhập $count nhân vật');
    } catch (error) {
      _message('Nhập thất bại: $error');
    }
  }

  Future<void> _export() async {
    final source = const JsonEncoder.withIndent('  ').convert({
      'profile': _store.profile(_workKey!)?.toJson(),
      'characters': _store
          .characters(_workKey!)
          .map((item) => item.toJson())
          .toList(),
    });
    await Clipboard.setData(ClipboardData(text: source));
    _message('Đã sao chép JSON hồ sơ nhân vật');
  }
}

class _CharacterCard extends StatelessWidget {
  const _CharacterCard({required this.character, required this.onPickImage});
  final ReaderCharacter character;
  final Future<ReaderBackgroundImage?> Function() onPickImage;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ReaderCharacterStore.instance,
    builder: (context, _) {
      final current =
          ReaderCharacterStore.instance
              .characters(character.workKey)
              .where((value) => value.id == character.id)
              .firstOrNull ??
          character;
      final portrait = current.config.text('portraitUri');
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .82,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Row(
              children: [
                _portrait(current.config.text('avatarUri'), 56),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    current.name,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Chỉnh sửa nhân vật',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final edited = await showModalBottomSheet<ReaderCharacter>(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      showDragHandle: true,
                      builder: (_) => _CharacterEditor(
                        character: current,
                        onPickImage: onPickImage,
                      ),
                    );
                    if (edited != null) {
                      await ReaderCharacterStore.instance.putCharacter(edited);
                    }
                  },
                ),
              ],
            ),
            if (current.aliases.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('Bí danh: ${current.aliases.join('、')}'),
              ),
            Text(current.displayIntro, style: const TextStyle(height: 1.6)),
            if (portrait.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: GestureDetector(
                  onTap: () => _openPortrait(context, portrait),
                  child: _portrait(portrait, 280, square: false),
                ),
              ),
            if (current.portraits.isNotEmpty) ...[
              const Text(
                'Album chân dung',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final image in current.portraits)
                    GestureDetector(
                      onTap: () => _openPortrait(context, _imagePath(image)),
                      child: SizedBox(
                        width: 120,
                        child: Column(
                          children: [
                            _portrait(_imagePath(image), 120),
                            Text(
                              '${image['title'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _CharacterEditor extends StatefulWidget {
  const _CharacterEditor({required this.character, required this.onPickImage});
  final ReaderCharacter character;
  final Future<ReaderBackgroundImage?> Function() onPickImage;
  @override
  State<_CharacterEditor> createState() => _CharacterEditorState();
}

class _CharacterEditorState extends State<_CharacterEditor> {
  late ReaderCharacter _character = widget.character;
  String? _error;
  void _change(String key, Object? value) => setState(() {
    _character = _character.copyWith({key: value});
    _error = null;
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .92,
    child: Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 16),
            const Expanded(
              child: Text('Chỉnh sửa nhân vật', style: TextStyle(fontSize: 18)),
            ),
            TextButton(
              onPressed: () {
                if (_character.name.trim().isEmpty) {
                  setState(() => _error = 'Hãy nhập họ tên');
                  return;
                }
                Navigator.pop(context, _character);
              },
              child: const Text('Lưu'),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              MediaQuery.viewInsetsOf(context).bottom + 32,
            ),
            children: [
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              _field('Họ tên', 'name'),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: TextFormField(
                  initialValue: _character.aliases.join('、'),
                  decoration: const InputDecoration(
                    labelText:
                        'Bí danh (ngăn cách bằng dấu phẩy hoặc dấu liệt kê)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) => _change(
                    'aliasesJson',
                    jsonEncode(
                      value
                          .split(RegExp('[,，、\n]'))
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toSet()
                          .toList(),
                    ),
                  ),
                ),
              ),
              _select('Giới tính', 'gender', const {
                'unknown': 'Không xác định',
                'male': 'Nam',
                'female': 'Nữ',
              }),
              _select('Định vị nhân vật', 'roleTag', const {
                'unknown': 'Chưa phân bổ',
                'male_lead': 'Nam chính',
                'female_lead': 'Nữ chính',
                'important_support': 'Nhân vật phụ quan trọng',
                'general_support': 'Nhân vật phụ thường',
              }),
              _field('Danh tính', 'identity'),
              _field('Giới thiệu nhân vật', 'intro', multiline: true),
              _field('Giới thiệu ngắn', 'shortIntro', multiline: true),
              SwitchListTile(
                title: const Text('Bật đánh dấu tên nhân vật'),
                value: _character.enabled,
                onChanged: (value) => _change('enabled', value),
              ),
              _select('Nguồn', 'source', const {
                'manual': 'Thủ công',
                'ai': 'Do AI tạo',
                'imported': 'Nhập',
              }),
              _numeric('Sắp xếp', 'sortOrder', min: 0, max: 100000, step: 1),
              _numeric('Độ tin cậy', 'confidence', min: 0, max: 1, step: .01),
              const Divider(),
              _asset('Ảnh đại diện', 'avatarUri'),
              _asset('Chân dung chính', 'portraitUri'),
              _field('Tiêu đề chân dung ban đầu', 'initialPortraitTitle'),
              _field(
                'Mô tả chân dung ban đầu',
                'initialPortraitDescription',
                multiline: true,
              ),
              _field(
                'ID phong cách chân dung đề xuất',
                'suggestedPortraitStyleId',
              ),
              _field('Prompt chân dung', 'imagePrompt', multiline: true),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Album chân dung',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Thêm chân dung',
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    onPressed: _addPortrait,
                  ),
                ],
              ),
              for (var i = 0; i < _character.portraits.length; i++)
                _albumTile(i),
              const Divider(),
              Text(
                'ID: ${_character.id}\nTác phẩm: ${_character.workKey}\nTạo: ${_date(_character.config.integer('createdAt'))}\nCập nhật: ${_date(_character.config.integer('updatedAt'))}',
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _field(String label, String key, {bool multiline = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextFormField(
      key: ValueKey(key),
      initialValue: _character.config.text(key),
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 5 : 1,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      onChanged: (value) => _change(key, value.isEmpty ? null : value),
    ),
  );

  Widget _select(String label, String key, Map<String, String> options) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        trailing: DropdownButton<String>(
          value: options.containsKey(_character.config.text(key))
              ? _character.config.text(key)
              : options.keys.first,
          items: options.entries
              .map(
                (entry) => DropdownMenuItem(
                  value: entry.key,
                  child: Text(entry.value),
                ),
              )
              .toList(),
          onChanged: (value) => _change(key, value),
        ),
      );

  Widget _numeric(
    String label,
    String key, {
    required double min,
    required double max,
    required double step,
  }) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    trailing: Text(
      _character.config
          .number(key, key == 'confidence' ? 1 : 0)
          .toStringAsFixed(step < 1 ? 2 : 0),
    ),
    onTap: () async {
      final value = await _input(
        context,
        label,
        _character.config.number(key, key == 'confidence' ? 1 : 0).toString(),
        validate: (value) {
          final parsed = double.tryParse(value);
          return parsed == null ||
                  !parsed.isFinite ||
                  parsed < min ||
                  parsed > max
              ? 'Hãy nhập giá trị từ $min đến $max'
              : null;
        },
      );
      if (value != null) {
        _change(
          key,
          step == 1 ? double.parse(value).round() : double.parse(value),
        );
      }
    },
  );

  Widget _asset(String label, String key) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: _portrait(_character.config.text(key), 48),
    title: Text(label),
    trailing: Wrap(
      children: [
        IconButton(
          tooltip: 'Chọn$label',
          icon: const Icon(Icons.image_outlined),
          onPressed: () async {
            try {
              final image = await widget.onPickImage();
              if (image != null && mounted) _change(key, image.path);
            } catch (error) {
              if (mounted) setState(() => _error = '$error');
            }
          },
        ),
        IconButton(
          tooltip: 'Gỡ $label',
          onPressed: () => _change(key, null),
          icon: const Icon(Icons.clear),
        ),
      ],
    ),
  );

  Future<void> _addPortrait() async {
    try {
      final image = await widget.onPickImage();
      if (image == null || !mounted) return;
      final images = [
        ..._character.portraits,
        {
          'id': DateTime.now().microsecondsSinceEpoch.toString(),
          'uri': image.path,
          'title': image.name,
          'description': '',
          'createdAt': DateTime.now().millisecondsSinceEpoch,
        },
      ];
      _change('portraitAlbumJson', jsonEncode({'images': images}));
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Widget _albumTile(int index) {
    final image = _character.portraits[index];
    return ListTile(
      leading: _portrait(_imagePath(image), 48),
      title: Text('${image['title'] ?? 'Chân dung ${index + 1}'}'),
      subtitle: Text(
        '${image['description'] ?? ''}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () async {
        final title = await _input(
          context,
          'Tiêu đề chân dung',
          '${image['title'] ?? ''}',
        );
        if (title == null || !mounted) return;
        final description = await _input(
          context,
          'Mô tả chân dung',
          '${image['description'] ?? ''}',
          multiline: true,
        );
        if (description == null) return;
        final images = [..._character.portraits];
        images[index] = {...image, 'title': title, 'description': description};
        _change('portraitAlbumJson', jsonEncode({'images': images}));
      },
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          if (value == 'main') {
            _change('portraitUri', _imagePath(image));
          } else if (value == 'avatar') {
            _change('avatarUri', _imagePath(image));
          } else {
            final images = [..._character.portraits]..removeAt(index);
            _change('portraitAlbumJson', jsonEncode({'images': images}));
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(
            value: 'main',
            child: Text('Đặt làm hình đại diện chính'),
          ),
          PopupMenuItem(value: 'avatar', child: Text('Đặt làm ảnh đại diện')),
          PopupMenuItem(value: 'remove', child: Text('Gỡ chân dung')),
        ],
      ),
    );
  }
}

class _CharacterMarkSettings extends StatefulWidget {
  const _CharacterMarkSettings({required this.store});
  final ReaderCharacterStore store;
  @override
  State<_CharacterMarkSettings> createState() => _CharacterMarkSettingsState();
}

class _CharacterMarkSettingsState extends State<_CharacterMarkSettings> {
  bool _night = false;
  Future<void> _change(Map<String, dynamic> changes) async {
    try {
      await widget.store.saveMarks(widget.store.marks.copyWith(changes));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final marks = widget.store.marks;
    final config = marks.config;
    final appearance = ReaderHighlightRule(config.values);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          title: const Text('Chế độ đánh dấu họ tên'),
          trailing: DropdownButton<String>(
            value: marks.mode,
            items: const [
              DropdownMenuItem(value: 'underline', child: Text('Gạch chân')),
              DropdownMenuItem(value: 'bold', child: Text('Kiểu chữ')),
              DropdownMenuItem(value: 'off', child: Text('Đóng')),
            ],
            onChanged: (value) {
              if (value != null) _change({'mode': value});
            },
          ),
        ),
        SwitchListTile(
          title: const Text('Nhấn vào tên để mở chân dung nhân vật'),
          value: config.flag('tapToOpenPortrait', true),
          onChanged: marks.mode == 'off'
              ? null
              : (value) => _change({'tapToOpenPortrait': value}),
        ),
        if (marks.mode == 'underline') ...[
          ListTile(
            title: const Text('Kiểu nét'),
            trailing: DropdownButton<int>(
              value: config.integer('underlineMode', 1).clamp(1, 4),
              items: const [
                DropdownMenuItem(value: 1, child: Text('Nét liền')),
                DropdownMenuItem(value: 2, child: Text('Nét đứt')),
                DropdownMenuItem(value: 3, child: Text('Đường lượn sóng')),
                DropdownMenuItem(value: 4, child: Text('Hai dòng')),
              ],
              onChanged: (value) {
                if (value != null) _change({'underlineMode': value});
              },
            ),
          ),
          _markSlider('Độ rộng gạch chân', 'underlineWidth', .1, 10, .1, 2),
          _markSlider('Độ lệch gạch chân', 'underlineOffset', 0, 20, .1, 0),
        ],
        if (marks.mode == 'bold') ...[
          _markSlider('Độ đậm chữ', 'fontWeight', 100, 900, 100, 700),
          SwitchListTile(
            title: const Text('Chữ nghiêng'),
            value: config.flag('isItalic'),
            onChanged: (value) => _change({'isItalic': value}),
          ),
        ],
        if (marks.mode != 'off') ...[
          SwitchListTile(
            title: const Text('Chỉnh sửa màu ban đêm'),
            value: _night,
            onChanged: (value) => setState(() => _night = value),
          ),
          if (_night)
            SwitchListTile(
              title: const Text('Ban đêm theo ban ngày'),
              value: appearance.followsDayAtNight,
              onChanged: (value) {
                final changes = <String, dynamic>{'nightFollowDay': value};
                if (!value) {
                  for (final key in [
                    'textColor',
                    'bgColor',
                    'underlineColor',
                  ]) {
                    if (appearance.nightColorMode(key) == 2) continue;
                    final color =
                        config.values['${key}Night'] ?? config.values[key];
                    changes['${key}Night'] = color;
                    changes['${key}NightMode'] = color == null ? 2 : 1;
                  }
                }
                _change(changes);
              },
            ),
          for (final key
              in marks.mode == 'underline'
                  ? ['underlineColor']
                  : ['textColor', 'bgColor']) ...[
            if (_night && !appearance.followsDayAtNight)
              ListTile(
                title: Text('Chế độ ${_colorLabel(key)}'),
                trailing: DropdownButton<int>(
                  value: appearance.nightColorMode(key),
                  items: const [
                    DropdownMenuItem(
                      value: 0,
                      child: Text('Theo chế độ ban ngày'),
                    ),
                    DropdownMenuItem(value: 1, child: Text('Tùy chỉnh')),
                    DropdownMenuItem(value: 2, child: Text('Không cài đặt')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      _change({
                        '${key}NightMode': value,
                        if (value == 1)
                          '${key}Night':
                              config.values['${key}Night'] ??
                              config.values[key] ??
                              const Color(0xFF333333).toARGB32(),
                      });
                    }
                  },
                ),
              ),
            if (!_night ||
                (!appearance.followsDayAtNight &&
                    appearance.nightColorMode(key) == 1))
              ListTile(
                title: Text(_colorLabel(key)),
                subtitle: Text(
                  config.values[_night ? '${key}Night' : key] == null
                      ? 'Theo trình đọc'
                      : '#${config.integer(_night ? '${key}Night' : key).toRadixString(16).padLeft(8, '0')}',
                ),
                trailing: IconButton(
                  tooltip: 'Theo trình đọc',
                  icon: const Icon(Icons.restart_alt),
                  onPressed: () => _change({
                    _night ? '${key}Night' : key: null,
                    if (_night) '${key}NightMode': 2,
                  }),
                ),
                onTap: () async {
                  final value = await _input(
                    context,
                    '${_colorLabel(key)} · RGB / ARGB',
                    '',
                    validate: (source) =>
                        RegExp(r'^#?(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$')
                            .hasMatch(source.trim())
                        ? null
                        : 'Hãy nhập màu thập lục phân 6 hoặc 8 ký tự',
                  );
                  if (value != null) {
                    _change({
                      _night ? '${key}Night' : key: readerRuleColor(
                        value.trim(),
                        const Color(0xFF333333),
                      ).toARGB32(),
                      if (_night) '${key}NightMode': 1,
                    });
                  }
                },
              ),
          ],
        ],
      ],
    );
  }

  String _colorLabel(String key) => {
    'underlineColor': 'Màu gạch chân',
    'textColor': 'Màu chữ',
    'bgColor': 'Màu nền',
  }[key]!;
  Widget _markSlider(
    String label,
    String key,
    double min,
    double max,
    double step,
    double fallback,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$label：${widget.store.marks.config.number(key, fallback)}'),
      Slider(
        value: widget.store.marks.config.number(key, fallback).clamp(min, max),
        min: min,
        max: max,
        divisions: ((max - min) / step).round(),
        onChanged: (value) => _change({key: step >= 1 ? value.round() : value}),
      ),
    ],
  );
}

String _imagePath(Map<String, dynamic> image) =>
    '${image['uri'] ?? image['path'] ?? image['imageUri'] ?? ''}';

Widget _portrait(String uri, double size, {bool square = true}) {
  final parsed = Uri.tryParse(uri);
  final placeholder = SizedBox(
    width: size,
    height: size,
    child: const Center(child: Icon(Icons.person_outline, size: 32)),
  );
  if (uri.isEmpty) return placeholder;
  final image = parsed != null && {'http', 'https'}.contains(parsed.scheme)
      ? Image.network(
          uri,
          width: square ? size : null,
          height: size,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => placeholder,
        )
      : Image.file(
          File(parsed?.scheme == 'file' ? parsed!.toFilePath() : uri),
          width: square ? size : null,
          height: size,
          fit: square ? BoxFit.cover : BoxFit.contain,
          errorBuilder: (_, _, _) => placeholder,
        );
  return ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
}

Future<void> _openPortrait(BuildContext context, String uri) =>
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: Stack(
          children: [
            InteractiveViewer(
              child: _portrait(
                uri,
                MediaQuery.sizeOf(context).height * .8,
                square: false,
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              child: IconButton(
                tooltip: 'Đóng',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );

String _date(int milliseconds) => milliseconds <= 0
    ? '—'
    : DateTime.fromMillisecondsSinceEpoch(milliseconds).toString();

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> _input(
  BuildContext context,
  String title,
  String value, {
  bool multiline = false,
  String? Function(String)? validate,
}) async {
  final controller = TextEditingController(text: value);
  String? error;
  try {
    return await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 440,
            child: TextField(
              controller: controller,
              autofocus: true,
              minLines: multiline ? 4 : 1,
              maxLines: multiline ? 10 : 1,
              decoration: InputDecoration(errorText: error),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Hủy'),
            ),
            TextButton(
              onPressed: () {
                error = validate?.call(controller.text);
                if (error == null) {
                  Navigator.pop(context, controller.text);
                } else {
                  setState(() {});
                }
              },
              child: const Text('Xác nhận'),
            ),
          ],
        ),
      ),
    );
  } finally {
    controller.dispose();
  }
}
