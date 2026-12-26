import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Another Isthmus holds the keyboard and mouse: this one changes nothing,
/// and the user should know before flipping switches that do nothing.
class AnotherInstanceCard extends StatelessWidget {
  const AnotherInstanceCard({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return NoticeCard(
      key: const Key('overview-another-instance'),
      color: cautionColor(Theme.of(context).colorScheme),
      icon: AppIcons.warning,
      title: l10n.anotherInstanceTitle,
      body: l10n.anotherInstanceBody,
    );
  }
}
