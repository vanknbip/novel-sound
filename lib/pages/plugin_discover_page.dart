import 'package:material_ui/material_ui.dart';

import '../services/plugin_manager.dart';

/// 通用插件发现页：由已启用的书源插件 `discover` 接口提供题材数据，客户端统一渲染。
class PluginDiscoverPage extends StatefulWidget {
  const PluginDiscoverPage({super.key, required this.plugin});

  final InstalledPlugin plugin;

  @override
  State<PluginDiscoverPage> createState() => _PluginDiscoverPageState();
}

class _PluginDiscoverPageState extends State<PluginDiscoverPage> {
  static const _genres = [
    'Tất cả',
    'Đô thị',
    'Nghịch tập',
    'Cổ trang',
    'Hồi hộp',
    'Sủng ngọt',
  ];
  String _selectedGenre = 'Tất cả';
  PluginDiscoverResult? _result;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await PluginManager.instance.discover(
        widget.plugin,
        genre: _selectedGenre,
        limit: 20,
      );
      if (!mounted) return;
      setState(() {
        _result = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${widget.plugin.name} · Khám phá đề tài')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Text(
              _result == null
                  ? 'Nguồn dữ liệu: Plugin WASM ${widget.plugin.id} v${widget.plugin.version}'
                  : 'Nguồn dữ liệu: ${widget.plugin.name} (hộp cát WASM) · ${_result!.items.length} mục · ${_result!.elapsedMs.toStringAsFixed(1)} ms · fuel ${_result!.fuel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              scrollDirection: Axis.horizontal,
              itemCount: _genres.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final g = _genres[i];
                return ChoiceChip(
                  label: Text(g),
                  selected: g == _selectedGenre,
                  onSelected: (_) {
                    if (_selectedGenre != g) {
                      setState(() => _selectedGenre = g);
                      _load();
                    }
                  },
                );
              },
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(child: Text('Tải thất bại: $_error'))
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: _result?.items.length ?? 0,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final item = _result!.items[i];
                      return Card(
                        child: ListTile(
                          title: Text(item.title),
                          subtitle: Text(
                            '${item.category} · ${item.author} · ${item.latestChapter}\n${item.intro}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          isThreeLine: true,
                          trailing: Chip(
                            label: Text(
                              item.status == 'completed'
                                  ? 'Hoàn thành'
                                  : 'Đang ra',
                              style: const TextStyle(fontSize: 11),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
