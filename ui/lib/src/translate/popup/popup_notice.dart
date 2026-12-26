import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_decisions.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:material_ui/material_ui.dart';

typedef _NoticeAction = ({String label, VoidCallback run});

class _Notice extends StatelessWidget {
  const _Notice({
    required this.title,
    required this.body,
    required this.primary,
    required this.secondary,
    this.error = false,
  });

  final String title;
  final String body;
  final _NoticeAction primary;
  final _NoticeAction secondary;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = error ? scheme.error : cautionColor(scheme);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPopupPad, 16, kPopupPad, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.13),
              shape: BoxShape.circle,
            ),
            child: Icon(AppIcons.error, size: AppIconSize.button, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 14.5),
                  ),
                ),
                if (body.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    body,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      key: const Key('popup-notice-primary'),
                      onPressed: primary.run,
                      child: Text(primary.label),
                    ),
                    OutlinedButton(
                      key: const Key('popup-notice-secondary'),
                      onPressed: secondary.run,
                      child: Text(secondary.label),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks before translating a long text: all of it, or only its beginning.
Widget confirmNotice(BuildContext context, PopupController popup) {
  final l10n = context.l10n;
  return _Notice(
    title: l10n.translateLongTitle(popup.source.length),
    body: l10n.translateLongBody,
    primary: (label: l10n.translateLongAll, run: popup.translateAll),
    secondary: (
      label: l10n.translateLongStart(PopupController.beginning),
      run: popup.translateBeginning,
    ),
  );
}

/// Says why a translation failed and offers what can be done about it.
Widget failureNotice(
  BuildContext context,
  PopupController popup,
  TranslateFailure failure,
) {
  final l10n = context.l10n;
  final retry = (label: l10n.translateTryAgain, run: popup.retry);
  _NoticeAction settings(String label) =>
      (label: label, run: () => unawaited(popup.openSettings()));
  final server = serverName(popup.translation, failure);
  final status = failure.status ?? 0;
  final gatewayStopped =
      failure.kind == TranslateFailureKind.network &&
      popup.output.isEmpty &&
      popup.canStartLiftgate;
  final (title, body, primary, secondary, error) = switch (failure.kind) {
    TranslateFailureKind.network when gatewayStopped => (
      l10n.translateStoppedTitle,
      l10n.translateStoppedBody,
      (label: l10n.translateStart, run: popup.startLiftgate),
      settings(l10n.translateOpenSettings),
      false,
    ),
    TranslateFailureKind.notConfigured => (
      l10n.translateNoServiceTitle,
      l10n.translateNoServiceBody,
      settings(l10n.translateOpenSettings),
      (label: l10n.translateLookAgain, run: popup.retry),
      false,
    ),
    TranslateFailureKind.badKey => (
      l10n.translateBadKeyTitle,
      l10n.translateBadKeyBody(server),
      settings(l10n.translateChangeKey),
      retry,
      true,
    ),
    TranslateFailureKind.noResponses => (
      l10n.translateNoResponsesTitle,
      l10n.translateNoResponsesBody(server),
      settings(l10n.translateChangeUrl),
      retry,
      true,
    ),
    TranslateFailureKind.quota => (
      l10n.translateQuotaTitle,
      failure.detail.isEmpty ? l10n.translateQuotaBody(server) : failure.detail,
      settings(l10n.translateChangeModel),
      retry,
      false,
    ),
    TranslateFailureKind.network when popup.output.isNotEmpty => (
      l10n.translateBrokenTitle,
      l10n.translateNetworkBody,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.network => (
      l10n.translateNetworkTitle(server),
      l10n.translateNetworkBody,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.liftgate => (
      l10n.translateStartFailedTitle,
      failure.detail,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.refused || TranslateFailureKind.truncated => (
      l10n.translateRefusedTitle(server),
      failure.detail.isEmpty && status != 0
          ? l10n.translateRefusedBody(status)
          : failure.detail,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.internal => (
      l10n.translateFailedTitle,
      failure.detail,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
  };
  return _Notice(
    title: title,
    body: body,
    primary: primary,
    secondary: secondary,
    error: error,
  );
}
