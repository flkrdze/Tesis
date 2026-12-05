import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

enum TranscriptionProvider { whisper, speech2text }

class TranscriptionSettingsStore {
  static const _providerFileName = 'transcription_provider.txt';
  static const _apiKeyName = 'speech2text_api_key';
  static const _secureStorage = FlutterSecureStorage();

  Future<File> _providerFile() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$_providerFileName');
  }

  Future<TranscriptionProvider> loadProvider() async {
    final file = await _providerFile();
    if (!await file.exists()) return TranscriptionProvider.whisper;

    return switch ((await file.readAsString()).trim()) {
      'whisper' => TranscriptionProvider.whisper,
      'speech2text' => TranscriptionProvider.speech2text,
      final value => throw FormatException(
        'Неизвестный сервис распознавания: $value',
      ),
    };
  }

  Future<void> saveProvider(TranscriptionProvider provider) async {
    final file = await _providerFile();
    await file.writeAsString(provider.name, flush: true);
  }

  Future<String?> loadApiKey() => _secureStorage.read(key: _apiKeyName);

  Future<bool> hasApiKey() async => (await loadApiKey())?.isNotEmpty ?? false;

  Future<void> saveApiKey(String apiKey) =>
      _secureStorage.write(key: _apiKeyName, value: apiKey);

  Future<void> deleteApiKey() => _secureStorage.delete(key: _apiKeyName);
}
