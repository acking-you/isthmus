import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/desktop/tray/tray_transfer.dart';
import 'package:isthmus_ui/src/ffi/models.dart';

import 'fake_isthmus_api.dart';

/// The menu bar follows only transfers still moving, sums what several have
/// left, and goes quiet once they end.
void main() {
  test('the tray line follows active transfers and then goes away', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    String line(List<Map<String, Object?>> transfers) => trayTransferLine(
      l10n,
      LinkStatus.fromJson(linkJson(transfers: transfers)),
    );

    expect(trayTransferLine(l10n, null), '');
    final done = transferJson('old', state: 'done', done: 2000000);
    expect(line([done]), '');
    expect(
      line([transferJson('a', name: 'x' * 40), done]),
      l10n.trayTransferSending(25, '${'x' * 31}…', 'Desk PC'),
    );
    expect(
      line([transferJson('a', direction: 'receive', state: 'retrying')]),
      l10n.trayTransferRetrying(25, 'Project', 'Desk PC'),
    );
    // An empty folder has no bytes, and must not divide by them.
    expect(
      line([transferJson('a', total: 0, done: 0)]),
      l10n.trayTransferSending(0, 'Project', 'Desk PC'),
    );
    expect(
      line([
        transferJson('a'),
        transferJson('b', total: 6000000, done: 2000000),
        done,
      ]),
      l10n.trayTransfers('5.5 MB', 2),
    );
  });
}
