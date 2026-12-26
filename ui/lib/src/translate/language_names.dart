import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/ffi/models.dart';

/// A language as the app's own language calls it.
String languageName(AppLocalizations l10n, Language language) =>
    switch (language) {
      Language.zh => l10n.languageZh,
      Language.en => l10n.languageEn,
      Language.ja => l10n.languageJa,
      Language.ko => l10n.languageKo,
      Language.fr => l10n.languageFr,
      Language.de => l10n.languageDe,
      Language.es => l10n.languageEs,
      Language.it => l10n.languageIt,
      Language.pt => l10n.languagePt,
      Language.ru => l10n.languageRu,
      Language.uk => l10n.languageUk,
      Language.ar => l10n.languageAr,
      Language.he => l10n.languageHe,
      Language.el => l10n.languageEl,
      Language.th => l10n.languageTh,
      Language.hi => l10n.languageHi,
      Language.unknown => l10n.languageUnknown,
    };
