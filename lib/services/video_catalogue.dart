import '../models/media_item.dart';
import 'api_client.dart';
import 'backend_transport.dart';
import 'connectivity_status.dart';
import 'drama_download_store.dart';

final _episodeTitleOrdinal = RegExp(r'^第\s*\d+\s*[集章]');

/// Video controls use catalogue positions. Upstream numbered titles can skip
/// numbers (#559); align their prefix without changing identity or order.
List<Chapter> _withPositionTitles(List<Chapter> episodes) {
  return [
    for (final (index, episode) in episodes.indexed)
      if (episode.hasKnownIndex &&
          _episodeTitleOrdinal.hasMatch(episode.title) &&
          episode.title.replaceFirst(
                _episodeTitleOrdinal,
                'Tập ${index + 1}',
              ) !=
              episode.title)
        Chapter(
          itemId: episode.itemId,
          title: episode.title.replaceFirst(
            _episodeTitleOrdinal,
            'Tập ${index + 1}',
          ),
          volumeName: episode.volumeName,
          version: episode.version,
          trailer: episode.trailer,
          highlight: episode.highlight,
          disabled: episode.disabled,
          newlyUpdate: episode.newlyUpdate,
          vertical: episode.vertical,
          hasKnownIndex: episode.hasKnownIndex,
        )
      else
        episode,
  ];
}

/// Online directories are authoritative; offline playback keeps their saved
/// order, including episodes whose media has not been downloaded.
Future<List<Chapter>> loadVideoCatalogue({
  required String seriesId,
  required String tab,
  String? episodeId,
  String title = '',
  Future<List<List<Chapter>>> Function()? loader,
}) async {
  Future<List<Chapter>> fallback() async {
    // An injected loader owns its data source; do not touch platform storage
    // or connectivity behind the back of an offline host/preview.
    if (loader == null) {
      try {
        final local = await HiveDramaDownloadStore.instance.catalogue(seriesId);
        if (local != null) return _withPositionTitles(local.episodes);
      } catch (_) {
        // An unavailable catalogue does not invalidate a standalone video ID.
      }
    }
    return [
      if (episodeId != null && episodeId.isNotEmpty)
        Chapter(
          itemId: episodeId,
          title: title,
          volumeName: 'Tập phim',
          hasKnownIndex: false,
        ),
    ];
  }

  if (loader == null && await videoNetworkIsOffline()) {
    final local = await fallback();
    if (local.isNotEmpty) return local;
    throw const ApiException(
      'Hiện đang offline và không có mục lục tập khả dụng',
    );
  }
  try {
    final volumes =
        await (loader?.call() ??
            ApiClient.instance.directoryChapters(seriesId, tab: tab));
    final episodes = volumes.expand((volume) => volume).toList(growable: false);
    if (episodes.isNotEmpty) return _withPositionTitles(episodes);
  } catch (error) {
    if (error is BackendRequestAborted && !error.timedOut) rethrow;
    final local = await fallback();
    if (local.isNotEmpty) return local;
    rethrow;
  }
  return fallback();
}
