import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/translate/custom_service.dart';
import 'package:isthmus_ui/src/pages/translate/liftgate_service.dart';
import 'package:isthmus_ui/src/pages/translate/missing_liftgate.dart';
import 'package:isthmus_ui/src/pages/translate/test_row.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/theme/glass_segmented.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The service that translates: Liftgate when it is found, or one the user
/// names, and a test of whichever is chosen.
class ServiceCard extends StatelessWidget {
  const ServiceCard({super.key, required this.store, required this.status});

  final TranslateStore store;
  final TranslateStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = status.settings;
    final custom = settings.provider == TranslateProvider.custom;
    final found = status.liftgate;
    final (color, label) = _chip(context);
    void pick(TranslateProvider provider) =>
        unawaited(store.update((s) => s.withProvider(provider)));
    return GroupCard(
      key: const Key('translate-service'),
      title: l10n.translateService,
      icon: AppIcons.network,
      trailing: StatusChip(color: color, label: label),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassSegmented<TranslateProvider>(
            selected: settings.provider,
            onChanged: pick,
            segments: [
              GlassSegment(
                key: const Key('translate-liftgate'),
                value: TranslateProvider.liftgate,
                label: l10n.translateLiftgate,
              ),
              GlassSegment(
                key: const Key('translate-custom'),
                value: TranslateProvider.custom,
                label: l10n.translateCustom,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (custom)
            CustomService(store: store, status: status)
          else if (found == null)
            MissingLiftgate(
              onCustom: () => pick(TranslateProvider.custom),
              onLook: store.refresh,
            )
          else
            LiftgateService(store: store, settings: settings, found: found),
          if (custom
              ? settings.customUrl.isNotEmpty && settings.customModel.isNotEmpty
              : found != null)
            TestRow(store: store),
        ],
      ),
    );
  }

  (Color, String) _chip(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final settings = status.settings;
    final found = status.liftgate;
    final ok = successColor(scheme);
    if (settings.provider == TranslateProvider.custom) {
      return settings.customUrl.isEmpty || settings.customModel.isEmpty
          ? (scheme.outline, l10n.translateChipIncomplete)
          : (ok, l10n.translateChipInUse);
    }
    if (found == null) return (scheme.outline, l10n.translateChipMissing);
    return switch (store.gateway) {
      GatewayState.starting => (cautionColor(scheme), l10n.translateStarting),
      GatewayState.stopped when found.remote => (
        cautionColor(scheme),
        l10n.translateChipUnreachable,
      ),
      GatewayState.stopped => (scheme.outline, l10n.translateChipStopped),
      GatewayState.running || GatewayState.unknown => (
        ok,
        found.remote ? l10n.translateChipRemote : l10n.translateChipConnected,
      ),
    };
  }
}
