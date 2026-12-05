import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_ai/summary_model_store.dart';
import 'package:meeting_ai/whisper_model_store.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory documentsDirectory;
  late PathProviderPlatform originalPathProvider;

  setUp(() async {
    originalPathProvider = PathProviderPlatform.instance;
    documentsDirectory = await Directory.systemTemp.createTemp(
      'meeting_ai_model_store_test_',
    );
    PathProviderPlatform.instance = _TestPathProvider(documentsDirectory.path);
  });

  tearDown(() async {
    PathProviderPlatform.instance = originalPathProvider;
    await documentsDirectory.delete(recursive: true);
  });

  group('WhisperModelStore', () {
    test('returns null when no model has been saved', () async {
      expect(await WhisperModelStore().loadSelectedModel(), isNull);
    });

    test('persists and clears the selected model', () async {
      final store = WhisperModelStore();

      await store.saveSelectedModel(WhisperModel.base);
      expect(await store.loadSelectedModel(), WhisperModel.base);

      await store.saveSelectedModel(null);
      expect(await store.loadSelectedModel(), isNull);
      expect(
        await File('${documentsDirectory.path}/selected_whisper_model.txt')
            .exists(),
        isFalse,
      );
    });

    test('rejects unknown persisted model names', () async {
      await File('${documentsDirectory.path}/selected_whisper_model.txt')
          .writeAsString('not-a-whisper-model');

      await expectLater(
        WhisperModelStore().loadSelectedModel(),
        throwsFormatException,
      );
    });
  });

  group('SummaryModelStore', () {
    test('returns null when no model has been saved', () async {
      expect(await SummaryModelStore().loadSelectedModel(), isNull);
    });

    test('persists the selected catalog entry and clears it', () async {
      final store = SummaryModelStore();
      final model = summaryModels[1];

      await store.saveSelectedModel(model);
      expect((await store.loadSelectedModel())?.id, model.id);

      await store.saveSelectedModel(null);
      expect(await store.loadSelectedModel(), isNull);
      expect(
        await File('${documentsDirectory.path}/selected_summary_model.txt')
            .exists(),
        isFalse,
      );
    });

    test('rejects IDs removed from the model catalog', () async {
      await File('${documentsDirectory.path}/selected_summary_model.txt')
          .writeAsString('removed-model-id');

      await expectLater(
        SummaryModelStore().loadSelectedModel(),
        throwsFormatException,
      );
    });
  });
}
