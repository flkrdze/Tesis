import 'package:flutter/material.dart';

import 'summary_model_store.dart';

class SummaryModelSettingsScreen extends StatefulWidget {
  const SummaryModelSettingsScreen({
    required this.selectedModel,
    required this.isInitialSetup,
    required this.onModelSelected,
    this.isEmbedded = false,
    this.initialError,
    super.key,
  });

  final SummaryModelOption? selectedModel;
  final bool isInitialSetup;
  final ValueChanged<SummaryModelOption?> onModelSelected;
  final bool isEmbedded;
  final String? initialError;

  @override
  State<SummaryModelSettingsScreen> createState() =>
      _SummaryModelSettingsScreenState();
}

class _SummaryModelSettingsScreenState
    extends State<SummaryModelSettingsScreen> {
  final SummaryModelStore _store = SummaryModelStore();
  final Set<String> _downloadedModels = {};
  SummaryModelOption? _selectedModel;
  SummaryModelOption? _busyModel;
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
      final downloaded = <String>{};
      for (final model in summaryModels) {
        if (await _store.isDownloaded(model)) downloaded.add(model.id);
      }
      if (mounted) setState(() => _downloadedModels.addAll(downloaded));
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось проверить модели саммари: $e');
      }
    }
  }

  Future<void> _selectModel(SummaryModelOption model) async {
    try {
      await _store.saveSelectedModel(model);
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

  Future<void> _downloadModel(SummaryModelOption model) async {
    setState(() {
      _busyModel = model;
      _downloadProgress = null;
      _error = null;
    });
    try {
      await _store.download(
        model,
        onProgress: (progress) {
          if (mounted) setState(() => _downloadProgress = progress.fraction);
        },
      );
      if (!mounted) return;
      setState(() => _downloadedModels.add(model.id));
      await _selectModel(model);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось скачать ${model.name}: $e');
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

  Future<void> _deleteModel(SummaryModelOption model) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить модель?'),
        content: Text(
          'Файл ${model.name} (${model.sizeLabel}) будет удалён с устройства.',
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
      await _store.remove(model);
      final wasSelected = _selectedModel?.id == model.id;
      SummaryModelOption? nextSelectedModel = _selectedModel;
      if (wasSelected) {
        nextSelectedModel = null;
        for (final candidate in summaryModels) {
          if (candidate.id != model.id &&
              _downloadedModels.contains(candidate.id)) {
            nextSelectedModel = candidate;
            break;
          }
        }
      }
      await _store.saveSelectedModel(nextSelectedModel);
      if (!mounted) return;
      setState(() {
        _downloadedModels.remove(model.id);
        _selectedModel = nextSelectedModel;
      });
      if (wasSelected) widget.onModelSelected(nextSelectedModel);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось удалить ${model.name}: $e');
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
                widget.isInitialSetup ? 'Настройка саммари' : 'Модель саммари',
              ),
            ),
      body: RadioGroup<String>(
        groupValue: _selectedModel?.id,
        onChanged: (id) {
          if (id == null || _busyModel != null) return;
          for (final model in summaryModels) {
            if (model.id == id) _selectModel(model);
          }
        },
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              widget.isInitialSetup
                  ? 'Выберите модель для создания саммари'
                  : 'Модель для создания саммари',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Модели Qwen3.5 работают на устройстве и поддерживают русский '
              'язык. Указан размер файла весов; во время работы нужно больше '
              'оперативной памяти.',
            ),
            const SizedBox(height: 16),
            for (final model in summaryModels)
              Card(
                child: ListTile(
                  title: Text(model.name),
                  subtitle: Text(
                    '${model.sizeLabel} · качество: ${model.quality}\n'
                    '${model.description}\n'
                    '${_downloadedModels.contains(model.id) ? 'Скачана' : 'Не скачана'}',
                  ),
                  isThreeLine: true,
                  onTap: _busyModel != null
                      ? null
                      : _downloadedModels.contains(model.id)
                      ? () => _selectModel(model)
                      : () => _downloadModel(model),
                  trailing: _busyModel?.id == model.id
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : _downloadedModels.contains(model.id)
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Radio<String>(
                              value: model.id,
                              enabled: _busyModel == null,
                            ),
                            IconButton(
                              tooltip: 'Удалить ${model.name}',
                              onPressed: _busyModel == null
                                  ? () => _deleteModel(model)
                                  : null,
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        )
                      : IconButton(
                          tooltip: 'Скачать ${model.name}',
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
                    ? 'Скачиваю модель ${_busyModel!.name}...'
                    : 'Скачиваю ${_busyModel!.name}: '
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
