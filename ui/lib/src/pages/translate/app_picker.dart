import 'dart:async';

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:material_ui/material_ui.dart';

/// The running apps that do not keep the shortcut yet, by name.
class AppPicker extends StatelessWidget {
  const AppPicker({super.key, required this.apps, required this.status});

  final Future<List<TranslateApp>> apps;
  final TranslateStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final taken = {
      for (final app in status.settings.exceptions) app.id.toLowerCase(),
    };
    return AlertDialog(
      title: Text(l10n.addAppTitle),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      content: SizedBox(
        width: 420,
        height: MediaQuery.sizeOf(context).height * 0.5,
        child: FutureBuilder(
          future: apps,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final list =
                [
                  for (final app in snapshot.data ?? const <TranslateApp>[])
                    if (app.id.isNotEmpty &&
                        !taken.contains(app.id.toLowerCase()))
                      app,
                ]..sort(
                  (a, b) =>
                      a.name.toLowerCase().compareTo(b.name.toLowerCase()),
                );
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
                    key: Key('translate-app-${app.id}'),
                    title: Text(TranslateSettings.exceptionLabel(app)),
                    subtitle: Text(
                      app.id,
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
