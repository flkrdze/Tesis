import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_ai/whisper_model_downloader.dart';

void main() {
  late HttpServer server;
  late Directory temporaryDirectory;
  late List<int> responseBytes;
  late int responseStatus;

  setUp(() async {
    responseBytes = [1, 2, 3, 4, 5, 6, 7, 8];
    responseStatus = HttpStatus.ok;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = responseStatus;
      request.response.contentLength = responseBytes.length;
      final splitAt = responseBytes.length ~/ 2;
      request.response.add(responseBytes.sublist(0, splitAt));
      await request.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      request.response.add(responseBytes.sublist(splitAt));
      await request.response.close();
    });
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'meeting_ai_whisper_download_test_',
    );
  });

  tearDown(() async {
    await server.close(force: true);
    await temporaryDirectory.delete(recursive: true);
  });

  Uri modelUri() =>
      Uri.parse('http://${server.address.address}:${server.port}/model');

  test('writes a valid model and reports bounded progress', () async {
    final destination = File('${temporaryDirectory.path}/model.bin');
    final progress = <double>[];

    final downloadedFile = await const WhisperModelDownloader().download(
      uri: modelUri(),
      destination: destination,
      minimumBytes: responseBytes.length,
      onProgress: progress.add,
    );

    expect(downloadedFile.path, destination.path);
    expect(await destination.readAsBytes(), responseBytes);
    expect(progress, isNotEmpty);
    expect(progress.last, 1);
    expect(progress, everyElement(inInclusiveRange(0, 1)));
    expect(progress, orderedEquals([...progress]..sort()));
    expect(progress, everyElement(inInclusiveRange(0, 1)));
    expect(progress, orderedEquals([...progress]..sort()));
    expect(
      temporaryDirectory.listSync().where(
        (entity) => entity.path.endsWith('.part'),
      ),
      isEmpty,
    );
  });

  test('rejects non-success responses without creating a model file', () async {
    responseStatus = HttpStatus.notFound;
    final destination = File('${temporaryDirectory.path}/model.bin');

    await expectLater(
      const WhisperModelDownloader().download(
        uri: modelUri(),
        destination: destination,
        minimumBytes: 1,
      ),
      throwsA(isA<HttpException>()),
    );

    expect(await destination.exists(), isFalse);
    expect(
      temporaryDirectory.listSync().where(
        (entity) => entity.path.endsWith('.part'),
      ),
      isEmpty,
    );
  });

  test('removes partial downloads that fail minimum-size validation', () async {
    final destination = File('${temporaryDirectory.path}/model.bin');

    await expectLater(
      const WhisperModelDownloader().download(
        uri: modelUri(),
        destination: destination,
        minimumBytes: responseBytes.length + 1,
      ),
      throwsA(isA<StateError>()),
    );

    expect(await destination.exists(), isFalse);
    expect(
      temporaryDirectory.listSync().where(
        (entity) => entity.path.endsWith('.part'),
      ),
      isEmpty,
    );
  });

  test(
    'does not replace an existing model when the response is invalid',
    () async {
      final destination = File('${temporaryDirectory.path}/model.bin');
      await destination.writeAsBytes([9, 9, 9]);

      await expectLater(
        const WhisperModelDownloader().download(
          uri: modelUri(),
          destination: destination,
          minimumBytes: responseBytes.length + 1,
        ),
        throwsA(isA<StateError>()),
      );

      expect(await destination.readAsBytes(), [9, 9, 9]);
    },
  );
}
