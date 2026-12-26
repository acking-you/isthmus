import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/desktop/tray/tray_service.dart';
import 'package:isthmus_ui/src/desktop/tray/tray_transfer.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/state/app_store.dart';

/// What the tray shows for this state of the store. The tray is not a
/// widget, so its words come from the localizations the app passes.
/// A PC has no Windows habits to switch, so its menu is open and quit.
TrayView trayViewOf(AppLocalizations l10n, AppStore store) {
  final awakeLabel = store.awake.supported ? l10n.trayKeepAwake : '';
  final link = store.link;
  // A snapshot that can no longer be read says nothing about now.
  final transfer = trayTransferLine(
    l10n,
    link.error == null ? link.status : null,
  );
  if (!hasInputPages) {
    return (
      status: l10n.appTitle,
      transfer: transfer,
      toggleLabel: '',
      enabled: false,
      awakeLabel: awakeLabel,
      awake: store.awake.enabled,
      openLabel: l10n.trayOpen,
      quitLabel: l10n.trayQuit,
      keyboards: const [],
    );
  }
  final enabled = store.settings.enabled;
  final status = store.anotherInstance
      ? l10n.statusAnotherInstance
      : !enabled
      ? l10n.statusOff
      : store.needsAccessibility
      ? l10n.statusNeedsPermission
      : l10n.statusOn;
  return (
    status: status,
    transfer: transfer,
    toggleLabel: l10n.trayToggle,
    enabled: enabled,
    awakeLabel: awakeLabel,
    awake: store.awake.enabled,
    openLabel: l10n.trayOpen,
    quitLabel: l10n.trayQuit,
    keyboards: [
      for (final device in store.devicesOf(DeviceKind.keyboard))
        if (device.hasModeSwitch && device.connected)
          (
            id: device.id,
            label: l10n.trayKeyboardWindowsMode(device.name),
            windows: device.layout == Layout.pc,
          ),
    ],
  );
}
