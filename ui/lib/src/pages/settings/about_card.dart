import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/pages/settings/update_row.dart';
import 'package:isthmus_ui/src/state/app_prefs.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/updates/update_controller.dart';
import 'package:isthmus_ui/src/widgets/brand_mark.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// What this is: the app's version and the library's, and whether a newer
/// release is out.
class AboutCard extends StatefulWidget {
  const AboutCard({
    super.key,
    required this.store,
    required this.prefs,
    required this.updates,
  });

  final AppStore store;
  final AppPrefs prefs;
  final UpdateController updates;

  @override
  State<AboutCard> createState() => _AboutCardState();
}

class _AboutCardState extends State<AboutCard> {
  String? _version;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform()
        .then((info) {
          if (mounted) setState(() => _version = info.version);
        })
        .catchError((Object _) {
          // No version to show (a test, a broken bundle): say "unknown".
        });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final library = widget.store.status.version;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    Widget row(String label, String value, Key key) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          Text(value, key: key, style: muted),
        ],
      ),
    );
    return GroupCard(
      title: l10n.aboutTitle,
      icon: AppIcons.info,
      trailing: const BrandMark(size: 22),
      child: Column(
        children: [
          row(
            l10n.aboutApp,
            _version ?? l10n.aboutUnknownVersion,
            const Key('settings-app-version'),
          ),
          row(
            l10n.aboutLibrary,
            library.isEmpty ? l10n.aboutUnknownVersion : library,
            const Key('settings-library-version'),
          ),
          // The app ships for macOS and Windows, which both update; shown
          // on any system, so tests on any host see it.
          UpdateRow(updates: widget.updates, prefs: widget.prefs),
        ],
      ),
    );
  }
}
