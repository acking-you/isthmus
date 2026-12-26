import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/state/store_action.dart';

/// What did not happen when a store's call failed, in the user's language.
/// The stores report only the [StoreAction], so they hold no words.
String storeFailureTitle(AppLocalizations l10n, StoreAction action) =>
    switch (action) {
      StoreAction.saveSettings => l10n.failSaveSettings,
      StoreAction.applyPreset => l10n.failApplyPreset,
      StoreAction.restore => l10n.failRestore,
      StoreAction.requestPermission => l10n.failPermission,
      StoreAction.openSettingsPane => l10n.failOpenPane,
      StoreAction.loginItem => l10n.failLoginItem,
      StoreAction.awake => l10n.failAwake,
      StoreAction.runningApps => l10n.failRunningApps,
      StoreAction.linkPair => l10n.failLinkPair,
      StoreAction.linkUnpair => l10n.failLinkUnpair,
      StoreAction.linkSend => l10n.failLinkSend,
      StoreAction.linkTransfer => l10n.failLinkTransfer,
      StoreAction.linkRename => l10n.failLinkRename,
      StoreAction.linkReveal => l10n.failLinkReveal,
      StoreAction.linkReceiveDir => l10n.failLinkReceiveDir,
      StoreAction.linkClipboard => l10n.failLinkClipboard,
      StoreAction.translateSave => l10n.failTranslateSave,
      StoreAction.translateKey => l10n.failTranslateKey,
      StoreAction.translateStart => l10n.failTranslateStart,
      StoreAction.translateApps => l10n.failTranslateApps,
    };
