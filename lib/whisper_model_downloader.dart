import 'dart:io';

class WhisperModelDownloader {
  const WhisperModelDownloader();

  Future<File> download({
    required Uri uri,
    required File destination,
    required int minimumBytes,
    void Function(double progress)? onProgress,
  }) async {
    if (minimumBytes <= 0) {
      throw ArgumentError.value(minimumBytes, 'minimumBytes');
    }

    final client = HttpClient();
    final partialFile = File(
      '${destination.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      final request = await client.getUrl(uri);
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Сервер вернул код ${response.statusCode}.',
          uri: uri,
        );
      }

      await destination.parent.create(recursive: true);
      final output = partialFile.openWrite();
      var receivedBytes = 0;
      var lastReportedPercent = -1;
      final totalBytes = response.contentLength;
      try {
        await for (final chunk in response) {
          output.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes > 0) {
            final percent = (receivedBytes * 100 / totalBytes)
                .clamp(0, 100)
                .round();
            if (percent != lastReportedPercent) {
              lastReportedPercent = percent;
              onProgress?.call(percent / 100);
            }
          }
        }
        await output.flush();
      } finally {
        await output.close();
      }

      if (receivedBytes < minimumBytes) {
        throw StateError(
          'Размер файла меньше ожидаемого ($receivedBytes байт).',
        );
      }

      if (await destination.exists()) await destination.delete();
      return await partialFile.rename(destination.path);
    } catch (_) {
      if (await partialFile.exists()) await partialFile.delete();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
}
