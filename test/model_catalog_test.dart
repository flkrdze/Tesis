import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_ai/summary_model_store.dart';
import 'package:meeting_ai/whisper_model_settings.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

void main() {
  test(
    'summary catalog entries have unique IDs and usable download metadata',
    () {
      final ids = summaryModels.map((model) => model.id).toSet();

      expect(ids, hasLength(summaryModels.length));
      for (final model in summaryModels) {
        expect(model.id, isNotEmpty);
        expect(model.name, isNotEmpty);
        expect(model.repo, isNotEmpty);
        expect(model.fileName, endsWith('.gguf'));
        expect(model.sizeBytes, greaterThan(0));
        expect(model.source.cacheKey, isNotEmpty);
      }
    },
  );

  test('supported Whisper models have plausible minimum file sizes', () {
    expect(availableWhisperModels, [
      WhisperModel.tiny,
      WhisperModel.base,
      WhisperModel.small,
    ]);
    expect(
      availableWhisperModels.every(
        (model) => whisperModelMinimumBytes(model) > 0,
      ),
      isTrue,
    );
    expect(
      () => whisperModelMinimumBytes(WhisperModel.medium),
      throwsArgumentError,
    );
  });
}
