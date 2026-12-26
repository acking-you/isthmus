import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/pages/translate/direction_card.dart';
import 'package:isthmus_ui/src/pages/translate/popup_card.dart';
import 'package:isthmus_ui/src/pages/translate/service_card.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/state/translate_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// The translator: its shortcut, the service it asks, and how it picks a
/// language. The translation itself happens in the popup.
class TranslatePage extends StatefulWidget {
  const TranslatePage({super.key});

  @override
  State<TranslatePage> createState() => _TranslatePageState();
}

class _TranslatePageState extends State<TranslatePage> {
  TranslateStore? _store;
  LiftgateInfo? _checked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store.translate;
    if (store == _store) return;
    _store?.removeListener(_checkGateway);
    _store = store..addListener(_checkGateway);
    // Liftgate may have been installed, moved or stopped meanwhile.
    unawaited(store.refresh().then((_) => store.checkGateway()));
  }

  /// A gateway that has just been found is asked at once.
  void _checkGateway() {
    final found = _store?.status?.liftgate;
    if (found == _checked) return;
    _checked = found;
    if (found != null) unawaited(_store!.checkGateway());
  }

  @override
  void dispose() {
    _store?.removeListener(_checkGateway);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final store = AppScope.of(context).store.translate;
    return PageFrame(
      title: l10n.navTranslate,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final status = store.status;
          final error = store.error;
          return PageList(
            listKey: const Key('translate-list'),
            children: [
              if (error != null && status == null)
                NoticeCard(
                  color: Theme.of(context).colorScheme.error,
                  icon: AppIcons.error,
                  title: l10n.translateUnavailable,
                  body: error.message,
                ),
              if (status != null) ...[
                PopupCard(store: store, status: status),
                const SizedBox(height: 16),
                ServiceCard(store: store, status: status),
                const SizedBox(height: 16),
                DirectionCard(store: store, settings: status.settings),
              ],
            ],
          );
        },
      ),
    );
  }
}
