import 'dart:async';

import 'package:isthmus_ui/src/common/input_labels.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/state/app_store.dart';
import 'package:material_ui/material_ui.dart';

/// Pick a running app and give it a rule. The rule starts as the class the
/// app has now, so adding it changes nothing until the user picks another.
Future<void> addAppRule(BuildContext context, AppStore store) async {
  final taken = {for (final rule in store.settings.appRules) rule.bundleId};
  final apps = store.runningApps();
  final picked = await showDialog<FrontApp>(
    context: context,
    builder: (c) => _AddAppDialog(apps: apps, taken: taken),
  );
  if (picked == null) return;
  await store.update(
    (s) => s.withAppRule(
      AppRule(bundleId: picked.bundleId, appClass: picked.appClass),
    ),
  );
}

/// The running apps without a rule yet, by name; picking one closes the
/// dialog with it.
class _AddAppDialog extends StatelessWidget {
  const _AddAppDialog({required this.apps, required this.taken});

  final Future<List<FrontApp>> apps;
  final Set<String> taken;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: Text(l10n.addAppTitle),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      content: SizedBox(
        width: 420,
        height: size.height * 0.5,
        child: FutureBuilder<List<FrontApp>>(
          future: apps,
          builder: (context, snapshot) {
            final list =
                [
                  for (final app in snapshot.data ?? const <FrontApp>[])
                    if (app.bundleId.isNotEmpty &&
                        !taken.contains(app.bundleId))
                      app,
                ]..sort(
                  (a, b) =>
                      a.label.toLowerCase().compareTo(b.label.toLowerCase()),
                );
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (list.isEmpty) {
              return Center(
                child: Text(
                  l10n.addAppEmpty,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            }
            return ListView(
              children: [
                for (final app in list)
                  ListTile(
                    key: Key('add-app-${app.bundleId}'),
                    title: Text(app.label),
                    subtitle: Text(
                      '${app.bundleId} · ${className(l10n, app.appClass)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.of(context).pop(app),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}
