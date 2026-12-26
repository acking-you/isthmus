import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isthmus_ui/src/ffi/models.dart';
import 'package:isthmus_ui/src/translate/translate_client.dart';

/// A service on loopback that answers every request with [answer].
Future<Uri> _serve(Future<void> Function(HttpRequest request) answer) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen(answer);
  return Uri.http('127.0.0.1:${server.port}', '/v1/responses');
}

String _event(Map<String, Object?> data) =>
    'event: ${data['type']}\ndata: ${jsonEncode(data)}\n\n';

String _delta(String text) =>
    _event({'type': 'response.output_text.delta', 'delta': text});

Future<void> _stream(HttpRequest request, List<List<int>> pieces) async {
  final response = request.response;
  response.headers.contentType = ContentType('text', 'event-stream');
  response.bufferOutput = false;
  for (final piece in pieces) {
    response.add(piece);
    await response.flush();
  }
  await response.close();
}

void main() {
  /// A service's stream arrives in pieces cut anywhere, a character's bytes
  /// included, with keep-alives between them. Only its closing event says
  /// that the text is whole.
  test('a streamed translation arrives whole, wherever it is cut', () async {
    final bytes = utf8.encode(
      ': keep-alive\n\n'
      '${_event({'type': 'response.created'})}'
      '${_delta('你好，')}${_delta('世界 👋')}'
      '${_event({'type': 'response.completed', 'response': {}})}',
    );
    String? authorization;
    Object? body;
    final url = await _serve((request) async {
      authorization = request.headers.value('authorization');
      body = jsonDecode(await utf8.decodeStream(request));
      await _stream(request, [
        for (var i = 0; i < bytes.length; i += 7)
          bytes.sublist(i, i + 7 > bytes.length ? bytes.length : i + 7),
      ]);
    });
    final pieces = await const IoTranslateClient()
        .translate(
          TranslateRequest(url: url, body: const {'a': 1}, key: 'sk-1'),
        )
        .toList();
    expect(pieces, ['你好，', '世界 👋']);
    expect(authorization, 'Bearer sk-1');
    expect(body, {'a': 1});
  });

  /// Each way a service can fail leads the user to a different place, and a
  /// text without its closing event never passes for a whole one.
  test('a failed request says what is wrong', () async {
    Future<TranslateFailure> failure(
      Future<void> Function(HttpRequest request) answer,
    ) async {
      final url = await _serve(answer);
      try {
        await const IoTranslateClient()
            .translate(TranslateRequest(url: url, body: const {}))
            .drain<void>();
      } on TranslateFailure catch (failure) {
        return failure;
      }
      fail('it did not fail');
    }

    Future<void> Function(HttpRequest) status(int code, [Object? error]) =>
        (request) async {
          request.response.statusCode = code;
          request.response.write(jsonEncode({'error': error}));
          await request.response.close();
        };

    Future<void> Function(HttpRequest) whole(String state, Object part) =>
        (request) async {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'status': state,
              'output': [
                {
                  'content': [part],
                },
              ],
            }),
          );
          await request.response.close();
        };
    const text = {'type': 'output_text', 'text': 'half'};
    const refusal = {'type': 'refusal', 'refusal': 'I cannot help with that'};

    for (final (answer, kind) in [
      (status(401), TranslateFailureKind.badKey),
      (status(404), TranslateFailureKind.noResponses),
      (
        status(404, {'code': 'model_not_found', 'message': 'No such model'}),
        TranslateFailureKind.refused,
      ),
      (status(429), TranslateFailureKind.quota),
      (status(500), TranslateFailureKind.refused),
      (
        (HttpRequest request) =>
            _stream(request, [utf8.encode(_delta('half'))]),
        TranslateFailureKind.network,
      ),
      (
        (HttpRequest request) => _stream(request, [
          utf8.encode(_delta('half') + _event({'type': 'response.incomplete'})),
        ]),
        TranslateFailureKind.truncated,
      ),
      // Not streamed, the same endings hold.
      (whole('incomplete', text), TranslateFailureKind.truncated),
      (whole('completed', refusal), TranslateFailureKind.refused),
    ]) {
      expect((await failure(answer)).kind, kind);
    }
    final url = await _serve(whole('completed', text));
    expect(
      await const IoTranslateClient()
          .translate(TranslateRequest(url: url, body: const {}))
          .toList(),
      ['half'],
    );
  });

  /// A redirect must not carry the user's text or key to a server they did
  /// not choose.
  test('a request never follows a redirect', () async {
    var reached = false;
    final elsewhere = await _serve((request) async {
      reached = true;
      await _stream(request, [utf8.encode(_delta('stolen'))]);
    });
    for (final code in [301, 302, 303, 307, 308]) {
      final url = await _serve((request) async {
        request.response.statusCode = code;
        request.response.headers.set('location', '$elsewhere');
        await request.response.close();
      });
      await expectLater(
        const IoTranslateClient().translate(
          TranslateRequest(url: url, body: const {}, key: 'sk-1'),
        ),
        emitsError(isA<TranslateFailure>()),
      );
    }
    expect(reached, isFalse);
  });
}
