import 'package:material_ui/material_ui.dart';

import '../pages/legado_book_pages.dart';
import '../pages/legado_source_manager_page.dart';
import '../pages/plugin_manager_page.dart';
import '../services/legado_source_store.dart';
import '../services/plugin_manager.dart';
import '../services/zh_vi_labels.dart';

/// Compact first-class book source switcher chip for the home top bar.
///
/// Under strict book-source separation, the default source is the built-in
/// official full-media WASM plugin (`org.fqapp.novel_official`), side-by-side
/// with third-party WASM plugins and Legado JSON book sources.
class BookSourceSwitcherChip extends StatelessWidget {
  const BookSourceSwitcherChip({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        PluginManager.instance,
        LegadoSourceStore.instance,
      ]),
      builder: (context, _) {
        final separated = PluginManager.instance.sourceSeparationEnabled;
        final activeLegado = LegadoSourceStore.instance.activeSource;
        final activePlugin = separated
            ? PluginManager.instance.effectiveActivePlugin
            : PluginManager.instance.activePlugin;
        final cs = Theme.of(context).colorScheme;

        final isLegado = activeLegado != null;
        final isPlugin = !isLegado && activePlugin != null;
        final isUnavailable = separated && !isLegado && !isPlugin;

        final label = isLegado
            ? activeLegado.bookSourceName
            : (isPlugin
                  ? activePlugin.name
                  : (isUnavailable
                        ? 'Nguồn truyện chưa sẵn sàng'
                        : 'Nguồn truyện mặc định'));

        final bgColor = isUnavailable
            ? cs.errorContainer
            : (isLegado
                  ? cs.secondaryContainer
                  : (isPlugin
                        ? cs.primaryContainer
                        : cs.surfaceContainerHighest.withValues(alpha: 0.72)));
        final fgColor = isUnavailable
            ? cs.onErrorContainer
            : (isLegado
                  ? cs.onSecondaryContainer
                  : (isPlugin ? cs.onPrimaryContainer : cs.onSurfaceVariant));

        return Material(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => showBookSourceSwitcherSheet(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isUnavailable
                        ? Icons.warning_amber_rounded
                        : (isLegado
                              ? Icons.code
                              : (isPlugin
                                    ? (activePlugin.isOfficial
                                          ? Icons.verified_outlined
                                          : Icons.extension_outlined)
                                    : Icons.menu_book_outlined)),
                    size: 14,
                    color: fgColor,
                  ),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.keyboard_arrow_down, size: 15, color: fgColor),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Modal bottom sheet allowing first-class switching between WASM Plugin Book
/// Sources (defaulting to the official full-media plugin) and Legado JSON
/// Book Sources side-by-side.
Future<void> showBookSourceSwitcherSheet(BuildContext context) async {
  await Future.wait([
    PluginManager.instance.init(),
    LegadoSourceStore.instance.init(),
  ]);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetCtx) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          PluginManager.instance,
          LegadoSourceStore.instance,
        ]),
        builder: (ctx, _) {
          final separated = PluginManager.instance.sourceSeparationEnabled;
          final activeLegado = LegadoSourceStore.instance.activeSource;
          final activePlugin = separated
              ? PluginManager.instance.effectiveActivePlugin
              : PluginManager.instance.activePlugin;
          final defaultStatus =
              PluginManager.instance.defaultOfficialPluginStatus;
          final enabledPlugins = PluginManager.instance.plugins
              .where(
                (p) =>
                    p.enabled &&
                    !p.isRevoked &&
                    !PluginManager.instance.isPluginCorrupted(p),
              )
              .toList(growable: false);
          final enabledLegado = LegadoSourceStore.instance.enabledSources;
          final cs = Theme.of(ctx).colorScheme;

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Chuyển nguồn truyện',
                            style: Theme.of(ctx).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton.icon(
                                onPressed: () {
                                  Navigator.pop(sheetCtx);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const LegadoSourceManagerPage(),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.code, size: 17),
                                label: const Text('Nguồn truyện Legado'),
                              ),
                              TextButton.icon(
                                onPressed: () {
                                  Navigator.pop(sheetCtx);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) => const PluginManagerPage(),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.tune, size: 17),
                                label: const Text('Quản lý plugin'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (!separated)
                        ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          tileColor:
                              activePlugin == null && activeLegado == null
                              ? cs.primaryContainer.withValues(alpha: 0.45)
                              : null,
                          leading: const Icon(Icons.menu_book_outlined),
                          title: const Text('Mặc định tích hợp sẵn (Fanqie)'),
                          subtitle: const Text(
                            'Trang chủ / Tìm kiếm / Thể loại / Bảng xếp hạng / Chi tiết / Bình luận',
                          ),
                          trailing: activePlugin == null && activeLegado == null
                              ? Icon(Icons.check_circle, color: cs.primary)
                              : null,
                          onTap: () async {
                            await PluginManager.instance.setActiveSource(null);
                            await LegadoSourceStore.instance.setActiveSource(
                              null,
                            );
                            if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                          },
                        )
                      else if (defaultStatus != DefaultPluginStatus.ready)
                        ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          tileColor: cs.errorContainer.withValues(alpha: 0.45),
                          leading: Icon(
                            Icons.warning_amber_rounded,
                            color: cs.error,
                          ),
                          title: Text(
                            defaultStatus == DefaultPluginStatus.disabled
                                ? 'Nguồn truyện đa phương tiện chính thức (đã tắt)'
                                : (defaultStatus ==
                                          DefaultPluginStatus.corrupted
                                      ? 'Nguồn truyện đa phương tiện chính thức (đã hỏng)'
                                      : 'Nguồn truyện đa phương tiện chính thức (chưa cài đặt)'),
                          ),
                          subtitle: const Text(
                            'Nhấn để bật một chạm hoặc khôi phục plugin chính thức mặc định',
                          ),
                          trailing: FilledButton.tonal(
                            onPressed: () async {
                              await LegadoSourceStore.instance.setActiveSource(
                                null,
                              );
                              await PluginManager.instance
                                  .recoverDefaultOfficialPlugin();
                              if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            },
                            child: Text(
                              defaultStatus == DefaultPluginStatus.disabled
                                  ? 'Bật'
                                  : 'Khôi phục mặc định',
                            ),
                          ),
                        ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                        child: Text(
                          'Plugin nguồn truyện WASM (chuyển đổi song song)',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                      if (enabledPlugins.isNotEmpty)
                        for (final plugin in enabledPlugins)
                          ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            tileColor:
                                activeLegado == null &&
                                    activePlugin?.id == plugin.id
                                ? cs.primaryContainer.withValues(alpha: 0.45)
                                : null,
                            leading: Icon(
                              plugin.isOfficial
                                  ? Icons.verified_outlined
                                  : Icons.extension_outlined,
                            ),
                            title: Text(
                              '${zhViLabel(plugin.name)} (${plugin.id == PluginManager.defaultOfficialPluginId ? 'Mặc định chính thức' : (plugin.isOfficial ? 'Chữ ký chính thức' : 'Bên thứ ba')})',
                            ),
                            subtitle: Text(
                              'v${plugin.version} · ${plugin.capabilityLabels.isEmpty ? 'Khả năng chưa khai báo' : plugin.capabilityLabels.join(' / ')}',
                            ),
                            trailing:
                                activeLegado == null &&
                                    activePlugin?.id == plugin.id
                                ? Icon(Icons.check_circle, color: cs.primary)
                                : null,
                            onTap: () async {
                              await LegadoSourceStore.instance.setActiveSource(
                                null,
                              );
                              await PluginManager.instance.setActiveSource(
                                plugin.id,
                              );
                              if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            },
                          )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            'Chưa có plugin nguồn truyện WASM đã bật, có thể đến 「Quản lý plugin」 khôi phục plugin chính thức mặc định hoặc nhập ZIP thủ công.',
                            style: Theme.of(ctx).textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                        child: Text(
                          'Nguồn truyện Legado JSON (quy tắc cộng đồng)',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                      if (enabledLegado.isEmpty)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.add_circle_outline),
                          title: const Text(
                            'Nhập nguồn truyện Legado JSON cộng đồng',
                          ),
                          subtitle: const Text(
                            'Hỗ trợ tệp / bảng tạm / URL / hình ảnh mã QR',
                          ),
                          onTap: () {
                            Navigator.pop(sheetCtx);
                            Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => const LegadoSourceManagerPage(),
                              ),
                            );
                          },
                        )
                      else ...[
                        for (final src in enabledLegado)
                          ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            tileColor:
                                activeLegado?.bookSourceUrl == src.bookSourceUrl
                                ? cs.secondaryContainer.withValues(alpha: 0.5)
                                : null,
                            leading: const Icon(Icons.code),
                            title: Text(src.bookSourceName),
                            subtitle: Text(
                              [
                                'Legado',
                                if (src.supportsSearch) 'Tìm kiếm',
                                if (src.supportsExplore) 'Khám phá',
                                if (src.bookSourceGroup.isNotEmpty)
                                  src.bookSourceGroup,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing:
                                activeLegado?.bookSourceUrl == src.bookSourceUrl
                                ? Icon(Icons.check_circle, color: cs.secondary)
                                : null,
                            onTap: () async {
                              await PluginManager.instance.setActiveSource(
                                null,
                              );
                              await LegadoSourceStore.instance.setActiveSource(
                                src.bookSourceUrl,
                              );
                              if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            },
                          ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => const LegadoSearchPage(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.manage_search, size: 18),
                            label: const Text(
                              'Tìm kiếm tổng hợp toàn nguồn Legado',
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}
