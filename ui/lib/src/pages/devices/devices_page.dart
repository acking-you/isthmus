import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/pages/devices/address_dialog.dart';
import 'package:isthmus_ui/src/pages/devices/clipboard_card.dart';
import 'package:isthmus_ui/src/pages/devices/files_entry.dart';
import 'package:isthmus_ui/src/pages/devices/me_card.dart';
import 'package:isthmus_ui/src/pages/devices/pairing_card.dart';
import 'package:isthmus_ui/src/pages/devices/peer_card.dart';
import 'package:isthmus_ui/src/pages/devices/send_files_view.dart';
import 'package:isthmus_ui/src/pages/devices/transfer_card.dart';
import 'package:isthmus_ui/src/shell/app_scope.dart';
import 'package:isthmus_ui/src/shell/page_frame.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:isthmus_ui/src/theme/app_theme.dart';
import 'package:isthmus_ui/src/widgets/surfaces.dart';
import 'package:material_ui/material_ui.dart';

/// Devices and transfers share the page with a separate file review.
///
/// Both the window and screen corner add files to [LinkStore.staged].
/// Only the user can pick a recipient and start a send.
class DevicesPage extends StatelessWidget {
  const DevicesPage({super.key, this.controller});

  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final link = AppScope.of(context).store.link;
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) {
        final status = link.status;
        if (link.reviewing && status != null) {
          return SendFilesView(link: link, controller: controller);
        }
        return PageFrame(
          title: l10n.navDevices,
          actions: [
            TextButton.icon(
              key: const Key('devices-open-received'),
              onPressed: () => link.reveal(),
              icon: const Icon(AppIcons.folderOpen, size: AppIconSize.button),
              label: Text(l10n.devicesOpenReceived),
            ),
          ],
          body: _devices(context, link, status),
        );
      },
    );
  }

  /// Asks for another computer's address and starts pairing with it. The
  /// pairing shows at the top, above where this was clicked.
  Future<void> _addByAddress(BuildContext context) async {
    final link = AppScope.of(context).store.link;
    final address = await showDialog<String>(
      context: context,
      builder: (context) => AddressDialog(link: link),
    );
    if (address == null) return;
    if (controller?.hasClients ?? false) controller!.jumpTo(0);
    await link.pairAddress(address);
  }

  Widget _devices(BuildContext context, LinkStore link, LinkStatus? status) {
    final l10n = context.l10n;
    final error = link.error;
    if (status == null) {
      return PageList(
        listKey: const Key('devices-list'),
        children: [
          if (error != null)
            NoticeCard(
              key: const Key('devices-unavailable'),
              color: cautionColor(Theme.of(context).colorScheme),
              icon: AppIcons.warning,
              title: l10n.linkUnavailableTitle,
              body: error.code == ErrorCode.anotherInstance
                  ? l10n.linkAnotherInstance
                  : error.message,
            )
          else
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      );
    }
    final paired = status.paired;
    final nearby = status.nearby;
    final finished = status.transfers.any((t) => t.state.finished);
    final pairing = status.pairing;
    final choosing = link.stagedCount > 0;
    // Show progress in place of the draft. A floating confirmation can
    // cover the Send button if another batch arrives immediately.
    final latest = choosing ? null : link.lastSend;
    final history = status.transfers.where((t) => t.id != latest?.id);
    final clear = finished
        ? TextButton(
            key: const Key('transfers-clear'),
            onPressed: link.clearTransfers,
            child: Text(l10n.transfersClear),
          )
        : null;
    final me = MeCard(link: link, status: status);
    return PageList(
      listKey: const Key('devices-list'),
      controller: controller,
      children: [
        if (!choosing && latest == null) ...[me, const SizedBox(height: 16)],
        if (pairing != null) ...[
          PairingCard(link: link, pairing: pairing),
          const SizedBox(height: 16),
        ],
        if (latest != null) ...[
          SectionHeader(
            title: l10n.latestSend,
            action: history.isEmpty ? clear : null,
          ),
          TransferCard(link: link, transfer: latest),
          const SizedBox(height: 12),
        ],
        FilesEntry(link: link),
        SectionHeader(title: l10n.devicesPairedSection, count: paired.length),
        if (paired.isEmpty)
          EmptyNote(icon: AppIcons.pair, text: l10n.devicesPairedNone)
        else
          for (final peer in paired) PeerCard(link: link, peer: peer),
        const SizedBox(height: 12),
        if (choosing || latest != null) ...[me, const SizedBox(height: 16)],
        ClipboardCard(link: link, info: status.clipboard),
        SectionHeader(
          title: l10n.devicesNearbySection,
          count: nearby.length,
          action: TextButton.icon(
            key: const Key('devices-add-address'),
            onPressed: pairing?.stage.finished == false
                ? null
                : () => _addByAddress(context),
            icon: const Icon(AppIcons.add, size: AppIconSize.inline),
            label: Text(l10n.addressAdd),
          ),
        ),
        if (nearby.isEmpty)
          EmptyNote(icon: AppIcons.searching, text: l10n.devicesNearbyNone)
        else
          for (final peer in nearby) PeerCard(link: link, peer: peer),
        if (history.isNotEmpty) ...[
          SectionHeader(
            title: l10n.transfersSection,
            count: history.length,
            action: clear,
          ),
          for (final transfer in history)
            TransferCard(link: link, transfer: transfer),
        ],
      ],
    );
  }
}
