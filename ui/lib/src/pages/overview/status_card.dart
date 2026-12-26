import 'package:isthmus_ui/src/common/input_labels.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// What is running now, row by row.
class StatusCard extends StatelessWidget {
  const StatusCard({super.key, required this.status});

  final Status status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final front = status.frontApp;
    final hid = switch (status.hidBackend) {
      HidBackend.full => null,
      HidBackend.limited => l10n.hidLimited,
      HidBackend.unavailable => l10n.hidUnavailable,
    };
    return GroupCard(
      key: const Key('overview-status'),
      title: l10n.statusTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StatusRow(
            label: l10n.statusKeyboardTap,
            value: TapChip(
              key: const Key('overview-keyboard-tap'),
              state: status.keyboardTap,
            ),
          ),
          _StatusRow(
            label: l10n.statusMouseTap,
            value: TapChip(
              key: const Key('overview-mouse-tap'),
              state: status.mouseTap,
            ),
          ),
          _StatusRow(
            label: l10n.statusSecureInput,
            value: StatusChip(
              key: const Key('overview-secure-input'),
              color: status.secureInput ? cautionColor(scheme) : scheme.outline,
              label: status.secureInput
                  ? l10n.secureInputOn
                  : l10n.secureInputOff,
            ),
            note: status.secureInput ? l10n.secureInputHint : null,
          ),
          _StatusRow(
            label: l10n.statusFrontApp,
            value: Text(
              front?.label ?? l10n.statusNoFrontApp,
              key: const Key('overview-front-app'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            note: front == null ? null : classHint(l10n, front.appClass),
          ),
          _StatusRow(
            label: l10n.statusKeyboardsMapped,
            value: _Count(status.keyboardsMapped),
          ),
          _StatusRow(
            label: l10n.statusMiceTuned,
            value: _Count(status.miceTuned),
            last: hid == null,
          ),
          if (hid != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                hid,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cautionColor(scheme),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A label, its value at the end, and an optional line under both.
class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.value,
    this.note,
    this.last = false,
  });

  final String label;
  final Widget value;
  final String? note;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = this.note;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(
                bottom: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(label, style: theme.textTheme.bodyMedium),
              const SizedBox(width: 16),
              Expanded(
                child: Align(alignment: Alignment.centerRight, child: value),
              ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: quietText(theme.colorScheme),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A count at the end of a status row.
class _Count extends StatelessWidget {
  const _Count(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Text(
    '$count',
    style: Theme.of(context).textTheme.bodyMedium
        ?.copyWith(fontWeight: FontWeight.w600),
  );
}
