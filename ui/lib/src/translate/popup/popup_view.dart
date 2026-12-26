/// The popup as it is drawn: one glass plate with a header, the text, the
/// translation or what stands in its way, and the actions.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/metrics.dart';
import 'package:isthmus_ui/src/translate/popup/language_menu.dart';
import 'package:isthmus_ui/src/translate/popup/measured_height.dart';
import 'package:isthmus_ui/src/translate/popup/popup_actions.dart';
import 'package:isthmus_ui/src/translate/popup/popup_header.dart';
import 'package:isthmus_ui/src/translate/popup/popup_hint.dart';
import 'package:isthmus_ui/src/translate/popup/popup_input.dart';
import 'package:isthmus_ui/src/translate/popup/popup_metrics.dart';
import 'package:isthmus_ui/src/translate/popup/popup_notice.dart';
import 'package:isthmus_ui/src/translate/popup/popup_output.dart';
import 'package:isthmus_ui/src/translate/popup/popup_source.dart';
import 'package:isthmus_ui/src/translate/popup/popup_strips.dart';
import 'package:isthmus_ui/src/translate/popup/popup_waiting.dart';
import 'package:isthmus_ui/src/translate/popup_controller.dart';
import 'package:isthmus_ui/src/translate/popup_phase.dart';
import 'package:material_ui/material_ui.dart';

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

  /// Keeps what is selected there when a notice changes the layout.
  final _output = GlobalKey();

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
    final plate = popupOnWindows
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
          meta: !popupOnWindows,
          control: popupOnWindows,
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
            child: MeasuredHeight(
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
        : PopupTakeoverStrip(popup: popup, app: app);
    final notice = switch (phase) {
      PopupPhase.confirm => confirmNotice(context, popup),
      PopupPhase.failed when failure != null => failureNotice(
        context,
        popup,
        failure,
      ),
      PopupPhase.closed ||
      PopupPhase.input ||
      PopupPhase.starting ||
      PopupPhase.waiting ||
      PopupPhase.streaming ||
      PopupPhase.done ||
      PopupPhase.failed => null,
    };
    // Where there is little room only the header and the actions stay put,
    // and all between them can be scrolled to.
    final low =
        popup.room > 0 &&
        popup.room < MediaQuery.textScalerOf(context).scale(1) * 420;
    final before = [
      ?takeover,
      PopupSource(popup.source),
      if (phase == PopupPhase.starting || phase == PopupPhase.waiting)
        PopupWaiting(popup: popup),
    ];
    final translation = output.isEmpty
        ? null
        : PopupOutput(
            key: _output,
            text: output,
            writing: phase == PopupPhase.streaming,
            onSelected: (text) => _selected = text,
          );
    final after =
        notice ??
        (phase == PopupPhase.done && popup.replaceFailed
            ? PopupHint(context.l10n.translateReplaceFailed)
            : phase == PopupPhase.done && failure != null
            ? PopupHint(context.l10n.translateTruncated)
            : null);
    return Stack(
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PopupHeader(
              popup: popup,
              menuOpen: _menu,
              onMenu: () => setState(() => _menu = !_menu),
            ),
            if (phase == PopupPhase.input) ...[
              Flexible(
                child: PopupInput(
                  key: ValueKey(popup.session),
                  popup: popup,
                  strips: [
                    ?takeover,
                    if (popup.needsPermission)
                      PopupPermissionStrip(popup: popup),
                  ],
                ),
              ),
            ] else ...[
              if (low || notice != null)
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [...before, ?translation, ?after],
                    ),
                  ),
                )
              else ...[
                ...before,
                if (translation != null)
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 300),
                      child: Scrollbar(
                        child: SingleChildScrollView(
                          primary: true,
                          child: translation,
                        ),
                      ),
                    ),
                  ),
                ?after,
              ],
              PopupActions(popup: popup),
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
            child: PopupLanguageMenu(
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
