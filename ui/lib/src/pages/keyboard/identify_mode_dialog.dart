import 'dart:async';

import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, PhysicalKeyboardKey;
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/keycap.dart';
import 'package:material_ui/material_ui.dart';

/// Find a keyboard's Mac/Windows mode with one key press: its mapping is
/// lifted, the user presses the key beside the space bar, and the key it
/// sends says the mode (Command: Mac, Option/Alt: Windows).
Future<void> identifyKeyboardMode(
  BuildContext context,
  AppStore store,
  DeviceEntry device,
) async {
  final found = await showDialog<Layout>(
    context: context,
    builder: (c) => IdentifyModeDialog(store: store, device: device),
  );
  if (found == null) return;
  await store.setKeyboardLayout(
    device,
    found == Layout.mac ? LayoutChoice.mac : LayoutChoice.pc,
  );
}

/// The mode a key beside the space bar reveals: Command on a keyboard in
/// Mac mode, Option (Alt) in Windows mode; null for any other key.
Layout? modeFromKey(PhysicalKeyboardKey key) {
  if (key == PhysicalKeyboardKey.metaLeft ||
      key == PhysicalKeyboardKey.metaRight) {
    return Layout.mac;
  }
  if (key == PhysicalKeyboardKey.altLeft ||
      key == PhysicalKeyboardKey.altRight) {
    return Layout.pc;
  }
  return null;
}

/// Asks for the key beside the space bar while the keyboard is unmapped,
/// and closes with the mode it reveals. The mapping comes back however the
/// dialog ends (and Rust restores it after 20 s should the app vanish).
class IdentifyModeDialog extends StatefulWidget {
  const IdentifyModeDialog({
    super.key,
    required this.store,
    required this.device,
  });

  final AppStore store;
  final DeviceEntry device;

  @override
  State<IdentifyModeDialog> createState() => _IdentifyModeDialogState();
}

class _IdentifyModeDialogState extends State<IdentifyModeDialog> {
  bool _listening = false;
  bool _probing = false;
  bool _timedOut = false;
  bool _wrongKey = false;
  Layout? _found;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    unawaited(_start());
  }

  Future<void> _start() async {
    setState(() {
      _timedOut = false;
      _wrongKey = false;
    });
    _probing = await widget.store.beginLayoutProbe(widget.device.id);
    if (!mounted) return;
    if (!_probing) {
      Navigator.of(context).pop();
      return;
    }
    // The HID thread lifts the mapping a moment after the call returns.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    setState(() => _listening = true);
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || _found != null) return;
      setState(() {
        _listening = false;
        _timedOut = true;
      });
      unawaited(_end());
    });
  }

  bool _onKey(KeyEvent event) {
    if (!_listening || _found != null || event is! KeyDownEvent) {
      return false;
    }
    final mode = modeFromKey(event.physicalKey);
    if (mode == null) {
      setState(() => _wrongKey = true);
      return true;
    }
    _timeout?.cancel();
    setState(() {
      _found = mode;
      _listening = false;
    });
    unawaited(_finish(mode));
    return true;
  }

  Future<void> _finish(Layout mode) async {
    await _end();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) Navigator.of(context).pop(mode);
  }

  Future<void> _end() async {
    if (!_probing) return;
    _probing = false;
    await widget.store.endLayoutProbe();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _timeout?.cancel();
    unawaited(_end());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final found = _found;
    final String body;
    if (found != null) {
      body = found == Layout.mac
          ? l10n.identifyFoundMac
          : l10n.identifyFoundWindows;
    } else if (_timedOut) {
      body = l10n.identifyTimeout;
    } else if (_wrongKey) {
      body = l10n.identifyWrongKey;
    } else {
      body = l10n.identifyPrompt(widget.device.name);
    }
    return AlertDialog(
      key: const Key('identify-mode'),
      icon: Icon(AppIcons.keyboardLarge, color: scheme.onSurfaceVariant),
      title: Text(l10n.identifyTitle(widget.device.name)),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              body,
              key: const Key('identify-mode-body'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Keycap('Ctrl'),
                const SizedBox(width: 6),
                Keycap(found == Layout.mac ? '⌥' : '?'),
                const SizedBox(width: 6),
                Keycap(
                  found == null
                      ? '?'
                      : found == Layout.mac
                      ? '⌘'
                      : 'Alt',
                ),
                const SizedBox(width: 6),
                const Keycap('            '),
              ],
            ),
          ],
        ),
      ),
      actions: [
        if (_timedOut)
          TextButton(
            key: const Key('identify-mode-retry'),
            onPressed: _start,
            child: Text(l10n.identifyRetry),
          ),
        TextButton(
          key: const Key('identify-mode-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}
