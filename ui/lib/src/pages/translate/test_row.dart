import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:material_ui/material_ui.dart';

/// One small request to the service, and how it went.
class TestRow extends StatelessWidget {
  const TestRow({super.key, required this.store});

  final TranslateStore store;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final testing = store.test == ServiceTest.testing;
    final failure = store.testFailure;
    final result = switch (store.test) {
      ServiceTest.ok => l10n.translateTestOk,
      ServiceTest.failed when failure != null => describeFailure(l10n, failure),
      ServiceTest.none || ServiceTest.testing || ServiceTest.failed => null,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          OutlinedButton(
            key: const Key('translate-test'),
            onPressed: testing ? null : store.runTest,
            child: Text(testing ? l10n.translateTesting : l10n.translateTest),
          ),
          if (result != null) ...[
            const SizedBox(width: 14),
            StatusDot(
              color: store.test == ServiceTest.ok
                  ? successColor(scheme)
                  : scheme.error,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  result,
                  key: const Key('translate-test-result'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A failed test in one line: what is wrong, and the service's own words
/// where it had any.
String describeFailure(AppLocalizations l10n, TranslateFailure failure) {
  final server = failure.host;
  final title = switch (failure.kind) {
    TranslateFailureKind.notConfigured => l10n.translateNoServiceTitle,
    TranslateFailureKind.badKey => l10n.translateBadKeyBody(server),
    TranslateFailureKind.noResponses => l10n.translateNoResponsesTitle,
    TranslateFailureKind.quota => l10n.translateQuotaTitle,
    TranslateFailureKind.network => l10n.translateNetworkTitle(server),
    TranslateFailureKind.liftgate => l10n.translateStartFailedTitle,
    TranslateFailureKind.refused ||
    TranslateFailureKind.truncated => l10n.translateRefusedTitle(server),
    TranslateFailureKind.internal => l10n.translateFailedTitle,
  };
  final detail = failure.kind == TranslateFailureKind.badKey
      ? ''
      : failure.detail;
  return detail.isEmpty ? title : '$title: $detail';
}
