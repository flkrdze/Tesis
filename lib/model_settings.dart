import 'package:flutter/material.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

import 'summary_model_settings.dart';
import 'summary_model_store.dart';
import 'speech2text_settings.dart';
import 'transcription_settings_store.dart';
import 'whisper_model_settings.dart';

class ModelSettingsScreen extends StatelessWidget {
  const ModelSettingsScreen({
    required this.selectedWhisperModel,
    required this.selectedSummaryModel,
    required this.selectedTranscriptionProvider,
    required this.speech2TextApiKeyConfigured,
    required this.isInitialSetup,
    required this.onWhisperModelSelected,
    required this.onSummaryModelSelected,
    required this.onTranscriptionProviderSelected,
    required this.onSpeech2TextApiKeyConfigured,
    this.whisperModelError,
    this.summaryModelError,
    super.key,
  });

  final WhisperModel? selectedWhisperModel;
  final SummaryModelOption? selectedSummaryModel;
  final TranscriptionProvider selectedTranscriptionProvider;
  final bool speech2TextApiKeyConfigured;
  final bool isInitialSetup;
  final ValueChanged<WhisperModel?> onWhisperModelSelected;
  final ValueChanged<SummaryModelOption?> onSummaryModelSelected;
  final ValueChanged<TranscriptionProvider> onTranscriptionProviderSelected;
  final VoidCallback onSpeech2TextApiKeyConfigured;
  final String? whisperModelError;
  final String? summaryModelError;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: isInitialSetup
          ? switch (selectedTranscriptionProvider) {
              TranscriptionProvider.speech2text => 1,
              TranscriptionProvider.whisper when selectedWhisperModel != null =>
                2,
              TranscriptionProvider.whisper => 0,
            }
          : 0,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !isInitialSetup,
          title: const Text('Настройки моделей'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Whisper'),
              Tab(text: 'Speech2Text'),
              Tab(text: 'Саммари'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            WhisperModelSettingsScreen(
              selectedModel: selectedWhisperModel,
              isInitialSetup: isInitialSetup,
              isEmbedded: true,
              initialError: whisperModelError,
              onModelSelected: onWhisperModelSelected,
            ),
            Speech2TextSettingsScreen(
              provider: selectedTranscriptionProvider,
              apiKeyConfigured: speech2TextApiKeyConfigured,
              onProviderSelected: onTranscriptionProviderSelected,
              onApiKeyConfigured: onSpeech2TextApiKeyConfigured,
            ),
            SummaryModelSettingsScreen(
              selectedModel: selectedSummaryModel,
              isInitialSetup: isInitialSetup,
              isEmbedded: true,
              initialError: summaryModelError,
              onModelSelected: onSummaryModelSelected,
            ),
          ],
        ),
      ),
    );
  }
}
