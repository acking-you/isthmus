import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:isthmus_ui/src/common/l10n_extension.dart';
import 'package:isthmus_ui/src/state/link_store.dart';
import 'package:isthmus_ui/src/widgets/quiet_text.dart';
import 'package:material_ui/material_ui.dart';

final _portDigits = RegExp(r'^\d{1,5}$');

/// What the user typed as an IPv4 address with an optional port, or null
/// while it is not one. A Chinese input method types its own dot and colon.
String? parseDeviceAddress(String text) {
  final address = text.trim().replaceAll('。', '.').replaceAll('：', ':');
  final [host, ...rest] = address.split(':');
  final ip = InternetAddress.tryParse(host);
  if (ip?.type != InternetAddressType.IPv4 || rest.length > 1) return null;
  // This computer itself, and what no single device answers at.
  final first = ip!.rawAddress.first;
  if (first == 0 || first == 127 || first >= 224) return null;
  if (rest.isEmpty) return address;
  final port = _portDigits.hasMatch(rest.single) ? int.parse(rest.single) : 0;
  return port > 0 && port < 65536 ? address : null;
}

/// Asks for the address another Isthmus shows and pops it when it parses.
class AddressDialog extends StatefulWidget {
  const AddressDialog({super.key, required this.link});

  final LinkStore link;

  @override
  State<AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<AddressDialog> {
  final _address = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  /// The address to pair with, or null while the text is none or another
  /// pairing, perhaps one just asked for from there, is still going.
  String? get _ready => _busy ? null : parseDeviceAddress(_address.text);

  bool get _busy => widget.link.status?.pairing?.stage.finished == false;

  void _submit() {
    final address = _ready;
    if (address != null) Navigator.of(context).pop(address);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.addressTitle),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('address-field'),
              controller: _address,
              autofocus: true,
              decoration: const InputDecoration(hintText: '192.168.1.20'),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 10),
            ListenableBuilder(
              listenable: widget.link,
              builder: (context, _) =>
                  QuietText(_busy ? l10n.addressBusy : l10n.addressHint),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        ListenableBuilder(
          listenable: Listenable.merge([_address, widget.link]),
          builder: (context, _) => FilledButton(
            key: const Key('address-pair'),
            onPressed: _ready == null ? null : _submit,
            child: Text(l10n.peerPair),
          ),
        ),
      ],
    );
  }
}
