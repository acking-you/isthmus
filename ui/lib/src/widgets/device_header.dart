import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// A device's name, where it comes from, and whether it is here.
class DeviceHeader extends StatelessWidget {
  const DeviceHeader({super.key, required this.device, required this.icon});

  final DeviceEntry device;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final origin = [
      if (device.builtIn) l10n.deviceBuiltIn,
      if (device.manufacturer.isNotEmpty) device.manufacturer,
      if (device.transport.isNotEmpty) device.transport,
    ].join(' · ');
    return Row(
      children: [
        Icon(icon, size: AppIconSize.button, color: scheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                device.name.isEmpty ? device.id : device.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontSize: 14),
              ),
              if (origin.isNotEmpty)
                Text(
                  origin,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: quietText(scheme),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        StatusChip(
          color: device.connected ? successColor(scheme) : scheme.outline,
          label: device.connected
              ? l10n.deviceConnected
              : l10n.deviceDisconnected,
          filled: false,
        ),
      ],
    );
  }
}
