import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';

/// Shared formatting and small dialogs for the AI reading settings pages.
/// Visual tokens stay in [HomePalette]; nothing here introduces new colours.

String aiFormatTokens(int value) {
  if (value >= 100000000) {
    return '${(value / 100000000).toStringAsFixed(2)} trăm triệu';
  }
  if (value >= 10000) {
    final text = value / 10000;
    return '${text.toStringAsFixed(text >= 100 ? 0 : 1)} vạn';
  }
  return '$value';
}

String aiCurrencySymbol(String currency) => switch (currency) {
  'USD' => r'$',
  'EUR' => '€',
  'JPY' => 'JP¥',
  _ => '¥',
};

String aiFormatCostMicros(int micros, String currency) {
  final symbol = aiCurrencySymbol(currency);
  if (micros <= 0) return '${symbol}0.00';
  final units = micros / 1000000;
  final digits = units < 0.01 ? 4 : 2;
  return '$symbol${units.toStringAsFixed(digits)}';
}

String aiFormatPercent(double ratio) {
  if (!ratio.isFinite) return '—';
  return '${(ratio * 100).round()}%';
}

String _two(int value) => value.toString().padLeft(2, '0');

String aiFormatDateTime(DateTime time) =>
    '${_two(time.month)}-${_two(time.day)} ${_two(time.hour)}:${_two(time.minute)}';

String aiFormatDate(DateTime time) =>
    '${time.year}-${_two(time.month)}-${_two(time.day)}';

String aiSourceLabel(String? source) => switch (source) {
  'book' => 'Cuốn sách này',
  'global' => 'Toàn cục',
  'builtin' => 'Tích hợp sẵn',
  _ => 'Không xác định',
};

Widget aiSourcePill(String? source) => AiStatusPill(
  label: aiSourceLabel(source),
  tone: switch (source) {
    'book' => AiStatusTone.ok,
    'global' => AiStatusTone.warn,
    _ => AiStatusTone.neutral,
  },
);

/// Source pill followed by the usual navigation chevron, for [SettingsRow]
/// trailing slots where a custom widget replaces the built-in chevron.
Widget aiSourceTrailing(BuildContext context, String? source) {
  final palette = HomePalette.of(context);
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      aiSourcePill(source),
      const SizedBox(width: 4),
      Icon(Icons.chevron_right, size: 18, color: palette.muted),
    ],
  );
}

void aiShowSnack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

/// Integer editor used for token and request limits. Returns null on cancel.
Future<int?> showAiIntDialog(
  BuildContext context, {
  required String title,
  required String label,
  int? initial,
  int min = 0,
  int max = 1000000000,
  String? helper,
}) async {
  final controller = TextEditingController(text: initial?.toString() ?? '');
  // showDialog's future resolves the moment the pop starts, while the exit
  // animation is still playing; resolve only after the host unmounts so the
  // caller's box write and full-page rebuild stay out of the animation frames.
  final removed = Completer<void>();
  final result = await showDialog<int>(
    context: context,
    builder: (dialogContext) {
      String? error;
      return AiDialogHost(
        onDispose: () {
          controller.dispose();
          removed.complete();
        },
        builder: (dialogContext, setState) {
          final palette = HomePalette.of(dialogContext);

          void submit() {
            final parsed = int.tryParse(controller.text.trim());
            if (parsed == null) {
              setState(() => error = 'Hãy nhập số nguyên');
              return;
            }
            if (parsed < min || parsed > max) {
              setState(() => error = 'Hãy nhập số từ $min đến $max');
              return;
            }
            Navigator.pop(dialogContext, parsed);
          }

          return AlertDialog(
            backgroundColor: palette.surface,
            title: Text(title),
            content: TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: label,
                helperText: helper,
                errorText: error,
              ),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Hủy'),
              ),
              FilledButton(onPressed: submit, child: const Text('Lưu')),
            ],
          );
        },
      );
    },
  );
  await removed.future;
  return result;
}

/// One form for the two integer limits. The old flow asked for tokens and
/// requests in two consecutive dialogs, which felt like the save had failed.
Future<({int tokens, int requests})?> showAiLimitDialog(
  BuildContext context, {
  required String title,
  required int tokenInitial,
  required int requestInitial,
  String tokenLabel = 'Giới hạn trên Token',
  String requestLabel = 'Giới hạn số yêu cầu',
  String? helper,
  int tokenMin = 1,
  int tokenMax = 1000000000,
  int requestMin = 1,
  int requestMax = 100000,
}) async {
  final token = TextEditingController(text: tokenInitial.toString());
  final request = TextEditingController(text: requestInitial.toString());
  // showDialog's future resolves the moment the pop starts, while the exit
  // animation is still playing; resolve only after the host unmounts so the
  // caller's box write and full-page rebuild stay out of the animation frames.
  final removed = Completer<void>();
  final result = await showDialog<({int tokens, int requests})>(
    context: context,
    builder: (dialogContext) {
      String? tokenError;
      String? requestError;
      return AiDialogHost(
        onDispose: () {
          token.dispose();
          request.dispose();
          removed.complete();
        },
        builder: (dialogContext, setState) {
          final palette = HomePalette.of(dialogContext);

          void submit() {
            final tokens = int.tryParse(token.text.trim());
            final requests = int.tryParse(request.text.trim());
            setState(() {
              tokenError = tokens == null
                  ? 'Hãy nhập số nguyên'
                  : tokens < tokenMin || tokens > tokenMax
                  ? 'Hãy nhập số từ $tokenMin đến $tokenMax'
                  : null;
              requestError = requests == null
                  ? 'Hãy nhập số nguyên'
                  : requests < requestMin || requests > requestMax
                  ? 'Hãy nhập số từ $requestMin đến $requestMax'
                  : null;
            });
            if (tokenError != null || requestError != null) return;
            Navigator.pop(dialogContext, (
              tokens: tokens!,
              requests: requests!,
            ));
          }

          return AlertDialog(
            backgroundColor: palette.surface,
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: token,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: tokenLabel,
                    helperText: helper,
                    errorText: tokenError,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: request,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: requestLabel,
                    errorText: requestError,
                  ),
                  onSubmitted: (_) => submit(),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Hủy'),
              ),
              FilledButton(onPressed: submit, child: const Text('Lưu')),
            ],
          );
        },
      );
    },
  );
  await removed.future;
  return result;
}

/// Cost editor. An empty field clears the limit, so the result carries both a
/// `saved` flag and the nullable value.
Future<({bool saved, double? value})> showAiCostDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String currency,
  double? initial,
  String? helper,
}) async {
  final controller = TextEditingController(
    text: initial == null ? '' : initial.toString(),
  );
  // showDialog's future resolves the moment the pop starts, while the exit
  // animation is still playing; resolve only after the host unmounts so the
  // caller's box write and full-page rebuild stay out of the animation frames.
  final removed = Completer<void>();
  final result = await showDialog<({bool saved, double? value})>(
    context: context,
    builder: (dialogContext) {
      String? error;
      return AiDialogHost(
        onDispose: () {
          controller.dispose();
          removed.complete();
        },
        builder: (dialogContext, setState) {
          final palette = HomePalette.of(dialogContext);

          void submit() {
            final text = controller.text.trim();
            if (text.isEmpty) {
              Navigator.pop(dialogContext, (saved: true, value: null));
              return;
            }
            final parsed = double.tryParse(text);
            if (parsed == null || !parsed.isFinite || parsed < 0) {
              setState(
                () => error = 'Hãy nhập số không nhỏ hơn 0, để trống nghĩa là không giới hạn',
              );
              return;
            }
            Navigator.pop(dialogContext, (saved: true, value: parsed));
          }

          return AlertDialog(
            backgroundColor: palette.surface,
            title: Text(title),
            content: TextField(
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: label,
                prefixText: '$currency ',
                helperText:
                    helper ?? 'Để trống nghĩa là không đặt giới hạn chi phí',
                errorText: error,
              ),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, (saved: false, value: null)),
                child: const Text('Hủy'),
              ),
              FilledButton(onPressed: submit, child: const Text('Lưu')),
            ],
          );
        },
      );
    },
  );
  await removed.future;
  return result ?? (saved: false, value: null);
}

/// Obscured single-line input for API keys. The stored value is never
/// pre-filled or shown again.
Future<String?> showAiSecretDialog(
  BuildContext context, {
  required String title,
  String? hint,
  String? helper,
}) async {
  final controller = TextEditingController();
  // showDialog's future resolves the moment the pop starts, while the exit
  // animation is still playing; resolve only after the host unmounts so the
  // caller's box write and full-page rebuild stay out of the animation frames.
  final removed = Completer<void>();
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AiDialogHost(
      onDispose: () {
        controller.dispose();
        removed.complete();
      },
      builder: (dialogContext, setState) {
        final palette = HomePalette.of(dialogContext);
        return AlertDialog(
          backgroundColor: palette.surface,
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: hint, helperText: helper),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Lưu'),
            ),
          ],
        );
      },
    ),
  );
  await removed.future;
  return result;
}

/// Simple single-choice dialog. Returns the chosen key, or null on cancel.
Future<String?> showAiChoiceDialog(
  BuildContext context, {
  required String title,
  required List<({String key, String label, bool selected})> options,
  String? message,
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      final palette = HomePalette.of(dialogContext);
      return SimpleDialog(
        backgroundColor: palette.surface,
        title: Text(title),
        children: [
          if (message != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: palette.muted,
                ),
              ),
            ),
          for (final option in options)
            ListTile(
              title: Text(option.label),
              trailing: option.selected
                  ? Icon(Icons.check, size: 18, color: palette.ink)
                  : null,
              onTap: () => Navigator.pop(dialogContext, option.key),
            ),
        ],
      );
    },
  );
}

/// Sampling temperature editor. `allowInherit` adds a book-level "follow
/// global" action; the returned record tells the caller whether to clear the
/// override.
Future<({bool inherit, double value})?> showAiTemperatureDialog(
  BuildContext context, {
  required double initial,
  bool allowInherit = false,
}) async {
  var value = initial.clamp(0.0, 2.0);
  return showDialog<({bool inherit, double value})>(
    context: context,
    builder: (dialogContext) {
      final palette = HomePalette.of(dialogContext);
      return StatefulBuilder(
        builder: (dialogContext, setState) => AlertDialog(
          backgroundColor: palette.surface,
          title: const Text('Nhiệt độ'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value.toStringAsFixed(1),
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
              Slider(
                value: value,
                min: 0,
                max: 2,
                divisions: 20,
                label: value.toStringAsFixed(1),
                onChanged: (next) => setState(() => value = next),
              ),
              Text(
                'Càng thấp càng ổn định, càng cao càng phân tán. Khi bật chế độ suy nghĩ,'
                'Một số nhà cung cấp sẽ bỏ qua nhiệt độ.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: palette.muted,
                ),
              ),
            ],
          ),
          actions: [
            if (allowInherit)
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, (
                  inherit: true,
                  value: initial,
                )),
                child: const Text('Theo cài đặt chung'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, (inherit: false, value: value)),
              child: const Text('Lưu'),
            ),
          ],
        ),
      );
    },
  );
}
