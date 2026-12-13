part of 'player_page.dart';

/// 播放页的 Android 画中画（PiP）生命周期。
extension _PlayerPageWindowing on _PlayerPageState {
  void _onPictureInPictureChanged() {
    if (PipService.instance.inPictureInPicture.value) {
      _pipEntryPending = false;
      if (_externalPanelOpen) unawaited(Navigator.maybePop(context));
    }
    if (mounted) _setState(() {});
  }

  Future<void> _loadPictureInPictureSupport() async {
    final supported = await PipService.instance.supported();
    if (!mounted || _pipSupported == supported) return;
    _setState(() => _pipSupported = supported);
  }

  Future<void> _enterPictureInPicture() async {
    if (_pipEntryPending || PipService.instance.inPictureInPicture.value) {
      return;
    }
    _pipEntryPending = true;
    final pip = PipService.instance;
    try {
      if (!await pip.supported()) {
        if (mounted)
          PlayerToast.show(
            context,
            'Thiết bị này không hỗ trợ hình trong hình',
          );
        return;
      }
      var player = _player;
      if (player == null || player.videoWidth <= 0 || player.videoHeight <= 0) {
        if (mounted)
          PlayerToast.show(
            context,
            'Video chưa sẵn sàng, tạm thời không thể vào cửa sổ nhỏ',
          );
        return;
      }

      final dimensions = pipDisplayDimensions(
        player.videoWidth,
        player.videoHeight,
        player.videoRotationCorrection,
      );
      final entered = await pip.enter(
        auto: PlayerPreferences.pictureInPictureAutoEnter,
        width: dimensions.width,
        height: dimensions.height,
        sourceRect: _pictureInPictureSourceRect(),
      );
      if (!entered && mounted) {
        PlayerToast.show(
          context,
          'Không thể vào chế độ hình trong hình, vui lòng thử lại sau',
        );
      }
    } catch (_) {
      if (mounted)
        PlayerToast.show(
          context,
          'Không thể vào chế độ hình trong hình, vui lòng thử lại sau',
        );
    } finally {
      if (!PipService.instance.inPictureInPicture.value) {
        _pipEntryPending = false;
      }
    }
  }

  void _schedulePictureInPictureUpdate() {
    if (!isAndroidPlatform || _pipSupported != true || _pipUpdateScheduled) {
      return;
    }
    _pipUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pipUpdateScheduled = false;
      if (!mounted) return;
      final player = _player;
      if (player == null || player.videoWidth <= 0 || player.videoHeight <= 0) {
        return;
      }
      final dimensions = pipDisplayDimensions(
        player.videoWidth,
        player.videoHeight,
        player.videoRotationCorrection,
      );
      final auto = PlayerPreferences.pictureInPictureAutoEnter;
      final sourceRect = _pictureInPictureSourceRect();
      final update = (
        width: dimensions.width,
        height: dimensions.height,
        auto: auto,
        sourceRect: sourceRect,
      );
      if (_lastPipUpdate == update) return;
      _lastPipUpdate = update;
      unawaited(
        PipService.instance
            .update(
              auto: update.auto,
              width: update.width,
              height: update.height,
              sourceRect: update.sourceRect,
            )
            .then((ok) {
              if (!ok && _lastPipUpdate == update) _lastPipUpdate = null;
            }),
      );
    });
  }

  Rect? _pictureInPictureSourceRect() {
    final context = _pipVideoRectKey.currentContext;
    if (context == null) return null;
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final logicalRect =
        renderObject.localToGlobal(Offset.zero) & renderObject.size;
    final scale = MediaQuery.devicePixelRatioOf(context);
    return Rect.fromLTRB(
      logicalRect.left * scale,
      logicalRect.top * scale,
      logicalRect.right * scale,
      logicalRect.bottom * scale,
    );
  }
}
