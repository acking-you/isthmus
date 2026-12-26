import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:material_ui/material_ui.dart';

/// A tinted strip with a sentence and what to do about it.
class _Strip extends StatelessWidget {
  const _Strip({required this.text, required this.actions, this.icon});

  final String text;
  final IconData? icon;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caution = cautionColor(theme.colorScheme);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      decoration: BoxDecoration(
        color: caution.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(kFieldRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: AppIconSize.button, color: caution),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: actions),
        ],
      ),
    );
  }
}

/// Says that the front app uses the same shortcut and asks whose it is.
class PopupTakeoverStrip extends StatelessWidget {
  const PopupTakeoverStrip({super.key, required this.popup, required this.app});

  final PopupController popup;
  final String app;

  @override
  Widget build(BuildContext context) => _Strip(
    text: context.l10n.translateTakeover(app),
    actions: [
      OutlinedButton(
        key: const Key('popup-leave-it'),
        onPressed: () => popup.answerTakeover(leaveIt: true),
        child: Text(context.l10n.translateLeaveIt(app)),
      ),
      TextButton(
        key: const Key('popup-keep-shortcut'),
        onPressed: () => popup.answerTakeover(leaveIt: false),
        child: Text(context.l10n.translateKeepShortcut),
      ),
    ],
  );
}

/// Says that reading a selection needs Accessibility and offers to grant it.
class PopupPermissionStrip extends StatelessWidget {
  const PopupPermissionStrip({super.key, required this.popup});

  final PopupController popup;

  @override
  Widget build(BuildContext context) => _Strip(
    icon: AppIcons.permission,
    text: context.l10n.translateNeedsPermission,
    actions: [
      OutlinedButton(
        key: const Key('popup-grant'),
        onPressed: popup.grantPermission,
        child: Text(context.l10n.permissionGrant),
      ),
    ],
  );
}
