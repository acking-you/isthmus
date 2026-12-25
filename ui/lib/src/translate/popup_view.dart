/// The popup as it is drawn: one glass plate with a header, the text, the
/// translation or what stands in its way, and the actions.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/language_names.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// Windows rounds and shadows a popup's corners itself; on a Mac the window
/// is clear and the plate brings its own.
bool get _windows => defaultTargetPlatform == TargetPlatform.windows;

const double _pad = 18;

/// The popup's content. It tells the window how tall it is after each
/// layout, and scrolls the translation once the window cannot grow.
class PopupView extends StatefulWidget {
  const PopupView({super.key, required this.controller});

  final PopupController controller;

  @override
  State<PopupView> createState() => _PopupViewState();
}

class _PopupViewState extends State<PopupView> {
  final _focus = FocusNode(debugLabel: 'translator popup');
  bool _menu = false;
  int _session = -1;

  /// What is selected in the translation, for the copy keys.
  String _selected = '';

  /// What the window was last told, and how often it had been put up then.
  (int, double)? _told;
  double _height = 0;

  PopupController get _popup => widget.controller;

  @override
  void initState() {
    super.initState();
    _popup.addListener(_onChange);
  }

  @override
  void dispose() {
    _popup.removeListener(_onChange);
    _focus.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {
      if (_popup.session != _session) {
        _session = _popup.session;
        _menu = false;
      }
      if (_popup.output.isEmpty) _selected = '';
      if (_popup.phase != PopupPhase.input && !_focus.hasFocus) {
        _focus.requestFocus();
      }
    });
    // The window may be up again without the content having changed.
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
  }

  void _onHeight(double height) {
    _height = height;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tell());
  }

  void _tell() {
    if (!mounted || _popup.room == 0 || _height == 0) return;
    final now = (_popup.shows, _height);
    if (now == _told) return;
    _told = now;
    unawaited(_popup.host.resize(_height));
  }

  void _escape() {
    if (_menu) {
      setState(() => _menu = false);
    } else {
      unawaited(_popup.close());
    }
  }

  void _copy() {
    if (_selected.isNotEmpty) {
      unawaited(_popup.copy(_selected));
    } else if (_popup.phase == PopupPhase.done) {
      unawaited(_popup.copy());
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plate = _windows
        ? const RoundedRectangleBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kCardRadius),
            side: BorderSide(color: scheme.outlineVariant),
          );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
        SingleActivator(
          LogicalKeyboardKey.enter,
          meta: !_windows,
          control: _windows,
        ): () =>
            unawaited(_popup.replace()),
      },
      child: Actions(
        // The copy keys reach this from the plate and from the translation:
        // its selection when there is one, and otherwise all of it. The
        // input box copies and cuts for itself.
        actions: {
          if (_popup.phase != PopupPhase.input)
            CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
              onInvoke: (_) => _copy(),
            ),
        },
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: 0,
            maxHeight: _popup.room == 0 ? double.infinity : _popup.room,
            child: _MeasuredHeight(
              onHeight: _onHeight,
              child: Material(
                key: const Key('translator-popup'),
                color: floatingSurface(scheme),
                shape: plate,
                clipBehavior: Clip.antiAlias,
                child: _popup.phase == PopupPhase.closed
                    ? const SizedBox(width: double.infinity, height: 1)
                    : _content(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final popup = _popup;
    final phase = popup.phase;
    final failure = popup.failure;
    final output = popup.output;
    final app = popup.takenFrom;
    final takeover = app == null
        ? null
        : _TakeoverStrip(popup: popup, app: app);
    final notice = switch (phase) {
      PopupPhase.confirm => _confirmNotice(context, popup),
      PopupPhase.failed when failure != null => _failureNotice(
        context,
        popup,
        failure,
      ),
      _ => null,
    };
    return Stack(
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(
              popup: popup,
              menuOpen: _menu,
              onMenu: () => setState(() => _menu = !_menu),
            ),
            if (phase == PopupPhase.input) ...[
              Flexible(
                child: _Input(
                  key: ValueKey(popup.session),
                  popup: popup,
                  strips: [
                    ?takeover,
                    if (popup.needsPermission) _PermissionStrip(popup: popup),
                  ],
                ),
              ),
            ] else if (notice != null) ...[
              // Where there is little room, all of it can be scrolled to.
              Flexible(
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?takeover,
                      _Source(popup.source),
                      if (output.isNotEmpty)
                        _Output(
                          text: output,
                          writing: false,
                          onSelected: (text) => _selected = text,
                        ),
                      notice,
                    ],
                  ),
                ),
              ),
              _Actions(popup: popup),
            ] else ...[
              if (takeover == null)
                _Source(popup.source)
              else
                // The question gives way to the translation and the actions.
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [takeover, _Source(popup.source)],
                    ),
                  ),
                ),
              if (phase == PopupPhase.starting || phase == PopupPhase.waiting)
                _Waiting(popup: popup),
              if (output.isNotEmpty)
                Flexible(
                  child: _Output(
                    text: output,
                    writing: phase == PopupPhase.streaming,
                    onSelected: (text) => _selected = text,
                  ),
                ),
              if (phase == PopupPhase.done && popup.replaceFailed)
                _Hint(context.l10n.translateReplaceFailed)
              else if (phase == PopupPhase.done && failure != null)
                _Hint(context.l10n.translateTruncated),
              _Actions(popup: popup),
            ],
          ],
        ),
        if (_menu) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _menu = false),
            ),
          ),
          // Not positioned, so the window grows when the menu is taller.
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 48, 10, 10),
            child: _LanguageMenu(
              popup: popup,
              onPicked: (language) {
                setState(() => _menu = false);
                popup.choose(language);
              },
            ),
          ),
        ],
      ],
    );
  }
}

// --- The header.

/// The direction, the pin and the way out. Its empty space moves the window.
class _Header extends StatelessWidget {
  const _Header({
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
                      child: _DirectionButton(
                        popup: popup,
                        expanded: menuOpen,
                        onTap: onMenu,
                      ),
                    ),
                    if (chosen != null) ...[
                      const SizedBox(width: 6),
                      _KeepButton(popup: popup),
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

class _DirectionButton extends StatelessWidget {
  const _DirectionButton({
    required this.popup,
    required this.expanded,
    required this.onTap,
  });

  final PopupController popup;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall!.copyWith(
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      color: scheme.onSurface,
    );
    final chosen = popup.chosen;
    final direction = popup.phase == PopupPhase.input
        ? null
        : popup.translation?.direction;
    final from = direction == null
        ? null
        : direction.mixed
        ? l10n.translateMainly(languageName(l10n, direction.source))
        : languageName(l10n, direction.source);
    final to = languageName(
      l10n,
      direction?.target ?? chosen ?? Language.unknown,
    );
    return Semantics(
      expanded: expanded,
      child: Material(
        color: softWash(scheme),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('popup-direction'),
          mouseCursor: clickable,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chosen == null) ...[
                  Text(
                    l10n.translateAuto,
                    style: style.copyWith(color: quietText(scheme)),
                  ),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    from ?? (chosen == null ? l10n.translateBoth : to),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(
                      color: from == null ? null : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (from != null) ...[
                  const SizedBox(width: 6),
                  Icon(AppIcons.into, size: 13, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      to,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                ],
                const SizedBox(width: 5),
                Icon(
                  AppIcons.chevronDown,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether the picked language is for this text or for every one.
class _KeepButton extends StatelessWidget {
  const _KeepButton({required this.popup});

  final PopupController popup;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final kept = popup.kept;
    return Tooltip(
      message: l10n.translateKeepHint,
      child: Semantics(
        toggled: kept,
        child: Material(
          color: kept ? scheme.primary : Colors.transparent,
          shape: StadiumBorder(
            side: BorderSide(color: kept ? scheme.primary : scheme.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('popup-keep'),
            mouseCursor: clickable,
            onTap: popup.toggleKept,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(
                kept ? l10n.translateAlways : l10n.translateOnce,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: kept ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The automatic rule, and the languages to pick instead of it.
class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu({required this.popup, required this.onPicked});

  final PopupController popup;
  final ValueChanged<Language?> onPicked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chosen = popup.chosen;
    final direction = popup.phase == PopupPhase.input
        ? null
        : popup.translation?.direction;
    // The language the text is already in is no use, unless it is mixed.
    final offered = [
      for (final language in Language.targets)
        if (direction == null ||
            direction.mixed ||
            language != direction.source ||
            language == chosen)
          language,
    ];
    Widget item(Language? language, Widget child) => InkWell(
      key: Key('popup-into-${language?.name ?? 'auto'}'),
      mouseCursor: clickable,
      borderRadius: BorderRadius.circular(kControlRadius),
      onTap: () => onPicked(language),
      child: Ink(
        decoration: BoxDecoration(
          color: language == chosen ? softWash(scheme) : null,
          borderRadius: BorderRadius.circular(kControlRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: child,
        ),
      ),
    );
    final style = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12.5,
      color: scheme.onSurface,
    );
    final quiet = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11.5,
      color: quietText(scheme),
    );
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(236).clamp(236, 420),
      child: Material(
        color: floatingSurface(scheme),
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.4),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kMenuRadius),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              item(
                null,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.translateAutoItem,
                      style: style?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(l10n.translateAutoItemHint, style: quiet),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Divider(height: 1),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 3, 10, 3),
                child: Text(l10n.translateThisTime, style: quiet),
              ),
              for (var i = 0; i < offered.length; i += 2)
                Row(
                  children: [
                    for (final language in [
                      offered[i],
                      offered.elementAtOrNull(i + 1),
                    ])
                      Expanded(
                        child: language == null
                            ? const SizedBox.shrink()
                            : item(
                                language,
                                Text(
                                  languageName(l10n, language),
                                  style: style,
                                ),
                              ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// --- Strips over the text.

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

class _TakeoverStrip extends StatelessWidget {
  const _TakeoverStrip({required this.popup, required this.app});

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

class _PermissionStrip extends StatelessWidget {
  const _PermissionStrip({required this.popup});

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

// --- The text.

/// Where the user types, with the clipboard offered under it. Enter sends
/// the box, or the clipboard while the box is empty.
class _Input extends StatefulWidget {
  const _Input({super.key, required this.popup, required this.strips});

  final PopupController popup;

  /// What is said over the box, which scrolls with it in a low window.
  final List<Widget> strips;

  @override
  State<_Input> createState() => _InputState();
}

class _InputState extends State<_Input> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'translator input');

  PopupController get _popup => widget.popup;
  bool get _empty => _text.text.trim().isEmpty;
  bool get _offers => _popup.clipboard != null || _popup.clipboardAsks;

  @override
  void initState() {
    super.initState();
    // Stopped while waiting: the text is still what the user typed.
    _text.text = _popup.source;
    _text.addListener(() => setState(() {}));
    // Asked for rather than an autofocus, which leaves the keyboard with
    // the plate around it.
    _focus.requestFocus();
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
    final enter = _windows ? 'Enter' : '↵';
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
        _Foot(
          popup: _popup,
          actions: [
            FilledButton(
              key: const Key('popup-translate'),
              onPressed: _empty ? null : _submit,
              child: _Keyed(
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
    return start.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

/// The original, two lines of it.
class _Source extends StatelessWidget {
  const _Source(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(_pad, 4, _pad, 12),
          child: Text(
            // Two lines never show more, and a book takes long to lay out.
            text.length > 400 ? text.substring(0, 400) : text,
            key: const Key('popup-source'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              height: 1.55,
              color: quietText(theme.colorScheme),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: _pad),
          child: Divider(height: 1),
        ),
      ],
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.popup});

  final PopupController popup;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final starting = popup.phase == PopupPhase.starting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_pad, 16, _pad, 14),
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

/// The translation, with a caret in the signal colour while it is written.
class _Output extends StatelessWidget {
  const _Output({
    required this.text,
    required this.writing,
    required this.onSelected,
  });

  final String text;
  final bool writing;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 300),
      child: Scrollbar(
        child: SingleChildScrollView(
          primary: true,
          padding: const EdgeInsets.fromLTRB(_pad, 14, _pad, 12),
          child: SizedBox(
            width: double.infinity,
            child: SelectionArea(
              onSelectionChanged: (content) =>
                  onSelected(content?.plainText ?? ''),
              child: Text.rich(
                key: const Key('popup-output'),
                TextSpan(
                  text: text,
                  children: [
                    if (writing)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          width: 2,
                          height: 17,
                          margin: const EdgeInsets.only(left: 2),
                          decoration: BoxDecoration(
                            color: signalColor(theme.colorScheme),
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                  ],
                ),
                style: theme.textTheme.bodyLarge?.copyWith(height: 1.7),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A quiet line under the translation.
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, 8),
      child: Row(
        children: [
          StatusDot(color: cautionColor(theme.colorScheme)),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- What stands in the way.

typedef _NoticeAction = ({String label, VoidCallback run});

class _Notice extends StatelessWidget {
  const _Notice({
    required this.title,
    required this.body,
    required this.primary,
    required this.secondary,
    this.error = false,
  });

  final String title;
  final String body;
  final _NoticeAction primary;
  final _NoticeAction secondary;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = error ? scheme.error : cautionColor(scheme);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_pad, 16, _pad, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.13),
              shape: BoxShape.circle,
            ),
            child: Icon(AppIcons.error, size: AppIconSize.button, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 14.5),
                  ),
                ),
                if (body.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    body,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      key: const Key('popup-notice-primary'),
                      onPressed: primary.run,
                      child: Text(primary.label),
                    ),
                    OutlinedButton(
                      key: const Key('popup-notice-secondary'),
                      onPressed: secondary.run,
                      child: Text(secondary.label),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _confirmNotice(BuildContext context, PopupController popup) {
  final l10n = context.l10n;
  return _Notice(
    title: l10n.translateLongTitle(popup.source.length),
    body: l10n.translateLongBody,
    primary: (label: l10n.translateLongAll, run: popup.translateAll),
    secondary: (
      label: l10n.translateLongStart(PopupController.beginning),
      run: popup.translateBeginning,
    ),
  );
}

Widget _failureNotice(
  BuildContext context,
  PopupController popup,
  TranslateFailure failure,
) {
  final l10n = context.l10n;
  final retry = (label: l10n.translateTryAgain, run: popup.retry);
  _NoticeAction settings(String label) =>
      (label: label, run: () => unawaited(popup.openSettings()));
  final server = serverName(popup.translation, failure);
  final status = failure.status ?? 0;
  final gatewayStopped =
      failure.kind == TranslateFailureKind.network &&
      popup.output.isEmpty &&
      popup.canStartLiftgate;
  final (title, body, primary, secondary, error) = switch (failure.kind) {
    TranslateFailureKind.network when gatewayStopped => (
      l10n.translateStoppedTitle,
      l10n.translateStoppedBody,
      (label: l10n.translateStart, run: popup.startLiftgate),
      settings(l10n.translateOpenSettings),
      false,
    ),
    TranslateFailureKind.notConfigured => (
      l10n.translateNoServiceTitle,
      l10n.translateNoServiceBody,
      settings(l10n.translateOpenSettings),
      (label: l10n.translateLookAgain, run: popup.retry),
      false,
    ),
    TranslateFailureKind.badKey => (
      l10n.translateBadKeyTitle,
      l10n.translateBadKeyBody(server),
      settings(l10n.translateChangeKey),
      retry,
      true,
    ),
    TranslateFailureKind.noResponses => (
      l10n.translateNoResponsesTitle,
      l10n.translateNoResponsesBody(server),
      settings(l10n.translateChangeUrl),
      retry,
      true,
    ),
    TranslateFailureKind.quota => (
      l10n.translateQuotaTitle,
      failure.detail.isEmpty ? l10n.translateQuotaBody(server) : failure.detail,
      settings(l10n.translateChangeModel),
      retry,
      false,
    ),
    TranslateFailureKind.network when popup.output.isNotEmpty => (
      l10n.translateBrokenTitle,
      l10n.translateNetworkBody,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.network => (
      l10n.translateNetworkTitle(server),
      l10n.translateNetworkBody,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.liftgate => (
      l10n.translateStartFailedTitle,
      failure.detail,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.refused || TranslateFailureKind.truncated => (
      l10n.translateRefusedTitle(server),
      failure.detail.isEmpty && status != 0
          ? l10n.translateRefusedBody(status)
          : failure.detail,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
    TranslateFailureKind.internal => (
      l10n.translateFailedTitle,
      failure.detail,
      retry,
      settings(l10n.translateOpenSettings),
      true,
    ),
  };
  return _Notice(
    title: title,
    body: body,
    primary: primary,
    secondary: secondary,
    error: error,
  );
}

// --- The actions.

/// Stop while it runs; again, replace and copy once there is something.
class _Actions extends StatefulWidget {
  const _Actions({required this.popup});

  final PopupController popup;

  @override
  State<_Actions> createState() => _ActionsState();
}

class _ActionsState extends State<_Actions> {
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
    return _Foot(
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
              child: _Keyed(
                label: l10n.translateReplace,
                keys: _windows ? 'Ctrl+Enter' : '⌘↵',
              ),
            ),
          if (popup.output.isNotEmpty)
            FilledButton(
              key: const Key('popup-copy'),
              onPressed: _copy,
              child: _Keyed(
                label: _copied == null
                    ? l10n.translateCopy
                    : l10n.translateCopied,
                keys: _windows ? 'Ctrl+C' : '⌘C',
              ),
            ),
        ],
      ],
    );
  }
}

/// Whether the text is so large that the actions need a line of their own.
bool _crowded(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.1;

/// A button's words with its keys beside them.
class _Keyed extends StatelessWidget {
  const _Keyed({required this.label, required this.keys});

  final String label;
  final String keys;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: Text(label, maxLines: 1)),
      if (keys.isNotEmpty && !_crowded(context)) ...[
        const SizedBox(width: 8),
        Opacity(
          opacity: 0.7,
          child: Text(
            keys,
            style: mono(fontSize: 11.5, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ],
  );
}

/// The service and its model, which open the settings, and the actions.
class _Foot extends StatelessWidget {
  const _Foot({required this.popup, required this.actions});

  final PopupController popup;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (label, color) = _service(l10n, scheme);
    final service = Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: l10n.translateServiceHint,
        child: InkWell(
          key: const Key('popup-service'),
          mouseCursor: clickable,
          borderRadius: BorderRadius.circular(999),
          onTap: popup.openSettings,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(color: color),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11.5,
                      color: quietText(scheme),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: _crowded(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                service,
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: actions,
                    ),
                  ),
              ],
            )
          : Row(
              children: [
                Expanded(child: service),
                for (final action in actions) ...[
                  const SizedBox(width: 6),
                  action,
                ],
              ],
            ),
    );
  }

  (String, Color) _service(AppLocalizations l10n, ColorScheme scheme) {
    final failure = popup.failure?.kind;
    if (failure == TranslateFailureKind.notConfigured) {
      return (l10n.translateNoService, scheme.outline);
    }
    final (server, model) = popup.service;
    final label = [server, model].where((part) => part.isNotEmpty).join(' · ');
    return (
      label.isEmpty ? l10n.translateNoService : label,
      switch (failure) {
        null || TranslateFailureKind.truncated =>
          popup.phase == PopupPhase.starting
              ? cautionColor(scheme)
              : label.isEmpty
              ? scheme.outline
              : successColor(scheme),
        TranslateFailureKind.quota => cautionColor(scheme),
        _ => scheme.error,
      },
    );
  }
}

/// Reports its child's height whenever a layout changes it.
class _MeasuredHeight extends SingleChildRenderObjectWidget {
  const _MeasuredHeight({required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasuredHeight(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasuredHeight renderObject,
  ) => renderObject.onHeight = onHeight;
}

class _RenderMeasuredHeight extends RenderProxyBox {
  _RenderMeasuredHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size.height == _last) return;
    _last = size.height;
    onHeight(size.height);
  }
}
