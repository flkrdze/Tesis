import 'dart:io';

import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

class SummaryModelOption {
  const SummaryModelOption({
    required this.id,
    required this.name,
    required this.repo,
    required this.fileName,
    required this.sizeBytes,
    required this.quality,
    required this.description,
  });

  final String id;
  final String name;
  final String repo;
  final String fileName;
  final int sizeBytes;
  final String quality;
  final String description;

  ModelSource get source =>
      ModelSource.huggingFace(repoId: repo, filePath: fileName);

  LlamaModel get llamaModel => LlamaModel(source);

  String get sizeLabel => '${(sizeBytes / 1000000000).toStringAsFixed(2)} ГБ';
}

const summaryModels = [
  SummaryModelOption(
    id: 'qwen35-08b-q8',
    name: 'Qwen3.5 0.8B · Q8_0',
    repo: 'unsloth/Qwen3.5-0.8B-GGUF',
    fileName: 'Qwen3.5-0.8B-Q8_0.gguf',
    sizeBytes: 811843840,
    quality: 'базовое',
    description: 'Самая компактная, быстрее работает на слабых устройствах.',
  ),
  SummaryModelOption(
    id: 'qwen35-2b-q4',
    name: 'Qwen3.5 2B · Q4_K_M',
    repo: 'unsloth/Qwen3.5-2B-GGUF',
    fileName: 'Qwen3.5-2B-Q4_K_M.gguf',
    sizeBytes: 1280835840,
    quality: 'хорошее',
    description: 'Баланс качества саммари, скорости и размера.',
  ),
  SummaryModelOption(
    id: 'qwen35-4b-q4',
    name: 'Qwen3.5 4B · Q4_K_M',
    repo: 'unsloth/Qwen3.5-4B-GGUF',
    fileName: 'Qwen3.5-4B-Q4_K_M.gguf',
    sizeBytes: 2740937888,
    quality: 'лучшее',
    description: 'Наиболее качественный вариант; рекомендуется от 6 ГБ ОЗУ.',
  ),
];

class SummaryModelStore {
  static const _selectedModelFileName = 'selected_summary_model.txt';
  final DefaultModelDownloadManager _downloadManager =
      DefaultModelDownloadManager();

  ModelFileStore get fileStore =>
      ModelFileStore(downloadManager: _downloadManager);

  Future<SummaryModelOption?> loadSelectedModel() async {
    final file = await _settingsFile();
    if (!await file.exists()) return null;

    final id = (await file.readAsString()).trim();
    for (final model in summaryModels) {
      if (model.id == id) return model;
    }
    throw FormatException('Неизвестная модель саммари: $id');
  }

  Future<void> saveSelectedModel(SummaryModelOption? model) async {
    final file = await _settingsFile();
    if (model == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.writeAsString(model.id, flush: true);
  }

  Future<bool> isDownloaded(SummaryModelOption model) async {
    final entry = await _downloadManager.get(model.source.cacheKey);
    if (entry == null) return false;
    final file = File(entry.filePath);
    return await file.exists() && await file.length() == model.sizeBytes;
  }

  Future<ModelCacheEntry> download(
    SummaryModelOption model, {
    ModelDownloadProgressCallback? onProgress,
  }) async {
    final cached = await _downloadManager.get(model.source.cacheKey);
    if (cached != null) {
      final cachedFile = File(cached.filePath);
      if (!await cachedFile.exists() ||
          await cachedFile.length() != model.sizeBytes) {
        await _downloadManager.remove(model.source.cacheKey);
      }
    }
    final entry = await _downloadManager.ensureModel(
      model.source,
      onProgress: onProgress,
    );
    final file = File(entry.filePath);
    if (!await file.exists() || await file.length() != model.sizeBytes) {
      await _downloadManager.remove(model.source.cacheKey);
      throw StateError(
        'Размер файла ${model.fileName} не совпадает с каталогом модели.',
      );
    }
    return entry;
  }

  Future<void> remove(SummaryModelOption model) =>
      _downloadManager.remove(model.source.cacheKey);

  Future<File> _settingsFile() async {
    final directory = await getApplicationDocumentsDirectory();
    return File('${directory.path}/$_selectedModelFileName');
  }
}
