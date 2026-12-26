import 'dart:async';

import 'package:flutter/services.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/popup/popup_foot.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Where the user types, with the clipboard offered under it. Enter sends
/// the box, or the clipboard while the box is empty.
class PopupInput extends StatefulWidget {
  const PopupInput({super.key, required this.popup, required this.strips});

  final PopupController popup;

  /// What is said over the box, which scrolls with it in a low window.
  final List<Widget> strips;

  @override
  State<PopupInput> createState() => _PopupInputState();
}

final _whitespace = RegExp(r'\s+');

class _PopupInputState extends State<PopupInput> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'translator input');
  late bool _wasEmpty;

  PopupController get _popup => widget.popup;
  bool get _empty => _text.text.trim().isEmpty;
  bool get _offers => _popup.clipboard != null || _popup.clipboardAsks;

  @override
  void initState() {
    super.initState();
    // Stopped while waiting: the text is still what the user typed.
    _text.text = _popup.source;
    _wasEmpty = _empty;
    _text.addListener(_onText);
    // Asked for rather than an autofocus, which leaves the keyboard with
    // the plate around it.
    _focus.requestFocus();
  }

  /// The view shows only whether there is text, so typing rebuilds it when
  /// that changes and not at every letter.
  void _onText() {
    final empty = _empty;
    if (empty != _wasEmpty) setState(() => _wasEmpty = empty);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_empty) {
      _popup.submit(_text.text);
    } else if (_offers) {
      unawaited(_popup.useClipboard());
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final keyboard = HardwareKeyboard.instance;
    if (!enter ||
        keyboard.isShiftPressed ||
        // The input method takes this Enter for the word being composed.
        _text.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _submit();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enter = popupOnWindows ? 'Enter' : '↵';
    final keys = mono(
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
      color: quietText(scheme),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...widget.strips,
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _onKey,
                    child: TextField(
                      key: const Key('popup-input'),
                      controller: _text,
                      focusNode: _focus,
                      // The pin and the languages leave the keyboard here.
                      onTapOutside: (_) {},
                      minLines: 3,
                      maxLines: 8,
                      style: theme.textTheme.bodyMedium,
                      decoration: InputDecoration(
                        hintText: l10n.translatePlaceholder,
                      ),
                    ),
                  ),
                ),
                if (_offers)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                    child: Material(
                      color: softWash(scheme),
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const Key('popup-clipboard'),
                        mouseCursor: clickable,
                        onTap: _popup.useClipboard,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              Icon(
                                AppIcons.clipboard,
                                size: AppIconSize.inline,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _popup.clipboard == null
                                      ? l10n.translateClipboardAsk
                                      : l10n.translateClipboard(
                                          _preview(_popup.clipboard!),
                                        ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                              if (_empty) ...[
                                const SizedBox(width: 8),
                                Text(enter, style: keys),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        PopupFoot(
          popup: _popup,
          actions: [
            FilledButton(
              key: const Key('popup-translate'),
              onPressed: _empty ? null : _submit,
              child: KeyedLabel(
                label: l10n.translateAction,
                keys: _empty ? '' : enter,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// One line's worth, whatever the clipboard holds.
  static String _preview(String text) {
    final start = text.length > 200 ? text.substring(0, 200) : text;
    return start.replaceAll(_whitespace, ' ').trim();
  }
}
