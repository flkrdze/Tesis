import 'package:flutter_test/flutter_test.dart';

import 'package:flutter/material.dart';
import 'package:meeting_ai/main.dart';
import 'package:meeting_ai/meeting_note_store.dart';
import 'package:meeting_ai/model_settings.dart';
import 'package:meeting_ai/whisper_model_settings.dart';
import 'package:meeting_ai/summary_model_settings.dart';
import 'package:meeting_ai/summary_model_store.dart';
import 'package:meeting_ai/transcription_settings_store.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

void main() {
  test('Legacy note JSON without a title receives a default title', () {
    final note = MeetingNote.fromLegacyJson({
      'id': 'legacy',
      'createdAt': '2026-11-02T10:00:00.000',
      'content': '# Конспект',
    });

    expect(note.title, 'Конспект встречи');
    expect(note.content, '# Конспект');
  });

  testWidgets('Note editor saves updated title and Markdown content', (
    tester,
  ) async {
    final note = MeetingNote(
      id: 'note-1',
      createdAt: DateTime(2026, 11, 2),
      title: 'Старое название',
      content: 'Старый текст',
    );
    MeetingNote? savedNote;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                savedNote = await Navigator.of(context).push<MeetingNote>(
                  MaterialPageRoute(
                    builder: (_) => NoteEditorScreen(note: note),
                  ),
                );
              },
              child: const Text('Открыть редактор'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Открыть редактор'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Новое название');
    await tester.enterText(find.byType(TextField).last, '# Новый конспект');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(savedNote?.title, 'Новое название');
    expect(savedNote?.content, '# Новый конспект');
  });

  testWidgets('Note editor uses a default title when the title is blank', (
    tester,
  ) async {
    final note = MeetingNote(
      id: 'note-blank-title',
      createdAt: DateTime(2026, 11, 2),
      title: 'Старое название',
      content: 'Текст',
    );
    MeetingNote? savedNote;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                savedNote = await Navigator.of(context).push<MeetingNote>(
                  MaterialPageRoute(
                    builder: (_) => NoteEditorScreen(note: note),
                  ),
                );
              },
              child: const Text('Открыть редактор'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Открыть редактор'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '   ');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(savedNote?.title, 'Без названия');
    expect(savedNote?.content, note.content);
  });

  testWidgets('First launch offers Whisper model selection', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WhisperModelSettingsScreen(
          selectedModel: null,
          isInitialSetup: true,
          onModelSelected: (_) {},
        ),
      ),
    );

    expect(find.text('Настройка распознавания'), findsOneWidget);
    expect(find.text('Выберите модель распознавания'), findsOneWidget);
    expect(find.text('tiny'), findsOneWidget);
    expect(find.text('base'), findsOneWidget);
    expect(find.text('small'), findsOneWidget);
    expect(find.textContaining('75 МБ · \nНе рекомендуется'), findsOneWidget);
    expect(find.textContaining('142 МБ · \nОбычное качество'), findsOneWidget);
    expect(find.textContaining('466 МБ · \nХорошее качество'), findsOneWidget);
  });

  testWidgets('First launch offers summary models within the size limit', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SummaryModelSettingsScreen(
          selectedModel: null,
          isInitialSetup: true,
          onModelSelected: (_) {},
        ),
      ),
    );

    expect(find.text('Настройка саммари'), findsOneWidget);
    expect(find.text('Выберите модель для создания саммари'), findsOneWidget);
    expect(find.textContaining('Qwen3.5 0.8B'), findsOneWidget);
    expect(find.textContaining('Qwen3.5 2B'), findsOneWidget);
    expect(find.textContaining('Qwen3.5 4B'), findsOneWidget);
    expect(summaryModels, hasLength(3));
    expect(
      summaryModels.every((model) => model.sizeBytes <= 3500000000),
      isTrue,
    );
  });

  testWidgets('Model settings combine transcription and summary tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ModelSettingsScreen(
          selectedWhisperModel: null,
          selectedSummaryModel: null,
          selectedTranscriptionProvider: TranscriptionProvider.whisper,
          speech2TextApiKeyConfigured: false,
          isInitialSetup: true,
          onWhisperModelSelected: (_) {},
          onSummaryModelSelected: (_) {},
          onTranscriptionProviderSelected: (_) {},
          onSpeech2TextApiKeyConfigured: () {},
        ),
      ),
    );

    expect(find.text('Whisper'), findsOneWidget);
    expect(find.text('Speech2Text'), findsOneWidget);
    expect(find.text('Саммари'), findsOneWidget);
    expect(find.text('Выберите модель распознавания'), findsOneWidget);

    await tester.tap(find.text('Саммари'));
    await tester.pumpAndSettle();

    expect(find.text('Выберите модель для создания саммари'), findsOneWidget);
  });

  testWidgets(
    'Initial setup opens summary settings once transcription is configured',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ModelSettingsScreen(
            selectedWhisperModel: WhisperModel.base,
            selectedSummaryModel: null,
            selectedTranscriptionProvider: TranscriptionProvider.whisper,
            speech2TextApiKeyConfigured: false,
            isInitialSetup: true,
            onWhisperModelSelected: (_) {},
            onSummaryModelSelected: (_) {},
            onTranscriptionProviderSelected: (_) {},
            onSpeech2TextApiKeyConfigured: () {},
          ),
        ),
      );

      expect(find.text('Выберите модель для создания саммари'), findsOneWidget);
      expect(find.text('Выберите модель распознавания'), findsNothing);
    },
  );
}
