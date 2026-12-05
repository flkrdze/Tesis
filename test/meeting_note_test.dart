import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_ai/meeting_note_store.dart';

void main() {
  group('MeetingNote', () {
    final createdAt = DateTime.utc(2026, 11, 5, 17, 44, 50, 592, 123);
    final note = MeetingNote(
      id: 'meeting-123',
      createdAt: createdAt,
      title: 'Планирование',
      content: '# Решения\n- Выпустить обновление',
    );

    test('database serialization preserves note fields and timestamp', () {
      final restored = MeetingNote.fromDatabaseMap(note.toDatabaseMap());

      expect(restored.id, note.id);
      expect(
        restored.createdAt.microsecondsSinceEpoch,
        createdAt.microsecondsSinceEpoch,
      );
      expect(restored.title, note.title);
      expect(restored.content, note.content);
    });

    test('legacy notes without a title get a stable default', () {
      final restored = MeetingNote.fromLegacyJson({
        'id': note.id,
        'createdAt': createdAt.toIso8601String(),
        'content': note.content,
      });

      expect(restored.title, 'Конспект встречи');
      expect(restored.content, note.content);
    });

    test('copyWith updates editable fields and preserves note identity', () {
      final updated = note.copyWith(
        title: 'Итоги',
        content: 'Обновлённый текст',
      );

      expect(updated.title, 'Итоги');
      expect(updated.content, 'Обновлённый текст');
      expect(updated.id, note.id);
      expect(updated.createdAt, note.createdAt);
    });
  });
}
