/// The JSON shapes `isthmus_call_json` answers with, as Dart values.
///
/// They mirror the serde forms of the Rust types in
/// `crates/isthmus-input/src/{settings,status,context,device}.rs` and
/// `crates/isthmus-link/src/status.rs`, and in `models/translate.dart` those
/// of `crates/isthmus-translate` (camelCase). Each file in `models/` holds
/// one subject; this file exports them all.
/// Every reader is tolerant: a missing field takes the Rust default, and an
/// enum value this build does not know reads as the variant Rust's
/// `#[serde(other)]` picks, so a newer library never crashes an older app.
///
/// [Settings] is different from the rest: it is written back, so it keeps the
/// raw JSON map it was read from and every edit is made on a copy of that map.
/// Keys a newer library added survive a round trip through this app.
library;

export 'models/json.dart' show jsonEquals;
export 'models/app_rules.dart';
export 'models/awake.dart';
export 'models/change.dart';
export 'models/clipboard.dart';
export 'models/devices.dart';
export 'models/keyboard_settings.dart';
export 'models/link_status.dart';
export 'models/mouse_settings.dart';
export 'models/pairing.dart';
export 'models/peers.dart';
export 'models/settings.dart';
export 'models/status.dart';
export 'models/system.dart';
export 'models/transfers.dart';
export 'models/translate.dart';
