import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/mouse/profile_editor.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/device_header.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// One mouse: the defaults, or a profile of its own.
class MouseCard extends StatelessWidget {
  const MouseCard({super.key, required this.store, required this.device});

  final AppStore store;
  final DeviceEntry device;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final id = device.id;
    final own = store.settings.mouseDevice(id);
    return ListCard(
      key: Key('mouse-device-$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeviceHeader(device: device, icon: AppIcons.mouse),
          const SizedBox(height: 8),
          SwitchRow(
            switchKey: Key('mouse-use-defaults-$id'),
            title: l10n.mouseUseDefaults,
            value: own == null,
            // Leaving the defaults starts from them, so nothing moves until
            // the user changes something.
            onChanged: (useDefaults) => store.update(
              (s) => s.withMouseDevice(
                id,
                name: device.name,
                profile: useDefaults ? null : s.mouseDefaults,
              ),
            ),
          ),
          if (own != null) ...[
            const Divider(height: 20),
            ProfileEditor(
              keyPrefix: 'mouse-$id',
              profile: own.profile,
              onEdit: (edit) => store.update(
                (s) => s.withMouseDevice(
                  id,
                  name: device.name,
                  profile: edit(s.mouseProfileOf(id)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
