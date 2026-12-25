/// The conversation with a translation service: one Responses API request,
/// answered as a stream of text. Rust prepares the request
/// (`translate_prepare`); nothing here chooses a server or a key.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/updates/update_proxy.dart';

enum TranslateFailureKind {
  /// No service is set up.
  notConfigured,

  /// The service refused the key (401).
  badKey,

  /// The address does not speak the Responses API.
  noResponses,

  /// The service could not be reached, or stopped answering.
  network,

  /// Too many requests, or no quota left (429).
  quota,

  /// The service answered with an error of its own.
  refused,

  /// Liftgate is not running and did not start.
  liftgate,

  /// The model stopped before the end of the translation.
  truncated,

  /// Isthmus itself failed.
  internal,
}

/// Why a translation did not come. [detail] is a sentence of the service's
/// or the library's, for a person; it is never parsed.
class TranslateFailure implements Exception {
  const TranslateFailure(
    this.kind, {
    this.host = '',
    this.status,
    this.detail = '',
  });

  final TranslateFailureKind kind;

  /// The server asked, with its port when it is not the usual one.
  final String host;

  /// The HTTP status, when there was one.
  final int? status;
  final String detail;

  @override
  String toString() => 'TranslateFailure(${kind.name}, $host, $status)';
}

/// What the translator asks of the network. An interface, so a fake that
/// forgets a method does not compile.
abstract interface class TranslateClient {
  /// Sends [request] and answers the translation as it is written. Fails
  /// with a [TranslateFailure]; cancelling the subscription hangs up.
  Stream<String> translate(TranslateRequest request, {UpdateProxy proxy});

  /// The names of the models at [service], or none when it lists none.
  Future<List<String>> models(Translation service, {UpdateProxy proxy});

  /// Whether a gateway answers at [health].
  Future<bool> healthy(Uri health);
}

/// [TranslateClient] over `dart:io`.
class IoTranslateClient implements TranslateClient {
  const IoTranslateClient({
    this.connectTimeout = const Duration(seconds: 10),
    this.silence = const Duration(seconds: 120),
  });

  final Duration connectTimeout;

  /// How long the service may say nothing. A reasoning model thinks for a
  /// while before its first word; the user can stop it at any time.
  final Duration silence;

  /// An error's body, and a list of models, end here.
  static const _limit = 1 << 20;

  @override
  Stream<String> translate(
    TranslateRequest request, {
    UpdateProxy proxy = const UpdateProxy.environment(),
  }) {
    HttpClient? client;
    late final StreamController<String> controller;
    var cancelled = false;
    controller = StreamController(
      onListen: () async {
        try {
          final HttpClient connection;
          try {
            connection = client = _client(request.url, proxy);
          } on FormatException {
            // The proxy's address is not one: nothing can be reached.
            throw TranslateFailure(
              TranslateFailureKind.network,
              host: _host(request.url),
            );
          }
          await _run(connection, request, (text) {
            if (!cancelled) controller.add(text);
          });
        } catch (error, stack) {
          if (!cancelled) {
            controller.addError(_failure(error, request.url), stack);
          }
        } finally {
          client?.close(force: true);
          unawaited(controller.close());
        }
      },
      onCancel: () {
        cancelled = true;
        client?.close(force: true);
      },
    );
    return controller.stream;
  }

  Future<void> _run(
    HttpClient client,
    TranslateRequest request,
    void Function(String) onText,
  ) async {
    final call = await client.postUrl(request.url);
    // A redirect could carry the text, and the key, to another server.
    call.followRedirects = false;
    _headers(call, request.key);
    call.headers.contentType = ContentType.json;
    call.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
    final body = utf8.encode(jsonEncode(request.body));
    call.contentLength = body.length;
    call.add(body);
    final response = await call.close().timeout(silence);
    if (response.statusCode != HttpStatus.ok) {
      throw _refusal(
        response.statusCode,
        await _read(response).timeout(silence),
        request.url,
      );
    }
    final type = response.headers.contentType?.mimeType;
    if (type == 'application/json') {
      // Asked to stream, it answered in one piece all the same.
      final answer = jsonDecode(await _read(response).timeout(silence));
      final text = _outputText(answer);
      if (text.isNotEmpty) onText(text);
      return _end(answer, request.url, wrote: text.isNotEmpty);
    }
    if (type != 'text/event-stream') throw _noResponses(request.url);
    await _events(response.timeout(silence), request.url, onText);
  }

  Future<void> _events(
    Stream<List<int>> bytes,
    Uri url,
    void Function(String) onText,
  ) async {
    var wrote = false;
    void write(String text) {
      if (text.isEmpty) return;
      wrote = true;
      onText(text);
    }

    await for (final data in serverSentEvents(bytes)) {
      if (data == '[DONE]') break;
      final Object? event;
      try {
        event = jsonDecode(data);
      } on FormatException {
        continue;
      }
      if (event is! Map) continue;
      switch (event['type']) {
        case 'response.output_text.delta':
          if (event['delta'] case final String delta) write(delta);
        case 'response.completed' || 'response.incomplete' || 'response.failed':
          final response = event['response'];
          if (!wrote) write(_outputText(response));
          return _end(
            response,
            url,
            wrote: wrote,
            status: '${event['type']}'.substring('response.'.length),
          );
        case 'error':
          throw _reported(event['error'] ?? event, url);
      }
    }
    // Without the closing event the text may stop in the middle.
    throw TranslateFailure(TranslateFailureKind.network, host: _host(url));
  }

  /// Returns when [response], a `Response` object that will not change any
  /// more, is a whole translation of which something was written, and says
  /// what is wrong with it otherwise.
  static void _end(
    Object? response,
    Uri url, {
    required bool wrote,
    String? status,
  }) {
    final fields = _map(response);
    final refusal = _refusalText(response);
    switch (status ?? fields['status']) {
      case 'failed' || 'cancelled':
        throw _reported(fields['error'], url);
      case _ when refusal.isNotEmpty:
        throw _reported(refusal, url);
      case 'incomplete':
        throw TranslateFailure(
          TranslateFailureKind.truncated,
          host: _host(url),
        );
      // A service that leaves the state out has said all it has to say.
      case 'completed' || null when wrote:
        return;
      case 'completed':
        throw TranslateFailure(TranslateFailureKind.refused, host: _host(url));
      default:
        throw _noResponses(url);
    }
  }

  @override
  Future<List<String>> models(
    Translation service, {
    UpdateProxy proxy = const UpdateProxy.environment(),
  }) async {
    final path = service.base.path;
    final url = service.base.replace(
      path: '${path.endsWith('/') ? path : '$path/'}models',
    );
    final client = _client(url, proxy);
    try {
      return await () async {
        final call = await client.getUrl(url);
        call.followRedirects = false;
        _headers(call, service.request.key);
        final response = await call.close();
        if (response.statusCode != HttpStatus.ok) return const <String>[];
        final answer = jsonDecode(await _read(response));
        final data = answer is Map ? answer['data'] : null;
        return [
          if (data is List)
            for (final model in data)
              if (model case {'id': final String id}) id,
        ];
      }().timeout(connectTimeout);
    } catch (_) {
      // A list is a convenience: the name can be typed.
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<bool> healthy(Uri health) async {
    final client = _client(health, const UpdateProxy.environment());
    try {
      return await () async {
        final call = await client.getUrl(health);
        final response = await call.close();
        await response.drain<void>();
        return response.statusCode == HttpStatus.ok;
      }().timeout(const Duration(seconds: 3));
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// This computer and the local network are asked directly; anything else
  /// goes the way the updater does.
  HttpClient _client(Uri url, UpdateProxy proxy) {
    final client = HttpClient()..connectionTimeout = connectTimeout;
    if (isLocalHost(url.host)) {
      client.findProxy = (_) => 'DIRECT';
    } else {
      proxy.applyTo(client);
    }
    return client;
  }

  static void _headers(HttpClientRequest call, String? key) {
    call.headers.set(HttpHeaders.userAgentHeader, 'Isthmus');
    if (key != null) {
      call.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    }
  }

  /// At most [_limit] bytes of [response], as text.
  static Future<String> _read(HttpClientResponse response) async {
    final body = BytesBuilder(copy: false);
    await for (final chunk in response) {
      body.add(chunk);
      if (body.length > _limit) break;
    }
    return utf8.decode(body.takeBytes(), allowMalformed: true);
  }
}

/// The data of each server-sent event in [bytes]. A comment, such as a
/// keep-alive, and an event the stream ends in the middle of are dropped.
Stream<String> serverSentEvents(Stream<List<int>> bytes) async* {
  final data = <String>[];
  final lines = bytes
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in lines) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield data.join('\n');
      data.clear();
    } else if (line.startsWith('data:')) {
      data.add(line.substring(line.startsWith('data: ') ? 6 : 5));
    }
  }
}

/// Whether [host] is this computer or on the local network, where a proxy
/// has no business.
bool isLocalHost(String host) {
  final name = host.toLowerCase();
  if (name == 'localhost' ||
      name.endsWith('.localhost') ||
      name.endsWith('.local')) {
    return true;
  }
  final address = InternetAddress.tryParse(name);
  if (address == null) return false;
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  return switch (bytes) {
    [10, _, _, _] || [192, 168, _, _] => true,
    [172, final second, _, _] => second >= 16 && second < 32,
    // The shared range Tailscale and its like hand out.
    [100, final second, _, _] => second >= 64 && second < 128,
    _ => bytes.length == 16 && bytes[0] & 0xfe == 0xfc,
  };
}

String _host(Uri url) => url.hasPort ? '${url.host}:${url.port}' : url.host;

Map<String, Object?> _map(Object? value) =>
    value is Map ? value.cast<String, Object?>() : const {};

TranslateFailure _noResponses(Uri url, [int? status]) => TranslateFailure(
  TranslateFailureKind.noResponses,
  host: _host(url),
  status: status,
);

/// Everything a `Response` object says, for a service that does not stream.
String _outputText(Object? response) => _parts(response, 'output_text', 'text');

/// The model's own words for not translating the text.
String _refusalText(Object? response) =>
    _parts(response, 'refusal', 'refusal').trim();

String _parts(Object? response, String type, String field) {
  final text = StringBuffer();
  final output = _map(response)['output'];
  for (final item in output is List ? output : const <Object?>[]) {
    final content = _map(item)['content'];
    for (final part in content is List ? content : const <Object?>[]) {
      final fields = _map(part);
      if (fields['type'] != type) continue;
      if (fields[field] case final String piece) text.write(piece);
    }
  }
  return '$text';
}

/// A service's error, from an HTTP answer that is not 200.
TranslateFailure _refusal(int status, String body, Uri url) {
  Object? error;
  try {
    error = _map(jsonDecode(body))['error'];
  } on FormatException {
    // An error page. The status says enough.
  }
  final detail = _sentence(error);
  // A gateway answers 404 for a model it does not know too, and says so.
  final kind = switch (status) {
    401 => TranslateFailureKind.badKey,
    404 || 405 when detail.isEmpty || !_namesModel(error) =>
      TranslateFailureKind.noResponses,
    429 => TranslateFailureKind.quota,
    >= 300 && < 400 => TranslateFailureKind.noResponses,
    _ => TranslateFailureKind.refused,
  };
  return TranslateFailure(
    kind,
    host: _host(url),
    status: status,
    detail: detail,
  );
}

bool _namesModel(Object? error) {
  final fields = _map(error);
  return '${fields['code']} ${fields['param']}'.contains('model');
}

/// An error a service reports inside a stream that had begun.
TranslateFailure _reported(Object? error, Uri url) => TranslateFailure(
  '${_map(error)['code']}'.contains(RegExp('rate_limit|quota'))
      ? TranslateFailureKind.quota
      : TranslateFailureKind.refused,
  host: _host(url),
  detail: _sentence(error),
);

/// The error's own message, on one line and no longer than a notice.
String _sentence(Object? error) {
  final message = error is String ? error : _map(error)['message'];
  if (message is! String) return '';
  final line = message.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.length > 200 ? '${line.substring(0, 200)}…' : line;
}

TranslateFailure _failure(Object error, Uri url) => error is TranslateFailure
    ? error
    : error is FormatException
    ? _noResponses(url)
    : TranslateFailure(TranslateFailureKind.network, host: _host(url));
