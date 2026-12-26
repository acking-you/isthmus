import 'dart:async';

import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/translate/app_picker.dart';
import 'package:isthmus_ui/src/pages/translate/exception_chip.dart';
import 'package:isthmus_ui/src/pages/translate/translate_note.dart';
import 'package:isthmus_ui/src/pages/translate/translate_row.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/shortcut_recorder.dart';
import 'package:isthmus_ui/src/translate/translator_runner.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The popup and its shortcut: the switch, the keys, what to do when
/// another app already uses them, and the apps the shortcut is left to.
class PopupCard extends StatefulWidget {
  const PopupCard({super.key, required this.store, required this.status});

  final TranslateStore store;
  final TranslateStatus status;

  @override
  State<PopupCard> createState() => _PopupCardState();
}

class _PopupCardState extends State<PopupCard> {
  bool _recording = false;
  RefusedKeys? _refused;

  TranslateStore get _store => widget.store;

  @override
  void dispose() {
    if (_recording) _store.pause(false);
    super.dispose();
  }

  void _record(bool on) {
    if (on == _recording) return;
    setState(() {
      _recording = on;
      _refused = null;
    });
    _store.pause(on);
  }

  void _use(Shortcut shortcut) {
    _record(false);
    unawaited(_store.update((s) => s.withShortcut(shortcut)));
  }

  Future<void> _addApp() async {
    final apps = _store.apps();
    final picked = await showDialog<TranslateApp>(
      context: context,
      builder: (_) => AppPicker(apps: apps, status: widget.status),
    );
    if (picked != null) {
      await _store.update((s) => s.withExceptions([picked]));
    }
  }

  /// What is wrong with the shortcut, if anything.
  String? _warning(AppLocalizations l10n) {
    final settings = widget.status.settings;
    final keys = settings.shortcut.label(mac: macShortcuts);
    if (_refused case final refused?) {
      return refused.keys == null
          ? l10n.translateKeyUnusable
          : l10n.translateNeedsModifier(
              refused.keys!,
              macShortcuts ? 'Command' : 'Win',
            );
    }
    if (!settings.enabled || _recording) return null;
    if (_store.shortcut == ShortcutState.taken) {
      return l10n.translateShortcutTaken(keys);
    }
    // The input service rewrites it before the system sees it.
    if (hasInputPages &&
        settings.shortcut == const Shortcut(key: 'KeyD', option: true)) {
      return l10n.translateShortcutAddressBar(keys);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final status = widget.status;
    final settings = status.settings;
    final standard = settings.shortcut == Shortcut.standard;
    final warning = _warning(l10n);
    final names = {
      for (final app in settings.exceptions)
        TranslateSettings.exceptionLabel(app),
    };
    return GroupCard(
      title: l10n.translateEnable,
      icon: AppIcons.translate,
      trailing: Switch(
        key: const Key('translate-enabled'),
        value: settings.enabled,
        onChanged: (on) => _store.update((s) => s.withEnabled(on)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietText(l10n.translateEnableHint),
          const SizedBox(height: 6),
          TranslateRow(
            title: l10n.translateShortcut,
            hint: !standard
                ? null
                : macShortcuts
                ? l10n.translateShortcutMac
                : l10n.translateShortcutWindows,
            child: ShortcutRecorder(
              shortcut: settings.shortcut,
              recording: _recording,
              onRecording: _record,
              onRecorded: _use,
              onRefused: (keys) => setState(() => _refused = keys),
            ),
          ),
          if (warning != null)
            TranslateNote(
              key: const Key('translate-shortcut-warning'),
              color: cautionColor(scheme),
              text: warning,
              actions: [
                if (!_recording)
                  FilledButton(
                    key: const Key('translate-another'),
                    onPressed: () => _record(true),
                    child: Text(l10n.translateAnother),
                  ),
                if (!standard)
                  OutlinedButton(
                    key: const Key('translate-use-default'),
                    onPressed: () => _use(Shortcut.standard),
                    child: Text(l10n.translateUseDefault),
                  ),
              ],
            )
          else if (standard && settings.enabled && !settings.vscodeAsked)
            TranslateNote(
              text: l10n.translateTakeover('VS Code'),
              actions: [
                OutlinedButton(
                  key: const Key('translate-leave-vscode'),
                  onPressed: () => _store.update(
                    (s) => s.withExceptions([
                      for (final id in status.codeEditors)
                        (id: id, name: 'VS Code'),
                    ]).withVscodeAsked(),
                  ),
                  child: Text(l10n.translateLeaveIt('VS Code')),
                ),
                TextButton(
                  key: const Key('translate-keep-vscode'),
                  onPressed: () => _store.update((s) => s.withVscodeAsked()),
                  child: Text(l10n.translateKeepShortcut),
                ),
              ],
            ),
          TranslateRow(
            title: l10n.translateExceptions,
            hint: l10n.translateExceptionsHint,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (settings.remoteDesktops)
                  ExceptionChip(
                    key: const Key('translate-except-remote'),
                    name: l10n.translateRemoteDesktops,
                    onRemove: () =>
                        _store.update((s) => s.withRemoteDesktops(false)),
                  ),
                for (final name in names)
                  ExceptionChip(
                    key: Key('translate-except-$name'),
                    name: name,
                    onRemove: () =>
                        _store.update((s) => s.withoutException(name)),
                  ),
                if (!settings.remoteDesktops)
                  OutlinedButton.icon(
                    key: const Key('translate-add-remote'),
                    onPressed: () =>
                        _store.update((s) => s.withRemoteDesktops(true)),
                    icon: const Icon(AppIcons.add, size: AppIconSize.inline),
                    label: Text(l10n.translateRemoteDesktops),
                  ),
                OutlinedButton(
                  key: const Key('translate-add-app'),
                  onPressed: _addApp,
                  child: Text(l10n.translateAddApp),
                ),
              ],
            ),
          ),
          if (_store.runner != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  key: const Key('translate-open'),
                  onPressed: _store.openPopup,
                  icon: const Icon(
                    AppIcons.translate,
                    size: AppIconSize.inline,
                  ),
                  label: Text(l10n.translateTry),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
