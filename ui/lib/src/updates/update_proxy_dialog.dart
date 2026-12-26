/// The updater's private network setting, edited from Settings › About.
library;

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/common/update_proxy.dart';
import 'package:isthmus_ui/src/state/app_prefs.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:material_ui/material_ui.dart';

/// Show only the current route. Addresses can include a password.
class UpdateProxyTile extends StatelessWidget {
  const UpdateProxyTile({super.key, required this.prefs});

  final AppPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final proxy = prefs.updateProxy;
    final summary = switch (proxy.mode) {
      UpdateProxyMode.environment => l10n.updateProxyEnvironment,
      UpdateProxyMode.direct => l10n.updateProxyDirect,
      UpdateProxyMode.custom =>
        proxy.valid ? proxy.display : l10n.updateProxyInvalid,
    };
    return ListTile(
      key: const Key('settings-update-proxy'),
      contentPadding: EdgeInsets.zero,
      title: Text(l10n.updateProxy, style: theme.textTheme.bodyMedium),
      subtitle: Text(
        summary,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: quietText(theme.colorScheme),
        ),
      ),
      trailing: const Icon(AppIcons.chevronRight, size: AppIconSize.inline),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => UpdateProxyDialog(prefs: prefs),
      ),
    );
  }
}

class UpdateProxyDialog extends StatefulWidget {
  const UpdateProxyDialog({super.key, required this.prefs});

  final AppPrefs prefs;

  @override
  State<UpdateProxyDialog> createState() => _UpdateProxyDialogState();
}

class _UpdateProxyDialogState extends State<UpdateProxyDialog> {
  late final _saved = widget.prefs.updateProxy;
  late final _address = TextEditingController(text: _saved.display);
  late UpdateProxyMode _mode = _saved.mode;
  bool _touched = false;
  bool _saving = false;
  bool _saveFailed = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  /// Only an unchanged masked address can reuse the original credentials.
  /// Editing the host, port or user must never send a password elsewhere.
  UpdateProxy get _choice => switch (_mode) {
    UpdateProxyMode.environment => const UpdateProxy.environment(),
    UpdateProxyMode.direct => const UpdateProxy.direct(),
    UpdateProxyMode.custom
        when _saved.mode == UpdateProxyMode.custom &&
            _address.text.trim() == _saved.display =>
      _saved,
    UpdateProxyMode.custom => UpdateProxy.custom(_address.text.trim()),
  };

  Future<void> _save() async {
    if (_saving) return;
    final choice = _choice;
    if (!choice.valid) {
      setState(() => _touched = true);
      return;
    }
    setState(() => _saving = true);
    final saved = await widget.prefs.setUpdateProxy(choice);
    if (!mounted) return;
    if (saved && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _saveFailed = !saved;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final custom = _mode == UpdateProxyMode.custom;
    final scaler = MediaQuery.textScalerOf(context);
    final invalid = custom && _touched && !_choice.valid;
    final canSave = !_saving && (!custom || _address.text.trim().isNotEmpty);
    final modes = GlassSegmented<UpdateProxyMode>(
      key: const Key('update-proxy-mode'),
      selected: _mode,
      onChanged: (mode) => setState(() {
        _mode = mode;
        _saveFailed = false;
      }),
      segments: [
        GlassSegment(
          key: const Key('update-proxy-environment'),
          value: UpdateProxyMode.environment,
          label: l10n.updateProxyEnvironment,
        ),
        GlassSegment(
          key: const Key('update-proxy-direct'),
          value: UpdateProxyMode.direct,
          label: l10n.updateProxyDirect,
        ),
        GlassSegment(
          key: const Key('update-proxy-custom'),
          value: UpdateProxyMode.custom,
          label: l10n.updateProxyCustom,
        ),
      ],
    );
    final dialog = AlertDialog(
      key: const Key('update-proxy-dialog'),
      scrollable: true,
      title: Text(l10n.updateProxy),
      content: SizedBox(
        width: scaler.scale(440).clamp(440.0, 640.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.updateProxyHelp, style: muted),
            const SizedBox(height: 16),
            // AlertDialog measures intrinsic height, which the segment's
            // LayoutBuilder cannot provide. Use its scaled control height.
            SizedBox(height: scaler.scale(modes.height), child: modes),
            const SizedBox(height: 16),
            if (custom && _saving)
              // Keep the masked address visible without switching the
              // active editor to a read-only accessibility field on macOS.
              Text(_choice.display, style: mono(fontSize: 13))
            else if (custom)
              Focus(
                onFocusChange: (focused) {
                  if (!focused && _address.text.trim().isNotEmpty) {
                    setState(() => _touched = true);
                  }
                },
                child: TextField(
                  key: const Key('update-proxy-address'),
                  controller: _address,
                  autofocus: true,
                  style: mono(fontSize: 13),
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  onChanged: (_) => setState(() => _saveFailed = false),
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(
                    labelText: l10n.updateProxyAddress,
                    hintText: '127.0.0.1:10811',
                    helperText: l10n.updateProxyAddressHelp,
                    helperMaxLines: 6,
                    errorMaxLines: 3,
                    errorText: !invalid
                        ? null
                        : _address.text.contains(UpdateProxy.mask)
                        ? l10n.updateProxyReenter
                        : l10n.updateProxyInvalid,
                  ),
                ),
              )
            else ...[
              Text(
                _mode == UpdateProxyMode.environment
                    ? l10n.updateProxyEnvironmentHelp
                    : l10n.updateProxyDirectHelp,
                style: muted,
              ),
              if (_saved.mode == UpdateProxyMode.custom) ...[
                const SizedBox(height: 8),
                Text(l10n.updateProxyRemove, style: muted),
              ],
            ],
            if (_saveFailed)
              Text(
                l10n.updateProxySaveFailed,
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('update-proxy-save'),
          onPressed: canSave ? _save : null,
          child: Text(l10n.save),
        ),
      ],
    );
    return PopScope(
      canPop: !_saving,
      child: AbsorbPointer(absorbing: _saving, child: dialog),
    );
  }
}
