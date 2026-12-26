import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the text is so large that the actions need a line of their own.
bool popupCrowded(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.1;

/// A button's words with its keys beside them.
class KeyedLabel extends StatelessWidget {
  const KeyedLabel({super.key, required this.label, required this.keys});

  final String label;
  final String keys;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: Text(label, maxLines: 1)),
      if (keys.isNotEmpty && !popupCrowded(context)) ...[
        const SizedBox(width: 8),
        Opacity(
          opacity: 0.7,
          child: Text(
            keys,
            style: mono(fontSize: 11.5, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ],
  );
}

/// The service and its model, which open the settings, and the actions.
class PopupFoot extends StatelessWidget {
  const PopupFoot({super.key, required this.popup, required this.actions});

  final PopupController popup;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (label, color) = _service(l10n, scheme);
    final service = Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: l10n.translateServiceHint,
        child: InkWell(
          key: const Key('popup-service'),
          mouseCursor: clickable,
          borderRadius: BorderRadius.circular(999),
          onTap: popup.openSettings,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(color: color),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      color: quietText(scheme),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: popupCrowded(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                service,
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: actions,
                    ),
                  ),
              ],
            )
          : Row(
              children: [
                Expanded(child: service),
                for (final action in actions) ...[
                  const SizedBox(width: 6),
                  action,
                ],
              ],
            ),
    );
  }

  (String, Color) _service(AppLocalizations l10n, ColorScheme scheme) {
    final failure = popup.failure?.kind;
    if (failure == TranslateFailureKind.notConfigured) {
      return (l10n.translateNoService, scheme.outline);
    }
    final (server, model) = popup.service;
    final label = [server, model].where((part) => part.isNotEmpty).join(' · ');
    return (
      label.isEmpty ? l10n.translateNoService : label,
      switch (failure) {
        null || TranslateFailureKind.truncated =>
          popup.phase == PopupPhase.starting
              ? cautionColor(scheme)
              : label.isEmpty
              ? scheme.outline
              : successColor(scheme),
        TranslateFailureKind.quota => cautionColor(scheme),
        TranslateFailureKind.notConfigured ||
        TranslateFailureKind.badKey ||
        TranslateFailureKind.noResponses ||
        TranslateFailureKind.network ||
        TranslateFailureKind.refused ||
        TranslateFailureKind.liftgate ||
        TranslateFailureKind.internal => scheme.error,
      },
    );
  }
}
