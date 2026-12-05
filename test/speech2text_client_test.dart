import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:meeting_ai/speech2text_client.dart';

void main() {
  group('Speech2TextClient', () {
    test('formats timestamped chunks with speaker names', () {
      final client = Speech2TextClient();
      addTearDown(client.close);

      final transcription = client.formatTranscript(
        jsonEncode({
          'speakers': [
            {'id': 0, 'name': 'Спикер 1'},
            {'id': 1, 'name': 'Алексей'},
          ],
          'chunks': [
            {
              'speaker': 1,
              'time': {'from': 65.8, 'to': 70.0},
              'text': 'Обсудим план.',
            },
            {
              'speaker': 0,
              'time': {'from': 3600, 'to': 3602},
              'text': 'Хорошо.',
            },
          ],
        }),
      );

      expect(
        transcription,
        '[00:01:05] Алексей: Обсудим план.\n'
        '[01:00:00] Спикер 1: Хорошо.',
      );
    });

    test(
      'uploads recording, waits for completion and downloads diarized JSON',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'speech2text_client_test_',
        );
        addTearDown(() => directory.delete(recursive: true));
        final audioFile = File('${directory.path}/meeting.wav')
          ..writeAsBytesSync(List<int>.filled(1024, 1));
        final client = Speech2TextClient(
          client: _FakeHttpClient((request) async {
            expect(request.headers['authorization'], 'Bearer test-api-key');

            if (request.url.path == '/api/v2/tasks/create/file') {
              expect(request.method, 'POST');
              expect(request.headers['idempotency-key'], isNotEmpty);
              expect(request, isA<http.MultipartRequest>());
              final multipartRequest = request as http.MultipartRequest;
              expect(multipartRequest.fields, {
                'language': 'ru',
                'speakers': 'auto',
              });
              expect(multipartRequest.files.single.field, 'file');
              return _jsonResponse({'uuid': 'task-123', 'status': 'queued'});
            }
            if (request.url.path == '/api/v2/tasks/task-123') {
              return _jsonResponse({'uuid': 'task-123', 'status': 'completed'});
            }
            if (request.url.path == '/api/v2/tasks/task-123/result/json') {
              return _jsonResponse({
                'speakers': [
                  {'id': 0, 'name': 'Спикер 1'},
                ],
                'chunks': [
                  {
                    'speaker': 0,
                    'time': {'from': 0, 'to': 4.5},
                    'text': 'Начинаем встречу.',
                  },
                ],
              });
            }
            throw StateError('Unexpected request: ${request.url}');
          }),
          pollInterval: Duration.zero,
        );
        addTearDown(client.close);

        final transcription = await client.transcribe(
          audioFile: audioFile,
          apiKey: 'test-api-key',
        );

        expect(transcription, '[00:00:00] Спикер 1: Начинаем встречу.');
      },
    );

    test(
      'surfaces API authentication errors without exposing credentials',
      () async {
        final client = Speech2TextClient(
          client: _FakeHttpClient((request) async {
            return _jsonResponse({
              'error': 'api-key-invalid',
              'message': 'Invalid key',
            }, statusCode: 401);
          }),
        );
        addTearDown(client.close);

        await expectLater(
          client.validateApiKey('secret-value'),
          throwsA(
            isA<Speech2TextException>()
                .having(
                  (error) => error.message,
                  'message',
                  contains('Ключ API'),
                )
                .having(
                  (error) => error.toString(),
                  'error text',
                  isNot(contains('secret-value')),
                ),
          ),
        );
      },
    );
  });
}

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _jsonResponse(Object body, {int statusCode = 200}) {
  return http.StreamedResponse(
    Stream.value(Uint8List.fromList(utf8.encode(jsonEncode(body)))),
    statusCode,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}
