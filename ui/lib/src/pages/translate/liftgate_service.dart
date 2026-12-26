import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/translate/model_menu.dart';
import 'package:isthmus_ui/src/pages/translate/translate_note.dart';
import 'package:isthmus_ui/src/pages/translate/translate_row.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/fonts.dart';
import 'package:isthmus_ui/src/widgets/copyable_text.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/setting_rows.dart';
import 'package:material_ui/material_ui.dart';

/// What the card shows of a Liftgate that was found: its address, its
/// model, and starting it.
class LiftgateService extends StatelessWidget {
  const LiftgateService({
    super.key,
    required this.store,
    required this.settings,
    required this.found,
  });

  final TranslateStore store;
  final TranslateSettings settings;
  final LiftgateInfo found;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final starting = store.gateway == GatewayState.starting;
    final stopped = store.gateway == GatewayState.stopped && found.canStart;
    final byDefault = l10n.translateModelDefault(found.model);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (starting || stopped)
          TranslateNote(
            text: starting
                ? l10n.translateStarting
                : settings.autoStart
                ? l10n.translateOffAuto
                : l10n.translateOffManual,
            actions: [
              if (stopped)
                FilledButton(
                  key: const Key('translate-start'),
                  onPressed: store.startLiftgate,
                  child: Text(l10n.translateStart),
                ),
            ],
          ),
        TranslateRow(
          title: l10n.translateAddress,
          child: CopyableText(
            found.url,
            style: mono(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
        TranslateRow(
          title: l10n.translateModel,
          hint: l10n.translateModelHint,
          child: ModelMenu(
            store: store,
            label: settings.liftgateModel.isEmpty
                ? byDefault
                : settings.liftgateModel,
            byDefault: byDefault,
            onPicked: (model) =>
                store.update((s) => s.withLiftgate(model: model)),
          ),
        ),
        if (found.canStart)
          SwitchRow(
            switchKey: const Key('translate-auto-start'),
            title: l10n.translateAutoStart,
            subtitle: l10n.translateAutoStartHint,
            value: settings.autoStart,
            onChanged: (on) =>
                store.update((s) => s.withLiftgate(autoStart: on)),
          ),
        const SizedBox(height: 6),
        QuietText(l10n.translateLiftgateNote),
      ],
    );
  }
}
