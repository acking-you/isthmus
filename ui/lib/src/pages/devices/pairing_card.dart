import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/copyable_text.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:isthmus_ui/src/widgets/status.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// A pairing in progress or just finished, from either side: the code to
/// type here, the code to show, or how it ended.
class PairingCard extends StatefulWidget {
  const PairingCard({super.key, required this.link, required this.pairing});

  final LinkStore link;
  final PairingInfo pairing;

  @override
  State<PairingCard> createState() => _PairingCardState();
}

final _nonDigits = RegExp(r'\D');

/// The code field takes digits and the space people type between its halves.
final _codeFormatters = [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]'))];

class _PairingCardState extends State<PairingCard> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _code.text.replaceAll(_nonDigits, '');
    if (code.length == 6) widget.link.enterCode(code);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pairing = widget.pairing;
    final name = pairing.peerName;
    final cancel = TextButton(
      key: const Key('pairing-cancel'),
      onPressed: widget.link.cancelPairing,
      child: Text(
        pairing.role == PairRole.incoming &&
                pairing.stage != PairStage.verifying
            ? l10n.pairDecline
            : l10n.cancel,
      ),
    );
    final (title, body, actions) = switch ((pairing.role, pairing.stage)) {
      (_, PairStage.connecting) => (l10n.pairConnecting(name), null, [cancel]),
      (PairRole.outgoing, PairStage.code) => (
        l10n.pairEnterCode(name),
        l10n.pairEnterCodeHint(name),
        [
          cancel,
          FilledButton(
            key: const Key('pairing-submit'),
            onPressed: _submit,
            child: Text(l10n.pairConfirm),
          ),
        ],
      ),
      (PairRole.incoming, PairStage.code) => (
        l10n.pairIncomingTitle(name),
        l10n.pairIncomingBody(name),
        [cancel],
      ),
      (PairRole.incoming, PairStage.confirm) => (
        l10n.pairIncomingTitle(name),
        l10n.pairAcceptBody(name),
        [
          cancel,
          FilledButton(
            key: const Key('pairing-accept'),
            onPressed: widget.link.acceptPairing,
            child: Text(l10n.pairAccept),
          ),
        ],
      ),
      (PairRole.outgoing, PairStage.confirm) when pairing.needsAccept => (
        l10n.pairCompareTitle(name),
        l10n.pairCompareBody(name),
        [
          cancel,
          FilledButton(
            key: const Key('pairing-accept'),
            onPressed: widget.link.acceptPairing,
            child: Text(l10n.pairCompareMatch),
          ),
        ],
      ),
      (PairRole.outgoing, PairStage.confirm) => (
        l10n.pairWaitingTitle(name),
        l10n.pairWaitingBody(name),
        [cancel],
      ),
      (PairRole.incoming, PairStage.verifying) when pairing.code != null => (
        l10n.pairFinishTitle(name),
        l10n.pairFinishBody,
        [cancel],
      ),
      (_, PairStage.verifying) => (l10n.pairVerifying, null, [cancel]),
      (_, PairStage.paired) => (
        l10n.pairPaired(name),
        l10n.pairPairedBody,
        [
          FilledButton(
            key: const Key('pairing-done'),
            onPressed: widget.link.cancelPairing,
            child: Text(l10n.pairDone),
          ),
        ],
      ),
      (_, PairStage.failed) => (
        l10n.pairFailedTitle(name),
        _failure(l10n, pairing),
        [
          TextButton(
            key: const Key('pairing-close'),
            onPressed: widget.link.cancelPairing,
            child: Text(l10n.pairDone),
          ),
          if (pairing.role == PairRole.outgoing)
            FilledButton(
              key: const Key('pairing-retry'),
              onPressed: () => switch (pairing.address) {
                final address? => widget.link.pairAddress(address),
                null => widget.link.pair(pairing.peerId),
              },
              child: Text(l10n.pairRetry),
            ),
        ],
      ),
    };
    final color = switch (pairing.stage) {
      PairStage.paired => successColor(scheme),
      PairStage.failed => cautionColor(scheme),
      PairStage.connecting ||
      PairStage.code ||
      PairStage.confirm ||
      PairStage.verifying => signalColor(scheme),
    };
    final code = pairing.code;
    return GroupCard(
      key: const Key('devices-pairing'),
      title: title,
      icon: AppIcons.pair,
      trailing: StatusDot(color: color),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (code != null &&
              (pairing.stage == PairStage.confirm ||
                  pairing.role == PairRole.incoming)) ...[
            Center(
              child: CopyableText(
                '${code.substring(0, 3)} ${code.substring(3)}',
                key: const Key('pairing-code'),
                style: theme.textTheme.displaySmall?.copyWith(
                  fontFamily: 'GeistMono',
                  fontWeight: FontWeight.w600,
                  letterSpacing: 4,
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (body != null) QuietText(body),
          if (pairing.role == PairRole.outgoing &&
              pairing.stage == PairStage.code) ...[
            const SizedBox(height: 12),
            TextField(
              key: const Key('pairing-code-field'),
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: _codeFormatters,
              maxLength: 7,
              style: theme.textTheme.titleLarge?.copyWith(
                fontFamily: 'GeistMono',
                letterSpacing: 3,
              ),
              decoration: InputDecoration(labelText: l10n.pairCodeField),
              onSubmitted: (_) => _submit(),
            ),
          ],
          if (pairing.stage == PairStage.connecting ||
              pairing.stage == PairStage.verifying) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              for (final (index, action) in actions.indexed) ...[
                if (index > 0) const SizedBox(width: 8),
                action,
              ],
            ],
          ),
        ],
      ),
    );
  }

  static String _failure(AppLocalizations l10n, PairingInfo pairing) =>
      switch (pairing.failure) {
        PairFailure.unreachable when pairing.address != null =>
          l10n.pairFailNoAnswer,
        PairFailure.thisDevice => l10n.pairFailThisDevice,
        PairFailure.wrongCode => l10n.pairFailWrongCode,
        PairFailure.declined => l10n.pairFailDeclined,
        PairFailure.unreachable => l10n.pairFailUnreachable,
        PairFailure.busy => l10n.pairFailBusy,
        PairFailure.canceled => l10n.pairFailCanceled,
        PairFailure.timedOut => l10n.pairFailTimedOut,
        PairFailure.mismatch => l10n.pairFailMismatch,
        PairFailure.lost || PairFailure.other || null => l10n.pairFailLost,
      };
}
