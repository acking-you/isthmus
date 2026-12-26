import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/ffi/models.dart';

/// What an app class is called in the rule menu.
String className(AppLocalizations l10n, AppClass appClass) =>
    switch (appClass) {
      AppClass.standard => l10n.classStandard,
      AppClass.terminal => l10n.classTerminal,
      AppClass.nativeCtrl => l10n.classNativeCtrl,
      AppClass.passthrough => l10n.classPassthrough,
    };

/// The name of a preset's style, as the hero and the style controls say it.
String styleLabel(AppLocalizations l10n, ProfileStyle style) => switch (style) {
  ProfileStyle.windows => l10n.styleWindows,
  ProfileStyle.mac => l10n.styleMac,
  ProfileStyle.custom => l10n.styleCustom,
};

/// What an app's class means for Ctrl, in one line.
String classHint(AppLocalizations l10n, AppClass appClass) =>
    switch (appClass) {
      AppClass.standard => l10n.classStandardHint,
      AppClass.terminal => l10n.classTerminalHint,
      AppClass.nativeCtrl => l10n.classNativeCtrlHint,
      AppClass.passthrough => l10n.classPassthroughHint,
    };
