import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/widgets/keycap.dart';
import 'package:material_ui/material_ui.dart';

/// Whether shortcuts are written with a Mac's symbols.
bool get macShortcuts => defaultTargetPlatform != TargetPlatform.windows;

/// Why the keys pressed were not taken: [keys] names them, or is null for
/// a key the system cannot register.
typedef RefusedKeys = ({String? keys});

/// The shortcut as keycaps with a button to change it, or while it is being
/// changed, a box that takes the next keys pressed.
class ShortcutRecorder extends StatefulWidget {
  const ShortcutRecorder({
    super.key,
    required this.shortcut,
    required this.recording,
    required this.onRecording,
    required this.onRecorded,
    required this.onRefused,
  });

  final Shortcut shortcut;
  final bool recording;

  /// Starts or cancels the recording. The parent lets go of the shortcut
  /// meanwhile, or the keys would open the popup.
  final ValueChanged<bool> onRecording;
  final ValueChanged<Shortcut> onRecorded;
  final ValueChanged<RefusedKeys> onRefused;

  @override
  State<ShortcutRecorder> createState() => _ShortcutRecorderState();
}

class _ShortcutRecorderState extends State<ShortcutRecorder> {
  final _focus = FocusNode(debugLabel: 'shortcut recorder');

  @override
  void didUpdateWidget(ShortcutRecorder old) {
    super.didUpdateWidget(old);
    if (widget.recording && !old.recording) _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (event is! KeyDownEvent || _modifiers.contains(key)) {
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final pressed = Shortcut(
      key: _codes[event.physicalKey] ?? '',
      control: keyboard.isControlPressed,
      option: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      command: keyboard.isMetaPressed,
    );
    if (key == LogicalKeyboardKey.escape) {
      widget.onRecording(false);
    } else if (pressed.key.isEmpty) {
      widget.onRefused((keys: null));
    } else if (!pressed.valid) {
      widget.onRefused((keys: pressed.label(mac: macShortcuts)));
    } else {
      widget.onRecorded(pressed);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    if (!widget.recording) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: KeyChord(
              widget.shortcut.labels(mac: macShortcuts),
              mac: macShortcuts,
            ),
          ),
          const SizedBox(width: 14),
          OutlinedButton(
            key: const Key('translate-change-shortcut'),
            onPressed: () => widget.onRecording(true),
            child: Text(l10n.translateChange),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            onKeyEvent: _onKey,
            // The keys pressed in another app are not meant for this box.
            onFocusChange: (focused) {
              if (!focused && widget.recording) widget.onRecording(false);
            },
            child: Semantics(
              liveRegion: true,
              child: Container(
                key: const Key('translate-recorder'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(kFieldRadius),
                  border: Border.all(color: scheme.onSurface, width: 1.5),
                ),
                child: Text(
                  l10n.translatePress,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        TextButton(
          key: const Key('translate-cancel-shortcut'),
          onPressed: () => widget.onRecording(false),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}

final _modifiers = {
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.fn,
};

/// The keys Rust can name to the system (`shortcut.rs`), by place.
final _codes = <PhysicalKeyboardKey, String>{
  PhysicalKeyboardKey.backquote: 'Backquote',
  PhysicalKeyboardKey.minus: 'Minus',
  PhysicalKeyboardKey.equal: 'Equal',
  PhysicalKeyboardKey.bracketLeft: 'BracketLeft',
  PhysicalKeyboardKey.bracketRight: 'BracketRight',
  PhysicalKeyboardKey.backslash: 'Backslash',
  PhysicalKeyboardKey.semicolon: 'Semicolon',
  PhysicalKeyboardKey.quote: 'Quote',
  PhysicalKeyboardKey.comma: 'Comma',
  PhysicalKeyboardKey.period: 'Period',
  PhysicalKeyboardKey.slash: 'Slash',
  PhysicalKeyboardKey.space: 'Space',
  // Letters, digits and F1 to F12 follow one another in USB's own order.
  for (var i = 0; i < 26; i++)
    PhysicalKeyboardKey(PhysicalKeyboardKey.keyA.usbHidUsage + i):
        'Key${String.fromCharCode(0x41 + i)}',
  for (var i = 0; i < 10; i++)
    PhysicalKeyboardKey(PhysicalKeyboardKey.digit1.usbHidUsage + i):
        'Digit${(i + 1) % 10}',
  for (var i = 0; i < 12; i++)
    PhysicalKeyboardKey(PhysicalKeyboardKey.f1.usbHidUsage + i): 'F${i + 1}',
};
