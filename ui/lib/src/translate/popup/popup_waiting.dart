import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// The line shown while the service starts or the translation is on its way.
class PopupWaiting extends StatelessWidget {
  const PopupWaiting({super.key, required this.popup});

  final PopupController popup;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final starting = popup.phase == PopupPhase.starting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(kPopupPad, 16, kPopupPad, 14),
      child: Row(
        children: [
          StatusDot(
            color: starting || popup.slow
                ? cautionColor(scheme)
                : signalColor(scheme),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                starting
                    ? l10n.translateStarting
                    : popup.slow
                    ? l10n.translateSlow
                    : l10n.translateWaiting,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
