import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/popup/direction_button.dart';
import 'package:isthmus_ui/src/translate/popup/keep_button.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The direction, the pin and the way out. Its empty space moves the window.
class PopupHeader extends StatelessWidget {
  const PopupHeader({
    super.key,
    required this.popup,
    required this.menuOpen,
    required this.onMenu,
  });

  final PopupController popup;
  final bool menuOpen;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final chosen = popup.chosen;
    return Stack(
      children: [
        // Under the controls: only a press beside them moves the window.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanDown: (_) => unawaited(popup.host.drag()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: PopupDirectionButton(
                        popup: popup,
                        expanded: menuOpen,
                        onTap: onMenu,
                      ),
                    ),
                    if (chosen != null) ...[
                      const SizedBox(width: 6),
                      PopupKeepButton(popup: popup),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: const Key('popup-pin'),
                tooltip: l10n.translatePin,
                isSelected: popup.pinned,
                style: IconButton.styleFrom(
                  backgroundColor: popup.pinned
                      ? softWash(Theme.of(context).colorScheme)
                      : null,
                ),
                onPressed: popup.togglePin,
                icon: const Icon(AppIcons.pin, size: AppIconSize.inline),
              ),
              IconButton(
                key: const Key('popup-close'),
                tooltip: l10n.close,
                onPressed: popup.close,
                icon: const Icon(AppIcons.close, size: AppIconSize.inline),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
