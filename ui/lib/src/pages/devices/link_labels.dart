import 'package:isthmus_ui/l10n/app_localizations.dart';
import 'package:isthmus_ui/src/ffi/isthmus_api.dart';
import 'package:isthmus_ui/src/theme/app_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A path kind's name.
String pathLabel(AppLocalizations l10n, PathKind kind) => switch (kind) {
  PathKind.direct => l10n.pathDirect,
  PathKind.lan => l10n.pathLan,
};

/// The icon for how a device is reached.
IconData pathIcon(PathKind kind) => switch (kind) {
  PathKind.direct => AppIcons.cable,
  PathKind.lan => AppIcons.network,
};

/// The icon for the kind of computer a device is.
IconData peerOsIcon(PeerOs os) => switch (os) {
  PeerOs.macos => AppIcons.mac,
  PeerOs.windows || PeerOs.linux || PeerOs.other => AppIcons.pc,
};

final _separators = RegExp(r'[\\/]');

/// The last component of a path, either separator.
String baseName(String path) {
  final parts = path.split(_separators).where((p) => p.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}
