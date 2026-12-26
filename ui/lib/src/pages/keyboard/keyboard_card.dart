import 'dart:async';

import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/keyboard/identify_mode_dialog.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:isthmus_ui/src/widgets/device_header.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

String _layoutName(AppLocalizations l10n, Layout layout) => switch (layout) {
  Layout.mac => l10n.layoutMac,
  Layout.pc => l10n.layoutPc,
};

String _confidenceName(AppLocalizations l10n, Confidence c) => switch (c) {
  Confidence.low => l10n.confidenceLow,
  Confidence.medium => l10n.confidenceMedium,
  Confidence.high => l10n.confidenceHigh,
};

/// One keyboard: its layout (detected, or set), its style, and its F-row.
class KeyboardCard extends StatelessWidget {
  const KeyboardCard({super.key, required this.store, required this.device});

  final AppStore store;
  final DeviceEntry device;

  Future<bool> _edit({
    KeyboardStyle? style,
    LayoutChoice? layout,
    FunctionKeys? functionKeys,
  }) => store.update(
    (s) => s.withKeyboardDevice(
      device.id,
      name: device.name,
      style: style,
      layout: layout,
      functionKeys: functionKeys,
    ),
  );

  /// A keyboard with a Mac/Windows switch: its layout is the mode it is in,
  /// set here to match the switch, or found by one key press.
  List<Widget> _modeRows(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final id = device.id;
    final chosen = store.settings.layoutOf(id);
    final unconfirmed = chosen == LayoutChoice.auto;
    return [
      ChoiceRow(
        label: l10n.keyboardMode,
        child: GlassSegmented<Layout>(
          key: Key('keyboard-mode-$id'),
          expand: false,
          selected: device.layout,
          onChanged: (layout) => store.setKeyboardLayout(
            device,
            layout == Layout.mac ? LayoutChoice.mac : LayoutChoice.pc,
          ),
          segments: [
            GlassSegment(
              key: Key('keyboard-mode-$id-mac'),
              value: Layout.mac,
              label: l10n.keyboardModeMac,
            ),
            GlassSegment(
              key: Key('keyboard-mode-$id-windows'),
              value: Layout.pc,
              label: l10n.keyboardModeWindows,
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                unconfirmed
                    ? l10n.keyboardModeUnconfirmed
                    : l10n.keyboardModeHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: unconfirmed ? cautionColor(scheme) : quietText(scheme),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: Key('keyboard-identify-$id'),
              onPressed: device.connected
                  ? () => identifyKeyboardMode(context, store, device)
                  : null,
              child: Text(l10n.keyboardModeIdentify),
            ),
          ],
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = store.settings;
    final id = device.id;
    return ListCard(
      key: Key('keyboard-device-$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeviceHeader(device: device, icon: AppIcons.keyboard),
          if (device.viaKvm) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  AppIcons.kvm,
                  size: AppIconSize.inline,
                  color: cautionColor(scheme),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.deviceKvmHint,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (device.hasModeSwitch)
            ..._modeRows(context)
          else ...[
            ChoiceRow(
              label: l10n.keyboardLayout,
              child: GlassSegmented<LayoutChoice>(
                key: Key('keyboard-layout-$id'),
                expand: false,
                selected: settings.layoutOf(id),
                onChanged: (layout) => _edit(layout: layout),
                segments: [
                  for (final choice in LayoutChoice.values)
                    GlassSegment(
                      key: Key('keyboard-layout-$id-${choice.name}'),
                      value: choice,
                      label: switch (choice) {
                        LayoutChoice.auto => l10n.layoutAuto,
                        LayoutChoice.mac => l10n.layoutMac,
                        LayoutChoice.pc => l10n.layoutPc,
                      },
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Text(
                l10n.layoutDetected(
                  _layoutName(l10n, device.detectedLayout),
                  _confidenceName(l10n, device.layoutConfidence),
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: quietText(scheme),
                ),
              ),
            ),
          ],
          SwitchRow(
            switchKey: Key('keyboard-style-$id'),
            title: l10n.keyboardWindowsStyle,
            value: settings.keyboardStyleOf(id) == KeyboardStyle.windows,
            onChanged: (on) =>
                _edit(style: on ? KeyboardStyle.windows : KeyboardStyle.mac),
          ),
          SwitchRow(
            switchKey: Key('keyboard-fkeys-$id'),
            title: l10n.keyboardFunctionKeys,
            subtitle: l10n.keyboardFunctionKeysHint,
            value: settings.functionKeysOf(id) == FunctionKeys.standard,
            onChanged: (on) => _edit(
              functionKeys: on ? FunctionKeys.standard : FunctionKeys.system,
            ),
          ),
        ],
      ),
    );
  }
}
