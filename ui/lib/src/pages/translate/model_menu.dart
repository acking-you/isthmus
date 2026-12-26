import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A button that lists the service's models when it is pressed.
class ModelMenu extends StatefulWidget {
  const ModelMenu({
    super.key,
    required this.store,
    required this.onPicked,
    this.label,
    this.byDefault,
  });

  final TranslateStore store;

  /// The model in use, on the button; an icon alone without one.
  final String? label;

  /// What the entry for the service's own choice says, if there is one.
  final String? byDefault;

  /// Hears the model, or the empty string for the service's own choice.
  final ValueChanged<String> onPicked;

  @override
  State<ModelMenu> createState() => _ModelMenuState();
}

class _ModelMenuState extends State<ModelMenu> {
  bool _loading = false;

  Future<void> _open() async {
    setState(() => _loading = true);
    final models = await widget.store.models();
    if (!mounted) return;
    setState(() => _loading = false);
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final byDefault = widget.byDefault;
    final picked = await showMenu<String>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 420, maxHeight: 360),
      position: RelativeRect.fromRect(
        box.localToGlobal(Offset(0, box.size.height + 4), ancestor: overlay) &
            box.size,
        Offset.zero & overlay.size,
      ),
      items: [
        if (byDefault != null) PopupMenuItem(value: '', child: Text(byDefault)),
        if (models.isEmpty)
          PopupMenuItem(
            enabled: false,
            child: Text(context.l10n.translateModelsNone),
          ),
        for (final model in models)
          PopupMenuItem(
            key: Key('translate-model-$model'),
            value: model,
            child: Text(model, overflow: TextOverflow.ellipsis),
          ),
      ],
    );
    if (picked != null) widget.onPicked(picked);
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    const icon = Icon(AppIcons.chevronDown, size: AppIconSize.inline);
    if (label == null) {
      return IconButton(
        key: const Key('translate-models'),
        tooltip: context.l10n.translateModel,
        onPressed: _loading ? null : _open,
        icon: icon,
      );
    }
    return OutlinedButton(
      key: const Key('translate-models'),
      onPressed: _loading ? null : _open,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          icon,
        ],
      ),
    );
  }
}
