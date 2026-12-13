import 'package:flutter/foundation.dart' show visibleForTesting;

abstract final class AppBuildInfo {
  // Kept in sync with pubspec.yaml by test/about_version_test.dart.
  static const version = '1.0.207 (213)';
  static const _channel = String.fromEnvironment(
    'FQAPP_BUILD_CHANNEL',
    defaultValue: 'local',
  );
  static const _revision = String.fromEnvironment('FQAPP_BUILD_SHA');

  @visibleForTesting
  static String channelLabelFor(String channel) => switch (channel) {
    'release' => 'Bản chính thức',
    'preview' => 'Bản xem trước',
    'ci' => 'Bản dựng CI',
    'experimental' => 'Bản thử nghiệm',
    'local' => 'Bản dựng cục bộ',
    _ => 'Kênh không xác định',
  };

  @visibleForTesting
  static String? shortRevisionFor(String revision) =>
      RegExp(r'^[a-fA-F0-9]{7,40}$').hasMatch(revision)
      ? revision.substring(0, 7).toLowerCase()
      : null;

  @visibleForTesting
  static String formatLabel({
    required String channel,
    required String revision,
    String version = AppBuildInfo.version,
  }) => [
    version,
    channelLabelFor(channel),
    ?shortRevisionFor(revision),
  ].join(' · ');

  static final channelLabel = channelLabelFor(_channel);
  static final shortRevision = shortRevisionFor(_revision);
  static final label = formatLabel(channel: _channel, revision: _revision);
}
