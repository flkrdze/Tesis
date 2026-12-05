import 'package:flutter/material.dart';

import 'speech2text_client.dart';
import 'transcription_settings_store.dart';

class Speech2TextSettingsScreen extends StatefulWidget {
  const Speech2TextSettingsScreen({
    required this.provider,
    required this.apiKeyConfigured,
    required this.onProviderSelected,
    required this.onApiKeyConfigured,
    super.key,
  });

  final TranscriptionProvider provider;
  final bool apiKeyConfigured;
  final ValueChanged<TranscriptionProvider> onProviderSelected;
  final VoidCallback onApiKeyConfigured;

  @override
  State<Speech2TextSettingsScreen> createState() =>
      _Speech2TextSettingsScreenState();
}

class _Speech2TextSettingsScreenState extends State<Speech2TextSettingsScreen> {
  final _apiKeyController = TextEditingController();
  final _settingsStore = TranscriptionSettingsStore();
  late final Speech2TextClient _client = Speech2TextClient();
  late TranscriptionProvider _provider = widget.provider;
  late bool _apiKeyConfigured = widget.apiKeyConfigured;
  bool _isBusy = false;
  String? _error;
  String? _success;

  @override
  void dispose() {
    _apiKeyController.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _selectProvider(TranscriptionProvider provider) async {
    setState(() {
      _isBusy = true;
      _error = null;
      _success = null;
    });
    try {
      await _settingsStore.saveProvider(provider);
      if (!mounted) return;
      setState(() => _provider = provider);
      widget.onProviderSelected(provider);
    } catch (e) {
      if (mounted) setState(() => _error = 'Не удалось сохранить выбор: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _checkAndSaveApiKey() async {
    setState(() {
      _isBusy = true;
      _error = null;
      _success = null;
    });
    try {
      final enteredKey = _apiKeyController.text.trim();
      final apiKey = enteredKey.isNotEmpty
          ? enteredKey
          : await _settingsStore.loadApiKey();
      if (apiKey == null || apiKey.isEmpty) {
        throw const Speech2TextException('Введите ключ API Speech2Text.');
      }

      await _client.validateApiKey(apiKey);
      if (enteredKey.isNotEmpty) {
        await _settingsStore.saveApiKey(enteredKey);
        _apiKeyController.clear();
      }
      await _settingsStore.saveProvider(TranscriptionProvider.speech2text);
      if (!mounted) return;
      setState(() {
        _provider = TranscriptionProvider.speech2text;
        _apiKeyConfigured = true;
        _success = 'Ключ проверен и сохранён. Speech2Text подключён.';
      });
      widget.onProviderSelected(TranscriptionProvider.speech2text);
      widget.onApiKeyConfigured();
    } catch (e) {
      if (mounted) setState(() => _error = 'Не удалось подключить сервис: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _removeApiKey() async {
    setState(() {
      _isBusy = true;
      _error = null;
      _success = null;
    });
    try {
      await _settingsStore.deleteApiKey();
      if (!mounted) return;
      setState(() {
        _apiKeyConfigured = false;
        _provider = TranscriptionProvider.whisper;
        _success = 'Ключ Speech2Text удалён.';
      });
      await _settingsStore.saveProvider(TranscriptionProvider.whisper);
      widget.onProviderSelected(TranscriptionProvider.whisper);
    } catch (e) {
      if (mounted) setState(() => _error = 'Не удалось удалить ключ: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Распознавание со Speech2Text',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Сервис распознаёт речь онлайн, расставляет тайм-коды и разделяет '
          'собеседников. Запись будет загружена в ваш аккаунт Speech2Text; '
          'действуют тариф и условия хранения сервиса.',
        ),
        const SizedBox(height: 16),
        RadioGroup<TranscriptionProvider>(
          groupValue: _provider,
          onChanged: (provider) {
            if (!_isBusy && provider != null) _selectProvider(provider);
          },
          child: Column(
            children: [
              RadioListTile<TranscriptionProvider>(
                value: TranscriptionProvider.whisper,
                title: const Text('Whisper — локально'),
                subtitle: const Text('Распознавание выполняется на устройстве'),
                contentPadding: EdgeInsets.zero,
              ),
              RadioListTile<TranscriptionProvider>(
                value: TranscriptionProvider.speech2text,
                title: const Text('Speech2Text — онлайн'),
                subtitle: Text(
                  _apiKeyConfigured
                      ? 'Ключ сохранён в защищённом хранилище'
                      : 'Сначала добавьте и проверьте ключ API',
                ),
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _apiKeyController,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'Ключ API',
            hintText: _apiKeyConfigured
                ? 'Ключ сохранён; оставьте поле пустым, чтобы проверить его'
                : 'Введите ключ из личного кабинета',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _isBusy ? null : _checkAndSaveApiKey,
          icon: _isBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.cloud_done_outlined),
          label: const Text('Проверить и сохранить ключ'),
        ),
        if (_apiKeyConfigured)
          TextButton.icon(
            onPressed: _isBusy ? null : _removeApiKey,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Удалить сохранённый ключ'),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, style: const TextStyle(color: Colors.red)),
          ),
        if (_success != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _success!,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
        const SizedBox(height: 12),
        const SelectableText(
          'Ключ можно создать в личном кабинете: '
          'https://speech2text.ru/api/v2/docs/readme.ru.md',
        ),
      ],
    );
  }
}
