import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

class Speech2TextException implements Exception {
  const Speech2TextException(this.message);

  final String message;

  @override
  String toString() => message;
}

class Speech2TextClient {
  Speech2TextClient({
    http.Client? client,
    Uri? baseUri,
    this.pollInterval = const Duration(seconds: 3),
  }) : _client = client ?? http.Client(),
       _baseUri = baseUri ?? Uri.https('speech2text.ru', '/api/v2');

  final http.Client _client;
  final Uri _baseUri;
  final Duration pollInterval;

  Future<void> validateApiKey(String apiKey) async {
    await _getJson('/account', apiKey);
  }

  Future<String> transcribe({
    required File audioFile,
    required String apiKey,
    FutureOr<void> Function(String status)? onStatus,
  }) async {
    await onStatus?.call('Загружаю запись в Speech2Text...');
    final request =
        http.MultipartRequest('POST', _endpoint('/tasks/create/file'))
          ..headers.addAll(_headers(apiKey))
          ..headers['Idempotency-Key'] = _newIdempotencyKey()
          ..fields.addAll({'language': 'ru', 'speakers': 'auto'})
          ..files.add(
            await http.MultipartFile.fromPath('file', audioFile.path),
          );

    final createdTask = await _sendJsonRequest(request);
    final taskId = _stringField(createdTask, 'uuid');

    while (true) {
      await onStatus?.call('Распознаю речь в Speech2Text...');
      final task = await _getJson('/tasks/$taskId', apiKey);
      switch (_stringField(task, 'status')) {
        case 'completed':
          await onStatus?.call('Получаю расшифровку со спикерами...');
          final response = await _getResponse(
            '/tasks/$taskId/result/json',
            apiKey,
          );
          return formatTranscript(response.body);
        case 'failed':
        case 'canceled':
          throw const Speech2TextException(
            'Speech2Text не смог распознать эту запись. '
            'Проверьте задачу и остаток минут в личном кабинете сервиса.',
          );
        case 'awaiting-payment':
          throw const Speech2TextException(
            'Задача Speech2Text ожидает оплаты. Пополните баланс или продлите '
            'тариф в личном кабинете, затем повторите расшифровку.',
          );
        case 'awaiting-password':
          throw const Speech2TextException(
            'Сервис ожидает пароль встречи. Для записей, загруженных из '
            'приложения, этот статус не поддерживается.',
          );
        case 'queued':
        case 'processing':
          await Future<void>.delayed(pollInterval);
        default:
          throw const FormatException(
            'Speech2Text вернул неизвестный статус задачи.',
          );
      }
    }
  }

  String formatTranscript(String responseBody) {
    final decoded = jsonDecode(responseBody);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Speech2Text вернул расшифровку в неизвестном формате.',
      );
    }

    final speakerEntries = decoded['speakers'];
    final chunkEntries = decoded['chunks'];
    if (speakerEntries is! List || chunkEntries is! List) {
      throw const FormatException(
        'В ответе Speech2Text отсутствуют спикеры или фрагменты речи.',
      );
    }

    final speakerNames = <int, String>{};
    for (final entry in speakerEntries) {
      if (entry is! Map<String, dynamic>) continue;
      final id = entry['id'];
      final name = entry['name'];
      if (id is num && name is String && name.trim().isNotEmpty) {
        speakerNames[id.toInt()] = name.trim();
      }
    }

    final lines = <String>[];
    for (final entry in chunkEntries) {
      if (entry is! Map<String, dynamic>) {
        throw const FormatException(
          'Speech2Text вернул некорректный фрагмент расшифровки.',
        );
      }
      final text = entry['text'];
      if (text is! String) {
        throw const FormatException('Speech2Text вернул фрагмент без текста.');
      }
      if (text.trim().isEmpty) continue;

      final time = entry['time'];
      if (time is! Map<String, dynamic> || time['from'] is! num) {
        throw const FormatException(
          'Speech2Text вернул фрагмент без времени начала.',
        );
      }

      final speakerId = entry['speaker'];
      final speakerName = speakerId is num
          ? speakerNames[speakerId.toInt()] ?? 'Спикер ${speakerId.toInt() + 1}'
          : 'Спикер неизвестен';
      final timestamp = _formatTime(time['from'] as num);
      lines.add('[$timestamp] $speakerName: ${text.trim()}');
    }

    if (lines.isEmpty) {
      throw const Speech2TextException(
        'Речь не обнаружена — конспект не создан.',
      );
    }
    return lines.join('\n');
  }

  Future<Map<String, dynamic>> _getJson(String path, String apiKey) async {
    final response = await _getResponse(path, apiKey);
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Speech2Text вернул ответ в неизвестном формате.',
      );
    }
    return decoded;
  }

  Future<http.Response> _getResponse(String path, String apiKey) async {
    final response = await _client.get(
      _endpoint(path),
      headers: _headers(apiKey),
    );
    _checkResponse(response);
    return response;
  }

  Future<Map<String, dynamic>> _sendJsonRequest(
    http.BaseRequest request,
  ) async {
    final streamedResponse = await _client.send(request);
    final response = await http.Response.fromStream(streamedResponse);
    _checkResponse(response);
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Speech2Text вернул ответ в неизвестном формате.',
      );
    }
    return decoded;
  }

  void _checkResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;

    final error = _tryDecodeError(response.body);
    final code = error?['error'];
    final message = switch (code) {
      'api-key-invalid' || 'api-key-missing' => 'Ключ API Speech2Text неверен или не передан. Проверьте его в настройках.',
      'access-denied' || 'ip-not-allowed' || 'tariff-not-supported' =>
        'У вашего аккаунта нет доступа к этому методу API Speech2Text.',
      'file-too-large' => 'Запись слишком большая для загрузки в Speech2Text.',
      'unsupported-format' => 'Формат записи не поддерживается Speech2Text.',
      'invalid-parameters' => 'Speech2Text отклонил параметры задачи. Проверьте настройки языка и спикеров.',
      _ => 'Ошибка Speech2Text (HTTP ${response.statusCode}).',
    };
    throw Speech2TextException(message);
  }

  Map<String, dynamic>? _tryDecodeError(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  Map<String, String> _headers(String apiKey) => {
    'Authorization': 'Bearer $apiKey',
    'Accept': 'application/json',
  };

  Uri _endpoint(String path) =>
      _baseUri.replace(path: '${_baseUri.path}$path', query: null);

  String _stringField(Map<String, dynamic> json, String field) {
    final value = json[field];
    if (value is String && value.isNotEmpty) return value;
    throw FormatException(
      'Speech2Text вернул ответ без обязательного поля $field.',
    );
  }

  String _formatTime(num seconds) {
    final totalSeconds = seconds.floor();
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final remainingSeconds = totalSeconds % 60;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${remainingSeconds.toString().padLeft(2, '0')}';
  }

  String _newIdempotencyKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }

  void close() => _client.close();
}
