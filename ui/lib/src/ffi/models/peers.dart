/// File sharing: this device and its peers
/// (`crates/isthmus-link/src/status.rs`).
library;

import 'package:isthmus_ui/src/ffi/models/json.dart';

/// How another device is reached (`PathKind`), best first. Unknown reads as
/// [lan], the path that promises least.
enum PathKind {
  /// A cable straight to the other computer, such as a USB Ethernet adapter
  /// on a KVM's hub.
  direct,

  /// The network both computers are on.
  lan;

  static PathKind parse(Object? raw) =>
      raw == 'direct' ? PathKind.direct : PathKind.lan;
}

/// The system another device runs (`PeerOs`).
enum PeerOs {
  macos,
  windows,
  linux,
  other;

  static PeerOs parse(Object? raw) => switch (raw) {
    'macos' => PeerOs.macos,
    'windows' => PeerOs.windows,
    'linux' => PeerOs.linux,
    _ => PeerOs.other,
  };
}

/// One of this device's addresses (`LocalPath`).
class LocalPath {
  const LocalPath({
    required this.interface,
    required this.address,
    required this.kind,
  });

  factory LocalPath.fromJson(Map<String, Object?> json) => LocalPath(
    interface: jsonString(json['interface']),
    address: jsonString(json['address']),
    kind: PathKind.parse(json['kind']),
  );

  final String interface;
  final String address;
  final PathKind kind;
}

/// This device as others see it (`Me`).
class LinkMe {
  const LinkMe({
    required this.id,
    required this.name,
    required this.os,
    required this.port,
    this.paths = const [],
  });

  factory LinkMe.fromJson(Map<String, Object?> json) => LinkMe(
    id: jsonString(json['id']),
    name: jsonString(json['name']),
    os: PeerOs.parse(json['os']),
    port: jsonInt(json['port'], 0),
    paths: [
      for (final path in jsonList(json['paths']))
        LocalPath.fromJson(jsonMap(path)),
    ],
  );

  final String id;
  final String name;
  final PeerOs os;
  final int port;
  final List<LocalPath> paths;
}

/// How a session with a paired device runs (`ConnectionView`).
class PeerConnection {
  const PeerConnection({
    required this.kind,
    this.interface,
    required this.address,
  });

  factory PeerConnection.fromJson(Map<String, Object?> json) => PeerConnection(
    kind: PathKind.parse(json['kind']),
    interface: json['interface'] is String ? json['interface'] as String : null,
    address: jsonString(json['address']),
  );

  final PathKind kind;
  final String? interface;
  final String address;
}

/// Another Isthmus device (`PeerView`).
class PeerEntry {
  const PeerEntry({
    required this.id,
    required this.name,
    required this.os,
    required this.paired,
    required this.online,
    this.connection,
    this.routes = const [],
  });

  factory PeerEntry.fromJson(Map<String, Object?> json) {
    final connection = json['connection'];
    return PeerEntry(
      id: jsonString(json['id']),
      name: jsonString(json['name']),
      os: PeerOs.parse(json['os']),
      paired: jsonBool(json['paired'], false),
      online: jsonBool(json['online'], false),
      connection: connection is Map
          ? PeerConnection.fromJson(connection.cast<String, Object?>())
          : null,
      routes: [
        for (final kind in jsonList(json['routes'])) PathKind.parse(kind),
      ],
    );
  }

  final String id;
  final String name;
  final PeerOs os;
  final bool paired;

  /// Paired: a session is up. Unpaired: it is seen on the network.
  final bool online;
  final PeerConnection? connection;

  /// The kinds of path it is seen on, best first.
  final List<PathKind> routes;
}
