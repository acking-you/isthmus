/// Arguments of the ops that open system panes and read launch at login.
library;

/// What a permission request is for (`PermissionKind`).
enum PermissionKind { accessibility }

/// System Settings panes the UI links to (`SettingsPane`).
enum SettingsPane { accessibility, loginItems, keyboard, mouse, trackpad }

/// Launch at login, as `SMAppService.mainApp` reports it (`LoginItem`).
enum LoginItem {
  enabled,
  disabled,
  requiresApproval,
  unavailable;

  static LoginItem parse(Object? raw) => switch (raw) {
    'enabled' => LoginItem.enabled,
    'disabled' => LoginItem.disabled,
    'requiresApproval' => LoginItem.requiresApproval,
    _ => LoginItem.unavailable,
  };
}
