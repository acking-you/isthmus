import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isthmus_ui/src/shell/app_prefs.dart';
import 'package:isthmus_ui/src/updates/release.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';
import 'package:isthmus_ui/src/updates/update_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keep the origin and the proxy on loopback, even if routing regresses.
Future<HttpServer> _server() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  return server;
}

void main() {
  /// A route change applies to the next request, including downloads and
  /// redirects. A direct request carries no credentials from the proxy.
  test('checks and downloads use the current update proxy', () async {
    final origin = await _server();
    final proxy = await _server();
    final prefs = AppPrefs(persist: false);
    final url = Uri.http('127.0.0.1:${origin.port}', '/releases');
    final seen = <(String, String?)>[];
    final payload = utf8.encode('update bytes');
    origin.listen((request) {
      seen.add((
        'direct',
        request.headers.value(HttpHeaders.proxyAuthorizationHeader),
      ));
      request.response.write('direct');
      request.response.close();
    });
    proxy.listen((request) async {
      seen.add((
        request.uri.path,
        request.headers.value(HttpHeaders.proxyAuthorizationHeader),
      ));
      if (request.uri.path == '/download') {
        // A change mid-download only applies to the next request.
        await prefs.setUpdateProxy(const UpdateProxy.direct());
        await request.response.redirect(url.replace(path: '/asset'));
        return;
      }
      request.response.add(payload);
      request.response.close();
    });
    final http = IoUpdateHttp(proxy: () => prefs.updateProxy);
    final folder = await Directory.systemTemp.createTemp('isthmus-proxy-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File.fromUri(folder.uri.resolve('asset'));
    await HttpOverrides.runZoned(() async {
      expect(await http.get(url), payload);
      await prefs.setUpdateProxy(const UpdateProxy.direct());
      expect(utf8.decode(await http.get(url)), 'direct');
      await prefs.setUpdateProxy(
        UpdateProxy.custom('http://用户:密%40码%3B1@127.0.0.1:${proxy.port}'),
      );
      expect(await http.get(url), payload);
      final digest = await http.download(
        url.replace(path: '/download'),
        file,
        size: payload.length,
        onProgress: (_) {},
      );
      expect(digest, sha256.convert(payload).toString());
      expect(await file.readAsBytes(), payload);
      expect(utf8.decode(await http.get(url)), 'direct');
    }, findProxyFromEnvironment: (_, _) => 'PROXY 127.0.0.1:${proxy.port}');
    final auth = 'Basic ${base64Encode(utf8.encode('用户:密@码;1'))}';
    expect(seen, [
      ('/releases', null),
      ('direct', null),
      ('/releases', auth),
      ('/download', auth),
      ('/asset', auth),
      ('direct', null),
    ]);
  });

  /// HTTPS reaches the proxy as CONNECT. Refusal must stop the update
  /// without trying the origin directly or disclosing the password.
  test('a refused tunnel never falls back to a direct connection', () async {
    final proxy = await _server();
    final origin = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(origin.close);
    final seen = <String>[];
    origin.listen((socket) {
      seen.add('direct');
      socket.destroy();
    });
    proxy.listen((request) {
      seen.add(request.method);
      expect(
        request.headers.value(HttpHeaders.proxyAuthorizationHeader),
        'Basic ${base64Encode(utf8.encode('updater:p@ss'))}',
      );
      request.response.statusCode = HttpStatus.proxyAuthenticationRequired;
      request.response.reasonPhrase = 'Refused updater:p@ss';
      request.response.close();
    });
    final http = IoUpdateHttp(
      proxy: () =>
          UpdateProxy.custom('http://updater:p%40ss@127.0.0.1:${proxy.port}'),
    );
    await expectLater(
      http.get(Uri.https('localhost:${origin.port}', '/manifest')),
      throwsA(
        isA<UpdateException>()
            .having((e) => e.kind, 'kind', UpdateFailure.network)
            .having(
              (e) => e.toString(),
              'diagnostic',
              isNot(contains('updater:')),
            ),
      ),
    );
    expect(seen, ['CONNECT']);
  });

  /// A saved custom address must be one endpoint, even for port 80 or
  /// IPv6. A broken preference is neither displayed nor used to connect.
  test('an invalid proxy cannot add a route or expose credentials', () async {
    const proxy = UpdateProxy.custom('http://user:example@[::1]:80/');
    expect(proxy.display, 'http://user:${UpdateProxy.mask}@[::1]:80');
    expect(const UpdateProxy.custom('127.0.0.1:10811').valid, isTrue);
    for (final address in [
      'socks5://localhost:10811',
      'https://localhost:10811',
      'http://localhost',
      'http://.:80',
      'proxy..local:80',
      'localhost:65536',
      'localhost:80/route',
      'localhost:80; DIRECT',
      'localhost:80?password=x',
      'user%3Aname:pass@localhost:80',
      'user:%0D%0A@localhost:80',
      'user:%GG@localhost:80',
      'user:%FF@localhost:80',
    ]) {
      expect(UpdateProxy.custom(address).valid, isFalse);
    }
    const broken = UpdateProxy.custom('http://user:example@proxy:0');
    expect(broken.display, isEmpty);
    final http = IoUpdateHttp(proxy: () => broken);
    await expectLater(
      http.get(Uri.http('127.0.0.1', '/')),
      throwsA(
        isA<UpdateException>().having(
          (e) => e.toString(),
          'diagnostic',
          isNot(contains('example')),
        ),
      ),
    );
  });

  /// Only the active custom address survives a restart. Switching away
  /// must remove the old password from the underlying preference store.
  test('remembering a route never leaves unused credentials behind', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final prefs = AppPrefs();
    await prefs.load();
    expect(prefs.updateProxy.mode, UpdateProxyMode.environment);
    const proxy = UpdateProxy.custom('http://user:example@localhost:10811');
    expect(await prefs.setUpdateProxy(proxy), isTrue);
    final restarted = AppPrefs();
    await restarted.load();
    expect(restarted.updateProxy.address, proxy.address);
    expect(await restarted.setUpdateProxy(const UpdateProxy.direct()), isTrue);
    await prefs.load();
    expect(prefs.updateProxy.mode, UpdateProxyMode.direct);
    expect(store.getKeys().map(store.get).join(), isNot(contains('example')));
    await prefs.setUpdateProxy(proxy);
    await prefs.setUpdateProxy(const UpdateProxy.environment());
    expect(store.getKeys(), isEmpty);
    await store.setString('updateProxy', 'http://user:example@localhost');
    await prefs.load();
    expect(prefs.updateProxy.mode, UpdateProxyMode.custom);
    expect(prefs.updateProxy.valid, isFalse);
    expect(prefs.updateProxy.display, isEmpty);
  });
}
