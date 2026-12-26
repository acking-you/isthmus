import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/translate/popup/popup_foot.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:material_ui/material_ui.dart';

/// Stop while it runs; again, replace and copy once there is something.
class PopupActions extends StatefulWidget {
  const PopupActions({super.key, required this.popup});

  final PopupController popup;

  @override
  State<PopupActions> createState() => _ActionsState();
}

class _ActionsState extends State<PopupActions> {
  Timer? _copied;

  @override
  void dispose() {
    _copied?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(widget.popup.copy());
    _copied?.cancel();
    setState(() {
      _copied = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(() => _copied = null);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final popup = widget.popup;
    return PopupFoot(
      popup: popup,
      actions: [
        if (popup.busy)
          OutlinedButton(
            key: const Key('popup-stop'),
            onPressed: popup.stop,
            child: Text(l10n.translateStop),
          )
        else if (popup.phase == PopupPhase.done) ...[
          IconButton(
            key: const Key('popup-again'),
            tooltip: l10n.translateAgain,
            onPressed: popup.retry,
            icon: const Icon(AppIcons.restore, size: AppIconSize.inline),
          ),
          if (popup.canReplace)
            OutlinedButton(
              key: const Key('popup-replace'),
              onPressed: popup.replace,
              child: KeyedLabel(
                label: l10n.translateReplace,
                keys: popupOnWindows ? 'Ctrl+Enter' : '⌘↵',
              ),
            ),
          if (popup.output.isNotEmpty)
            FilledButton(
              key: const Key('popup-copy'),
              onPressed: _copy,
              child: KeyedLabel(
                label: _copied == null
                    ? l10n.translateCopy
                    : l10n.translateCopied,
                keys: popupOnWindows ? 'Ctrl+C' : '⌘C',
              ),
            ),
        ],
      ],
    );
  }
}
