import 'dart:io';

import 'package:flutter/material.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

import 'whisper_model_downloader.dart';
import 'whisper_model_store.dart';

const availableWhisperModels = [
  WhisperModel.tiny,
  WhisperModel.base,
  WhisperModel.small,
];

int whisperModelMinimumBytes(WhisperModel model) {
  return switch (model) {
    WhisperModel.tiny => 60 * 1024 * 1024,
    WhisperModel.base => 120 * 1024 * 1024,
    WhisperModel.small => 400 * 1024 * 1024,
    _ => throw ArgumentError.value(model, 'model', 'Unsupported model'),
  };
}

String _modelDetails(WhisperModel model) {
  return switch (model) {
    WhisperModel.tiny => '≈ 75 МБ · \nНе рекомендуется',
    WhisperModel.base => '≈ 142 МБ · \nОбычное качество',
    WhisperModel.small => '≈ 466 МБ · \nХорошее качество',
    _ => throw ArgumentError.value(model, 'model', 'Unsupported model'),
  };
}

class WhisperModelSettingsScreen extends StatefulWidget {
  const WhisperModelSettingsScreen({
    required this.selectedModel,
    required this.isInitialSetup,
    required this.onModelSelected,
    this.isEmbedded = false,
    this.initialError,
    super.key,
  });

  final WhisperModel? selectedModel;
  final bool isInitialSetup;
  final ValueChanged<WhisperModel?> onModelSelected;
  final bool isEmbedded;
  final String? initialError;

  @override
  State<WhisperModelSettingsScreen> createState() =>
      _WhisperModelSettingsScreenState();
}

class _WhisperModelSettingsScreenState
    extends State<WhisperModelSettingsScreen> {
  final WhisperController _whisper = WhisperController();
  final WhisperModelDownloader _downloader = const WhisperModelDownloader();
  final WhisperModelStore _modelStore = WhisperModelStore();
  final Set<WhisperModel> _downloadedModels = {};
  WhisperModel? _selectedModel;
  WhisperModel? _busyModel;
  double? _downloadProgress;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedModel = widget.selectedModel;
    _error = widget.initialError;
    _refreshDownloadedModels();
  }

  Future<void> _refreshDownloadedModels() async {
    try {
      final downloaded = <WhisperModel>{};
      for (final model in availableWhisperModels) {
        final file = File(await _whisper.getPath(model));
        if (await file.exists() &&
            await file.length() >= whisperModelMinimumBytes(model)) {
          downloaded.add(model);
        }
      }
      if (mounted) setState(() => _downloadedModels.addAll(downloaded));
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось проверить скачанные модели: $e');
      }
    }
  }

  Future<void> _selectModel(WhisperModel model) async {
    try {
      await _modelStore.saveSelectedModel(model);
      if (!mounted) return;
      setState(() {
        _selectedModel = model;
        _error = null;
      });
      widget.onModelSelected(model);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось сохранить выбор модели: $e');
      }
    }
  }

  Future<void> _downloadModel(WhisperModel model) async {
    setState(() {
      _busyModel = model;
      _downloadProgress = null;
      _error = null;
    });
    try {
      final file = File(await _whisper.getPath(model));
      if (await file.exists() &&
          await file.length() < whisperModelMinimumBytes(model)) {
        await file.delete();
      }
      await _downloader.download(
        uri: model.modelUri,
        destination: file,
        minimumBytes: whisperModelMinimumBytes(model),
        onProgress: (progress) {
          if (mounted) setState(() => _downloadProgress = progress);
        },
      );
      if (!mounted) return;
      setState(() => _downloadedModels.add(model));
      await _selectModel(model);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось скачать модель ${model.modelName}: $e',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busyModel = null;
          _downloadProgress = null;
        });
      }
    }
  }

  Future<void> _deleteModel(WhisperModel model) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить модель?'),
        content: Text(
          'Файл модели ${model.modelName} будет удалён с устройства.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busyModel = model;
      _error = null;
    });
    try {
      final file = File(await _whisper.getPath(model));
      if (await file.exists()) await file.delete();

      final wasSelected = _selectedModel == model;
      WhisperModel? nextSelectedModel = _selectedModel;
      if (wasSelected) {
        nextSelectedModel = null;
        for (final candidate in availableWhisperModels) {
          if (candidate != model && _downloadedModels.contains(candidate)) {
            nextSelectedModel = candidate;
            break;
          }
        }
      }
      await _modelStore.saveSelectedModel(nextSelectedModel);
      if (!mounted) return;
      setState(() {
        _downloadedModels.remove(model);
        _selectedModel = nextSelectedModel;
      });
      if (wasSelected) widget.onModelSelected(nextSelectedModel);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = 'Не удалось удалить модель ${model.modelName}: $e',
        );
      }
    } finally {
      if (mounted) setState(() => _busyModel = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.isEmbedded
          ? null
          : AppBar(
              automaticallyImplyLeading: !widget.isInitialSetup,
              title: Text(
                widget.isInitialSetup
                    ? 'Настройка распознавания'
                    : 'Модель речи',
              ),
            ),
      body: RadioGroup<WhisperModel>(
        groupValue: _selectedModel,
        onChanged: (model) {
          if (model != null && _busyModel == null) _selectModel(model);
        },
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              widget.isInitialSetup
                  ? 'Выберите модель распознавания'
                  : 'Модель для распознавания речи',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              widget.isInitialSetup
                  ? 'Модель скачивается один раз и работает на устройстве. '
                        'Чем она больше, тем выше качество и требования к памяти.'
                  : 'Скачивайте модели и переключайтесь между уже загруженными. '
                        'Удалите ненужные, чтобы освободить место.',
            ),
            const SizedBox(height: 16),
            for (final model in availableWhisperModels)
              Card(
                child: ListTile(
                  title: Text(model.modelName),
                  subtitle: Text(
                    '${_modelDetails(model)}\n'
                    '${_downloadedModels.contains(model) ? 'Скачана' : 'Не скачана'}',
                  ),
                  isThreeLine: true,
                  onTap: _busyModel != null
                      ? null
                      : _downloadedModels.contains(model)
                      ? () => _selectModel(model)
                      : () => _downloadModel(model),
                  trailing: _busyModel == model
                      ? Text(
                          _downloadProgress == null
                              ? '…'
                              : '${(_downloadProgress! * 100).round()}%',
                          style: Theme.of(context).textTheme.labelLarge,
                        )
                      : _downloadedModels.contains(model)
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Radio<WhisperModel>(
                              value: model,
                              enabled: _busyModel == null,
                            ),
                            IconButton(
                              tooltip: 'Удалить модель ${model.modelName}',
                              onPressed: _busyModel == null
                                  ? () => _deleteModel(model)
                                  : null,
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        )
                      : IconButton(
                          tooltip: 'Скачать модель ${model.modelName}',
                          onPressed: _busyModel == null
                              ? () => _downloadModel(model)
                              : null,
                          icon: const Icon(Icons.download_outlined),
                        ),
                ),
              ),
            if (_busyModel != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _downloadProgress),
              const SizedBox(height: 8),
              Text(
                _downloadProgress == null
                    ? 'Скачиваю модель ${_busyModel!.modelName}...'
                    : 'Скачиваю ${_busyModel!.modelName}: '
                          '${(_downloadProgress! * 100).round()}%',
                textAlign: TextAlign.center,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
