import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/mouse/mouse_card.dart';
import 'package:isthmus_ui/src/pages/mouse/mouse_style_card.dart';
import 'package:isthmus_ui/src/pages/mouse/profile_editor.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/device_header.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// How the wheel and the pointer behave: the style, the profile every mouse
/// gets, each mouse's own, and the trackpads Isthmus leaves alone.
class MousePage extends StatelessWidget {
  const MousePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final store = AppScope.of(context).store;
    return PageFrame(
      title: l10n.navMouse,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final mice = store.devicesOf(DeviceKind.mouse);
          final trackpads = store.devicesOf(DeviceKind.trackpad);
          return PageList(
            listKey: const Key('mouse-list'),
            children: [
              MouseStyleCard(store: store),
              const SizedBox(height: 16),
              GroupCard(
                key: const Key('mouse-defaults'),
                title: l10n.mouseDefaultsTitle,
                icon: AppIcons.mouse,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QuietText(l10n.mouseDefaultsHint),
                    const SizedBox(height: 8),
                    ProfileEditor(
                      keyPrefix: 'mouse-defaults',
                      profile: store.settings.mouseDefaults,
                      onEdit: (edit) => store.update(
                        (s) => s.withMouseDefaults(edit(s.mouseDefaults)),
                      ),
                    ),
                  ],
                ),
              ),
              SectionHeader(title: l10n.miceSection, count: mice.length),
              if (mice.isEmpty)
                EmptyNote(icon: AppIcons.mouse, text: l10n.miceNone)
              else
                for (final mouse in mice)
                  MouseCard(store: store, device: mouse),
              if (trackpads.isNotEmpty) ...[
                SectionHeader(
                  title: l10n.trackpadsSection,
                  count: trackpads.length,
                ),
                for (final trackpad in trackpads)
                  ListCard(
                    key: Key('mouse-trackpad-${trackpad.id}'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DeviceHeader(device: trackpad, icon: AppIcons.trackpad),
                        const SizedBox(height: 8),
                        QuietText(l10n.trackpadLeftAlone),
                      ],
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}
