import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

class WhisperModelStore {
  static const _fileName = 'selected_whisper_model.txt';

  Future<File> _settingsFile() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$_fileName');
  }

  Future<WhisperModel?> loadSelectedModel() async {
    final file = await _settingsFile();
    if (!await file.exists()) return null;

    final modelName = (await file.readAsString()).trim();
    return switch (modelName) {
      'tiny' => WhisperModel.tiny,
      'base' => WhisperModel.base,
      'small' => WhisperModel.small,
      _ => throw FormatException(
        'Неизвестная модель распознавания: $modelName',
      ),
    };
  }

  Future<void> saveSelectedModel(WhisperModel? model) async {
    final file = await _settingsFile();
    if (model == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.writeAsString(model.modelName, flush: true);
  }
}
