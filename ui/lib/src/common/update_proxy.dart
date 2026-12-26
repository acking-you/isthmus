/// Only the updater's HTTP clients receive this setting. Each request uses
/// one route, including the redirects from GitHub to its download hosts.
library;

import 'dart:io';

enum UpdateProxyMode { environment, direct, custom }

/// A saved custom address can be malformed. Keep it distinct from the
/// default so a broken setting can never silently bypass the proxy.
class UpdateProxy {
  const UpdateProxy.environment()
    : mode = UpdateProxyMode.environment,
      address = '';
  const UpdateProxy.direct() : mode = UpdateProxyMode.direct, address = '';
  const UpdateProxy.custom(this.address) : mode = UpdateProxyMode.custom;

  final UpdateProxyMode mode;

  /// For persistence only. Use [display] anywhere the user can see it.
  final String address;

  /// Require an explicit port, including 80 (which Uri.hasPort omits).
  /// Accept an HTTP authority, with or without its scheme or trailing slash.
  static final _address = RegExp(
    r'^(?:http://)?((?:[^@/?#\\\s]+@)?'
    r'(?:\[[a-f0-9:.]+\]|[a-z0-9_][a-z0-9_.-]*):[0-9]{1,5})/?$',
    caseSensitive: false,
  );
  static final _badEscape = RegExp(r'%(?![a-fA-F0-9]{2})');
  static final _control = RegExp(r'[\x00-\x1f\x7f]');

  /// Uri normalizes Unicode credentials to UTF-8 escapes. Decode only
  /// after separating them from the host, so a delimiter in the password
  /// can never change the proxy or add another route.
  _Endpoint? get _endpoint {
    final match = _address.firstMatch(address.trim());
    if (match == null ||
        address.contains(mask) ||
        _badEscape.hasMatch(address)) {
      return null;
    }
    final uri = Uri.tryParse('http://${match[1]}');
    if (uri == null ||
        uri.host.contains('..') ||
        uri.port < 1 ||
        uri.port > 65535) {
      return null;
    }
    final info = uri.userInfo;
    if (info.isEmpty) return (uri: uri, user: '', password: '');
    final colon = info.indexOf(':');
    if (colon <= 0 || colon == info.length - 1) return null;
    try {
      final user = Uri.decodeComponent(info.substring(0, colon));
      final password = Uri.decodeComponent(info.substring(colon + 1));
      if (user.contains(':') ||
          _control.hasMatch(user) ||
          _control.hasMatch(password)) {
        return null;
      }
      return (uri: uri.replace(userInfo: ''), user: user, password: password);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  bool get valid => mode != UpdateProxyMode.custom || _endpoint != null;

  static const mask = '••••';

  /// Never display unparsed input. Even a broken address can contain a
  /// password, and the editor may be opened on a shared screen.
  String get display {
    final endpoint = _endpoint;
    if (endpoint == null) return '';
    final user = endpoint.user.isEmpty
        ? ''
        : '${Uri.encodeComponent(endpoint.user)}:$mask@';
    return 'http://$user${_hostPort(endpoint.uri)}';
  }

  static String _hostPort(Uri uri) {
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    return '$host:${uri.port}';
  }

  /// Authenticate the proxy, never the HTTPS server inside the tunnel.
  /// Keeping credentials out of findProxy also keeps them out of errors
  /// that include the route string.
  void applyTo(HttpClient client) {
    switch (mode) {
      case UpdateProxyMode.environment:
        client.findProxy = HttpClient.findProxyFromEnvironment;
      case UpdateProxyMode.direct:
        client.findProxy = (_) => 'DIRECT';
      case UpdateProxyMode.custom:
        final endpoint = _endpoint;
        if (endpoint == null) {
          throw const FormatException('Invalid HTTP update proxy');
        }
        final uri = endpoint.uri;
        final route = 'PROXY ${_hostPort(uri)}';
        client.findProxy = (_) => route;
        if (endpoint.user.isNotEmpty) {
          client.addProxyCredentials(
            uri.host,
            uri.port,
            '',
            HttpClientBasicCredentials(endpoint.user, endpoint.password),
          );
        }
    }
  }
}

typedef _Endpoint = ({Uri uri, String user, String password});
