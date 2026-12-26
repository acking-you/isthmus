import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_prefs.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Opening at login, keeping the computer awake, and the language: the app's
/// own choices.
class GeneralCard extends StatelessWidget {
  const GeneralCard({super.key, required this.store, required this.prefs});

  final AppStore store;
  final AppPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final login = store.loginItem;
    final note = switch (login) {
      LoginItem.requiresApproval => l10n.loginApproval,
      LoginItem.unavailable => l10n.loginUnavailable,
      LoginItem.enabled || LoginItem.disabled => null,
    };
    return GroupCard(
      title: l10n.settingsGeneral,
      icon: AppIcons.settings,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchRow(
            switchKey: const Key('settings-login'),
            title: l10n.launchAtLogin,
            subtitle: note,
            value: login == LoginItem.enabled,
            onChanged: login == LoginItem.unavailable
                ? null
                : (on) => store.setLoginItem(on),
          ),
          if (store.awake.supported)
            SwitchRow(
              switchKey: const Key('settings-awake'),
              title: l10n.keepAwakeTitle,
              subtitle: store.awake.error == null
                  ? l10n.keepAwakeHint
                  : l10n.keepAwakeRefused(store.awake.error!),
              value: store.awake.enabled,
              onChanged: (on) => store.setAwake(on),
            ),
          if (login == LoginItem.requiresApproval)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 6),
                child: OutlinedButton.icon(
                  key: const Key('settings-login-approve'),
                  onPressed: () =>
                      store.openSettingsPane(SettingsPane.loginItems),
                  icon: const Icon(AppIcons.external, size: AppIconSize.inline),
                  label: Text(l10n.loginApprovalOpen),
                ),
              ),
            ),
          SwitchRow(
            switchKey: const Key('settings-drop-corner'),
            title: l10n.dropCorner,
            subtitle: l10n.dropCornerHint,
            value: prefs.dropCorner,
            onChanged: prefs.setDropCorner,
          ),
          const SizedBox(height: 10),
          ChoiceRow(
            label: l10n.language,
            child: GlassSegmented<String?>(
              key: const Key('settings-language'),
              expand: false,
              selected: prefs.locale?.languageCode,
              onChanged: (code) =>
                  prefs.setLocale(code == null ? null : Locale(code)),
              segments: [
                GlassSegment(
                  key: const Key('settings-language-system'),
                  value: null,
                  label: l10n.languageSystem,
                ),
                const GlassSegment(
                  key: Key('settings-language-en'),
                  value: 'en',
                  label: 'English',
                ),
                const GlassSegment(
                  key: Key('settings-language-zh'),
                  value: 'zh',
                  label: '中文',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
