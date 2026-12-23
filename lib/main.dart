import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:llamadart/llamadart.dart';
import 'package:whisper_ggml/whisper_ggml.dart';
import 'package:meeting_ai/meeting_note_store.dart';
import 'package:meeting_ai/model_settings.dart';
import 'package:meeting_ai/speech2text_client.dart';
import 'package:meeting_ai/summary_model_store.dart';
import 'package:meeting_ai/transcription_settings_store.dart';
import 'package:meeting_ai/whisper_model_settings.dart';
import 'package:meeting_ai/whisper_model_store.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

const _summarySystemPrompt = '''
Ты делаешь заметки по рабочим встречам. Тебе дают транскрипцию разговора. Напиши по ней заметку на русском языке.

Правила:
- Пиши только то, что есть в тексте. Ничего не добавляй от себя.
- Имена, числа, даты и названия копируй как в тексте.
- Если в тексте есть обозначения спикеров, не путай их; приписывай реплики и решения правильному спикеру. Не выдумывай имена.
- Если задач или решений в тексте нет, пропусти этот раздел целиком.
- Пиши коротко: одна мысль в одном пункте.

Формат заметки:

## Кратко
Несколько предложений: о чём была встреча.

## Основные темы
- тема: что обсуждали

## Решения
- что решили

## Задачи
- что сделать (кто, срок, если названы)

Выводи только заметку. Без вступления и пояснений.''';

const _titleSystemPrompt = '''
Ты придумываешь короткие и понятные названия для конспектов рабочих встреч.
Ответь только названием, без кавычек, пояснений и Markdown.
''';

const _backgroundProcessingChannel = MethodChannel(
  'meeting_ai/background_processing',
);
const _quickSettingsChannel = MethodChannel('meeting_ai/quick_settings');

void main() {
  runApp(const MeetingAIApp());
}

class MeetingAIApp extends StatefulWidget {
  const MeetingAIApp({super.key});

  @override
  State<MeetingAIApp> createState() => _MeetingAIAppState();
}

class _MeetingAIAppState extends State<MeetingAIApp> {
  static final ThemeData _lightTheme = ThemeData(
    colorSchemeSeed: Colors.indigo,
    useMaterial3: true,
  );
  static final ThemeData _darkTheme = ThemeData(
    colorSchemeSeed: Colors.indigo,
    brightness: Brightness.dark,
    useMaterial3: true,
  );

  ThemeMode _themeMode = ThemeMode.light;

  void _toggleTheme() {
    setState(() {
      _themeMode = _themeMode == ThemeMode.light
          ? ThemeMode.dark
          : ThemeMode.light;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tesis',
      debugShowCheckedModeBanner: false,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: _themeMode,
      home: HomeScreen(onToggleTheme: _toggleTheme),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onToggleTheme});

  final VoidCallback onToggleTheme;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final WhisperController _whisper = WhisperController();
  final MeetingNoteStore _noteStore = MeetingNoteStore();
  final TranscriptionSettingsStore _transcriptionSettingsStore =
      TranscriptionSettingsStore();
  final Speech2TextClient _speech2TextClient = Speech2TextClient();
  bool _isTranscribing = false;
  AudioRecorder? _recorder;
  LlamaEngine? _llamaEngine;

  AudioRecorder get _audioRecorder => _recorder ??= AudioRecorder();

  bool _isRecording = false;
  bool _isBusy = false;
  bool _isLoadingWhisperModel = true;
  bool _isLoadingSummaryModel = true;
  bool _isLoadingTranscriptionSettings = true;
  bool _speech2TextApiKeyConfigured = false;
  String? _error;
  String? _whisperModelError;
  String? _summaryModelError;
  List<MeetingNote> _notes = [];
  WhisperModel? _selectedWhisperModel;
  SummaryModelOption? _selectedSummaryModel;
  TranscriptionProvider _selectedTranscriptionProvider =
      TranscriptionProvider.whisper;
  final SummaryModelStore _summaryModelStore = SummaryModelStore();
  String? _activeRecordingPath;
  String _processingStatus = '';
  double? _modelDownloadProgress;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _quickSettingsChannel.setMethodCallHandler((call) async {
        if (call.method != 'startRecording') {
          throw MissingPluginException(
            'Unknown quick settings method: ${call.method}',
          );
        }
        await _quickSettingsChannel.invokeMethod<void>('ackStartRecording');
        await _startRecording();
      });
      unawaited(_consumeQuickStartRequest());
    }
    _loadNotes();
    _loadWhisperModel();
    _loadSummaryModel();
    _loadTranscriptionSettings();
  }

  Future<void> _loadTranscriptionSettings() async {
    try {
      final provider = await _transcriptionSettingsStore.loadProvider();
      final apiKeyConfigured = await _transcriptionSettingsStore.hasApiKey();
      if (mounted) {
        setState(() {
          _selectedTranscriptionProvider = provider;
          _speech2TextApiKeyConfigured = apiKeyConfigured;
          _isLoadingTranscriptionSettings = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Не удалось загрузить настройки Speech2Text: $e';
          _isLoadingTranscriptionSettings = false;
        });
      }
    }
  }

  Future<void> _consumeQuickStartRequest() async {
    try {
      final shouldStart = await _quickSettingsChannel.invokeMethod<bool>(
        'consumeStartRecording',
      );
      if (shouldStart == true && mounted) {
        await _startRecording();
      }
    } catch (e, stackTrace) {
      debugPrint('Could not handle quick settings recording request: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _loadWhisperModel() async {
    try {
      final savedModel = await WhisperModelStore().loadSelectedModel();
      final candidates = savedModel == null
          ? const [WhisperModel.base, WhisperModel.tiny, WhisperModel.small]
          : [
              savedModel,
              ...availableWhisperModels.where((m) => m != savedModel),
            ];
      WhisperModel? installedModel;
      for (final model in candidates) {
        final path = await _whisper.getPath(model);
        final file = File(path);
        if (await file.exists() &&
            await file.length() >= whisperModelMinimumBytes(model)) {
          installedModel = model;
          break;
        }
      }

      if (installedModel != savedModel) {
        await WhisperModelStore().saveSelectedModel(installedModel);
      }
      if (mounted) {
        setState(() {
          _selectedWhisperModel = installedModel;
          _isLoadingWhisperModel = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _whisperModelError = 'Не удалось загрузить модель распознавания: $e';
          _isLoadingWhisperModel = false;
        });
      }
    }
  }

  Future<void> _loadSummaryModel() async {
    try {
      final savedModel = await _summaryModelStore.loadSelectedModel();
      SummaryModelOption? selectedModel;
      if (savedModel != null &&
          await _summaryModelStore.isDownloaded(savedModel)) {
        selectedModel = savedModel;
      } else {
        for (final model in summaryModels) {
          if (await _summaryModelStore.isDownloaded(model)) {
            selectedModel = model;
            break;
          }
        }
        if (selectedModel == null) {
          await _summaryModelStore.saveSelectedModel(null);
        } else if (selectedModel != savedModel) {
          await _summaryModelStore.saveSelectedModel(selectedModel);
        }
      }
      if (mounted) {
        setState(() {
          _selectedSummaryModel = selectedModel;
          _isLoadingSummaryModel = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _summaryModelError = 'Не удалось загрузить модель саммари: $e';
          _isLoadingSummaryModel = false;
        });
      }
    }
  }

  Future<void> _loadNotes() async {
    try {
      final notes = await _noteStore.getAll();
      if (mounted) {
        setState(() => _notes = notes);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось загрузить заметки: $e');
      }
    }
  }

  Future<void> _saveNote(MeetingNote note) async {
    await _noteStore.save(note);
  }

  Future<Directory> _recordingsDirectory() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${appDir.path}/recordings');

    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    return dir;
  }

  Future<void> _prepareWhisperModel(WhisperModel model) async {
    final modelPath = await _whisper.getPath(model);
    final modelFile = File(modelPath);

    debugPrint('=== WHISPER MODEL ===');
    debugPrint('Model path: $modelPath');

    if (!await modelFile.exists() ||
        await modelFile.length() < whisperModelMinimumBytes(model)) {
      throw Exception(
        'Модель ${model.modelName} не скачана или повреждена. '
        'Откройте настройки и скачайте её заново.',
      );
    }
  }

  Future<void> _startRecording() async {
    if (_isRecording || _isBusy || _isTranscribing) return;

    setState(() {
      _isBusy = true;
      _error = null;
    });

    try {
      if (!await _audioRecorder.hasPermission()) {
        throw Exception('Нет доступа к микрофону');
      }

      final dir = await _recordingsDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;

      final path = '${dir.path}/meeting_$timestamp.wav';

      await _audioRecorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );

      if (mounted) {
        setState(() {
          _isRecording = true;
          _activeRecordingPath = path;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _stopRecording() async {
    if (_isBusy) return;

    setState(() => _isBusy = true);

    try {
      final stoppedPath = await _audioRecorder.stop();
      final recordingPath = stoppedPath ?? _activeRecordingPath;
      if (mounted) {
        setState(() {
          _isRecording = false;
          _activeRecordingPath = null;
        });
      }

      if (recordingPath == null) {
        throw Exception('Не удалось определить сохранённую запись');
      }

      final notificationsAllowed = await _startBackgroundProcessing();
      await _transcribeRecording(
        File(recordingPath),
        notificationsAllowed: notificationsAllowed,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _error = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _pickAndTranscribeAudio() async {
    if (_isBusy || _isTranscribing || _isRecording) return;

    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const [
          'wav',
          'mp3',
          'm4a',
          'aac',
          'ogg',
          'flac',
          'opus',
          'webm',
          'mp4',
        ],
      );

      if (!mounted || file == null) return;

      final path = file.path;
      if (path == null || path.isEmpty) {
        throw Exception('Не удалось получить путь к выбранному аудиофайлу.');
      }

      final notificationsAllowed = await _startBackgroundProcessing();
      await _transcribeRecording(
        File(path),
        notificationsAllowed: notificationsAllowed,
        deleteAudioAfterSuccess: false,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось загрузить аудиофайл: $e');
      }
    }
  }

  Future<WhisperTranscribeResponse?> _transcribeTemporaryCopy(
    File audioFile,
    WhisperModel model,
  ) async {
    final temporaryDirectory = await getTemporaryDirectory();
    final transcriptionDirectory = await temporaryDirectory.createTemp(
      'meeting_ai_transcription_',
    );

    try {
      final stagedAudio = await audioFile.copy(
        '${transcriptionDirectory.path}/${audioFile.uri.pathSegments.last}',
      );

      final result = await _whisper.transcribe(
        model: model,
        audioPath: stagedAudio.path,
        lang: 'ru',
        onProgress: (percent) {
          debugPrint('Whisper progress: $percent%');
        },
      );
      return result?.transcription;
    } finally {
      await transcriptionDirectory.delete(recursive: true);
    }
  }

  Future<void> _transcribeRecording(
    File audioFile, {
    required bool notificationsAllowed,
    bool deleteAudioAfterSuccess = true,
  }) async {
    if (_isRecording || _isTranscribing) return;

    setState(() {
      _isTranscribing = true;
      _error = notificationsAllowed
          ? null
          : 'Разрешите уведомления для оповещения о готовности конспекта.';
      _processingStatus =
          _selectedTranscriptionProvider == TranscriptionProvider.speech2text
          ? 'Подготавливаю Speech2Text...'
          : 'Подготавливаю Whisper...';
      _modelDownloadProgress = null;
    });

    var noteSaved = false;
    try {
      final exists = await audioFile.exists();

      if (!exists) {
        throw Exception('Аудиофайл не существует');
      }

      final bytes = await audioFile.length();

      debugPrint('=== TRANSCRIPTION DEBUG ===');
      debugPrint('Audio path: ${audioFile.path}');
      debugPrint('Audio size: $bytes bytes');
      debugPrint('Audio exists: $exists');

      if (bytes < 1000) {
        throw Exception('Аудиофайл слишком маленький');
      }

      late final String transcription;
      switch (_selectedTranscriptionProvider) {
        case TranscriptionProvider.whisper:
          final model = _selectedWhisperModel;
          if (model == null) {
            throw Exception('Сначала выберите и скачайте модель Whisper.');
          }
          await _prepareWhisperModel(model);
          await _updateProcessingStatus('Распознаю речь локально...');
          final result = await _transcribeTemporaryCopy(audioFile, model);
          if (result == null) {
            throw Exception('Whisper не вернул результат распознавания.');
          }
          transcription = result.text.trim();
        case TranscriptionProvider.speech2text:
          final apiKey = await _transcriptionSettingsStore.loadApiKey();
          if (apiKey == null || apiKey.isEmpty) {
            throw Exception(
              'Добавьте и проверьте ключ Speech2Text в настройках.',
            );
          }
          transcription = await _speech2TextClient.transcribe(
            audioFile: audioFile,
            apiKey: apiKey,
            onStatus: _updateProcessingStatus,
          );
      }

      if (transcription.isEmpty) {
        throw Exception('Речь не обнаружена — конспект не создан.');
      }

      final summaryModel = _selectedSummaryModel;
      if (summaryModel == null) {
        throw Exception('Сначала скачайте модель для создания саммари.');
      }
      await _updateProcessingStatus('Загружаю ${summaryModel.name}...');
      final engine = await _getLlamaEngine(summaryModel);

      if (mounted) setState(() => _modelDownloadProgress = null);
      await _updateProcessingStatus('Составляю конспект...');
      var completion = await _generateSummary(
        engine,
        transcription,
        enableThinking: false,
        maxTokens: 1024,
      );
      var summary = completion.text.trim();

      if (summary.isEmpty) {
        debugPrint(
          'Summary generation returned empty content with thinking disabled; '
          'retrying with Qwen reasoning enabled '
          '(thinking: ${completion.thinking.length} chars, '
          'finishReason: ${completion.finishReason}, usage: ${completion.usage}).',
        );
        completion = await _generateSummary(
          engine,
          transcription,
          enableThinking: true,
          maxTokens: 2048,
        );
        summary = completion.text.trim();
      }

      if (summary.isEmpty) {
        debugPrint(
          'Summary model returned no visible text '
          '(thinking: ${completion.thinking.length} chars, '
          'finishReason: ${completion.finishReason}, usage: ${completion.usage}).',
        );
        throw Exception(
          'Модель не вернула текст конспекта. '
          'Завершение генерации: ${completion.finishReason?.name ?? 'неизвестно'}.',
        );
      }

      await _updateProcessingStatus('Придумываю название...');
      final title = await _generateTitle(engine, summary);
      final createdAt = DateTime.now();
      final note = MeetingNote(
        id: createdAt.microsecondsSinceEpoch.toString(),
        createdAt: createdAt,
        title: title,
        content: summary,
      );
      await _saveNote(note);
      noteSaved = true;

      if (mounted) {
        setState(() {
          _notes = [note, ..._notes]
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        });
      }
      try {
        if (deleteAudioAfterSuccess && await audioFile.exists()) {
          await audioFile.delete();
        }
      } catch (e) {
        if (mounted) {
          setState(
            () =>
                _error = 'Конспект сохранён, но запись не удалось удалить: $e',
          );
        }
      }
      await _finishBackgroundProcessing(succeeded: true, title: note.title);
      if (mounted) await _openNote(note);
    } catch (e, stackTrace) {
      debugPrint('MEETING SUMMARY ERROR: $e');
      debugPrintStack(stackTrace: stackTrace);
      await _finishBackgroundProcessing(succeeded: false);

      if (mounted) {
        setState(() {
          _error = noteSaved
              ? 'Конспект сохранён, но не удалось завершить обработку: $e'
              : 'Не удалось создать конспект: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isTranscribing = false;
          _processingStatus = '';
          _modelDownloadProgress = null;
        });
      }
    }
  }

  Future<String> _generateTitle(LlamaEngine engine, String summary) async {
    final completion = await engine.complete(
      [
        const LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: _titleSystemPrompt,
        ),
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: 'Придумай название для этого конспекта:\n\n$summary',
        ),
      ],
      params: GenerationParams(maxTokens: 48, temp: 0.2),
      enableThinking: false,
      chatTemplateKwargs: const {'enable_thinking': false},
    );
    final title = completion.text
        .trim()
        .split('\n')
        .first
        .replaceFirst(RegExp(r'^#+\s*'), '')
        .replaceAll(RegExp(r'^["«]|["»]$'), '')
        .trim();
    if (title.isNotEmpty) return title;

    final now = DateTime.now();
    final date =
        '${now.day.toString().padLeft(2, '0')}.'
        '${now.month.toString().padLeft(2, '0')}.${now.year}';
    debugPrint('Title model returned an empty title; using a date-based name.');
    return 'Встреча $date';
  }

  Future<bool> _startBackgroundProcessing() async {
    if (!Platform.isAndroid) return true;
    return await _backgroundProcessingChannel.invokeMethod<bool>('start') ??
        false;
  }

  Future<void> _updateProcessingStatus(String status) async {
    if (mounted) setState(() => _processingStatus = status);
    if (Platform.isAndroid) {
      await _backgroundProcessingChannel.invokeMethod<void>('update', {
        'status': status,
      });
    }
  }

  Future<void> _finishBackgroundProcessing({
    required bool succeeded,
    String? title,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _backgroundProcessingChannel.invokeMethod<void>(
        succeeded ? 'complete' : 'fail',
        {'title': title},
      );
    } catch (e, stackTrace) {
      debugPrint('Could not post processing notification: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<LlamaCompletion> _generateSummary(
    LlamaEngine engine,
    String transcription, {
    required bool enableThinking,
    required int maxTokens,
  }) {
    return engine.complete(
      [
        const LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: _summarySystemPrompt,
        ),
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: '$transcription\n\n/no_think',
        ),
      ],
      params: GenerationParams(maxTokens: maxTokens, temp: 0.2),
      enableThinking: enableThinking,
      chatTemplateKwargs: {'enable_thinking': enableThinking},
    );
  }

  Future<LlamaEngine> _getLlamaEngine(SummaryModelOption model) async {
    if (_llamaEngine != null) return _llamaEngine!;

    final engine = await LlamaEngine.load(
      model.llamaModel,
      params: const ModelParams(contextSize: 8192, gpuLayers: 0),
      store: _summaryModelStore.fileStore,
      onProgress: (progress) {
        if (mounted) {
          setState(() => _modelDownloadProgress = progress.fraction);
        }
      },
    );
    _llamaEngine = engine;
    return engine;
  }

  Future<void> _openNote(MeetingNote note) async {
    final updatedNote = await Navigator.of(context).push<MeetingNote>(
      MaterialPageRoute(builder: (context) => NoteViewerScreen(note: note)),
    );
    await _saveEditedNote(note, updatedNote);
  }

  Future<void> _saveEditedNote(
    MeetingNote note,
    MeetingNote? updatedNote,
  ) async {
    if (updatedNote == null) return;
    try {
      await _saveNote(updatedNote);
      if (mounted) {
        setState(() {
          _notes = _notes
              .map((item) => item.id == note.id ? updatedNote : item)
              .toList();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Не удалось сохранить заметку: $e');
      }
    }
  }

  String _formatDate(DateTime date) {
    final localDate = date.toLocal();
    final day = localDate.day.toString().padLeft(2, '0');
    final month = localDate.month.toString().padLeft(2, '0');
    final hour = localDate.hour.toString().padLeft(2, '0');
    final minute = localDate.minute.toString().padLeft(2, '0');
    return '$day.$month.${localDate.year} $hour:$minute';
  }

  Future<void> _openModelSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => ModelSettingsScreen(
          selectedWhisperModel: _selectedWhisperModel,
          selectedSummaryModel: _selectedSummaryModel,
          selectedTranscriptionProvider: _selectedTranscriptionProvider,
          speech2TextApiKeyConfigured: _speech2TextApiKeyConfigured,
          isInitialSetup: false,
          onWhisperModelSelected: (model) {
            if (mounted) setState(() => _selectedWhisperModel = model);
          },
          onSummaryModelSelected: _updateSummaryModel,
          onTranscriptionProviderSelected: _updateTranscriptionProvider,
          onSpeech2TextApiKeyConfigured: _markSpeech2TextApiKeyConfigured,
        ),
      ),
    );
  }

  void _updateTranscriptionProvider(TranscriptionProvider provider) {
    if (mounted) {
      setState(() => _selectedTranscriptionProvider = provider);
    }
  }

  void _markSpeech2TextApiKeyConfigured() {
    if (mounted) setState(() => _speech2TextApiKeyConfigured = true);
  }

  void _updateSummaryModel(SummaryModelOption? model) {
    final oldEngine = _llamaEngine;
    _llamaEngine = null;
    if (oldEngine != null) unawaited(oldEngine.dispose());
    if (mounted) setState(() => _selectedSummaryModel = model);
  }

  @override
  void dispose() {
    _recorder?.dispose();
    _speech2TextClient.close();
    final engine = _llamaEngine;
    if (engine != null) {
      unawaited(engine.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoadingWhisperModel ||
        _isLoadingSummaryModel ||
        _isLoadingTranscriptionSettings) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final transcriptionIsConfigured =
        _selectedTranscriptionProvider == TranscriptionProvider.speech2text
        ? _speech2TextApiKeyConfigured
        : _selectedWhisperModel != null;
    if (!transcriptionIsConfigured || _selectedSummaryModel == null) {
      return ModelSettingsScreen(
        selectedWhisperModel: _selectedWhisperModel,
        selectedSummaryModel: _selectedSummaryModel,
        selectedTranscriptionProvider: _selectedTranscriptionProvider,
        speech2TextApiKeyConfigured: _speech2TextApiKeyConfigured,
        isInitialSetup: true,
        whisperModelError: _whisperModelError,
        summaryModelError: _summaryModelError,
        onWhisperModelSelected: (model) {
          if (mounted) setState(() => _selectedWhisperModel = model);
        },
        onSummaryModelSelected: _updateSummaryModel,
        onTranscriptionProviderSelected: _updateTranscriptionProvider,
        onSpeech2TextApiKeyConfigured: _markSpeech2TextApiKeyConfigured,
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: Theme.of(context).brightness == Brightness.dark
              ? 'Включить светлую тему'
              : 'Включить тёмную тему',
          onPressed: widget.onToggleTheme,
          icon: Icon(
            Theme.of(context).brightness == Brightness.dark
                ? Icons.wb_sunny_outlined
                : Icons.dark_mode_outlined,
          ),
        ),
        title: const Text('Tesis'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Настройки моделей',
            onPressed: _isTranscribing ? null : _openModelSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            Icon(
              _isRecording ? Icons.mic : Icons.mic_none,
              size: 90,
              color: _isRecording ? Colors.red : Colors.indigo,
            ),
            const SizedBox(height: 20),
            Text(
              _isRecording ? 'Идёт запись встречи...' : 'Готов к записи',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22),
            ),
            const SizedBox(height: 25),
            FilledButton.icon(
              onPressed: _isBusy || _isTranscribing
                  ? null
                  : (_isRecording ? _stopRecording : _startRecording),
              icon: Icon(_isRecording ? Icons.stop : Icons.mic),
              label: Text(_isRecording ? 'Остановить запись' : 'Начать запись'),
            ),
            if (!_isRecording) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _isBusy || _isTranscribing
                    ? null
                    : _pickAndTranscribeAudio,
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('Загрузить аудиофайл'),
              ),
            ],
            if (_isTranscribing) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _modelDownloadProgress),
              const SizedBox(height: 8),
              Text(_processingStatus, textAlign: TextAlign.center),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: _notes.isEmpty ? 4 : _notes.length + 3,
                itemBuilder: (context, index) {
                  if (index == 0) return const SizedBox(height: 24);
                  if (index == 1) {
                    return const Text(
                      'Мои заметки',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    );
                  }
                  if (index == 2) return const Divider();
                  if (_notes.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Заметок пока нет',
                        textAlign: TextAlign.center,
                      ),
                    );
                  }

                  final note = _notes[index - 3];
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(note.title),
                      subtitle: Text(
                        '${_formatDate(note.createdAt)}\n'
                        '${note.content.replaceAll('\n', ' ')}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      isThreeLine: true,
                      onTap: () => _openNote(note),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class NoteViewerScreen extends StatelessWidget {
  const NoteViewerScreen({required this.note, super.key});

  final MeetingNote note;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(note.title),
        actions: [
          IconButton(
            tooltip: 'Редактировать конспект',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final updatedNote = await Navigator.of(context).push<MeetingNote>(
                MaterialPageRoute(
                  builder: (context) => NoteEditorScreen(note: note),
                ),
              );
              if (updatedNote != null && context.mounted) {
                Navigator.pop(context, updatedNote);
              }
            },
          ),
        ],
      ),
      body: Markdown(data: note.content, selectable: true),
    );
  }
}

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({required this.note, super.key});

  final MeetingNote note;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  late final TextEditingController _titleController;
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.note.title);
    _controller = TextEditingController(text: widget.note.content);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Редактирование конспекта'),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(
              context,
              widget.note.copyWith(
                title: _titleController.text.trim().isEmpty
                    ? 'Без названия'
                    : _titleController.text.trim(),
                content: _controller.text.trim(),
              ),
            ),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Сохранить'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _titleController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Название заметки',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                controller: _controller,
                expands: true,
                maxLines: null,
                minLines: null,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'Краткое содержание, решения и задачи',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
