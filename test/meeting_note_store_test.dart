import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_ai/meeting_note_store.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory rootDirectory;
  late Directory documentsDirectory;
  late Directory databasesDirectory;
  late PathProviderPlatform originalPathProvider;
  late DatabaseFactory originalDatabaseFactory;
  final stores = <MeetingNoteStore>[];

  MeetingNoteStore createStore() {
    final store = MeetingNoteStore();
    stores.add(store);
    return store;
  }

  setUp(() async {
    originalPathProvider = PathProviderPlatform.instance;
    originalDatabaseFactory = databaseFactory;
    rootDirectory = await Directory.systemTemp.createTemp(
      'meeting_ai_note_store_test_',
    );
    documentsDirectory = Directory('${rootDirectory.path}/documents');
    databasesDirectory = Directory('${rootDirectory.path}/databases');
    await documentsDirectory.create();
    await databasesDirectory.create();
    PathProviderPlatform.instance = _TestPathProvider(documentsDirectory.path);
    await databaseFactory.setDatabasesPath(databasesDirectory.path);
    stores.clear();
  });

  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    databaseFactory = originalDatabaseFactory;
    PathProviderPlatform.instance = originalPathProvider;
    await rootDirectory.delete(recursive: true);
  });

  test('saves, updates, and sorts notes newest first', () async {
    final store = createStore();
    final older = MeetingNote(
      id: 'older',
      createdAt: DateTime.utc(2026, 11, 1),
      title: 'Старая встреча',
      content: 'Первый текст',
    );
    final newer = MeetingNote(
      id: 'newer',
      createdAt: DateTime.utc(2026, 11, 2),
      title: 'Новая встреча',
      content: 'Второй текст',
    );

    await store.save(older);
    await store.save(newer);
    await store.save(older.copyWith(title: 'Изменённая старая встреча'));

    final notes = await store.getAll();
    expect(notes.map((note) => note.id), ['newer', 'older']);
    expect(notes.last.title, 'Изменённая старая встреча');
    expect(notes.last.content, older.content);
  });

  test(
    'imports legacy JSON once and applies the legacy title fallback',
    () async {
      final legacyDirectory = Directory('${documentsDirectory.path}/notes');
      await legacyDirectory.create();
      final imported = {
        'id': 'legacy',
        'createdAt': '2026-11-03T10:00:00.000Z',
        'content': '# Импортированная заметка',
      };
      await File('${legacyDirectory.path}/first.json')
          .writeAsString(jsonEncode(imported));

      final store = createStore();
      final initialNotes = await store.getAll();
      expect(initialNotes, hasLength(1));
      expect(initialNotes.single.title, 'Конспект встречи');
      expect(initialNotes.single.content, imported['content']);

      await File('${legacyDirectory.path}/added-later.json').writeAsString(
        jsonEncode({
          ...imported,
          'id': 'added-later',
          'title': 'Не импортировать повторно',
        }),
      );

      expect(await store.getAll(), hasLength(1));
    },
  );

  test(
    'upgrades the previous database schema and adds the default title',
    () async {
      final databasePath =
          '${databasesDirectory.path}${Platform.pathSeparator}meeting_notes.db';
      final oldDatabase = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE meeting_notes (
              id TEXT PRIMARY KEY,
              created_at INTEGER NOT NULL,
              content TEXT NOT NULL
            )
          ''');
            await db.insert('meeting_notes', {
              'id': 'pre-upgrade',
              'created_at': DateTime.utc(2026, 11, 4).microsecondsSinceEpoch,
              'content': 'Сохранённые данные',
            });
          },
        ),
      );
      await oldDatabase.close();

      final notes = await createStore().getAll();
      expect(notes, hasLength(1));
      expect(notes.single.id, 'pre-upgrade');
      expect(notes.single.title, 'Конспект встречи');
      expect(notes.single.content, 'Сохранённые данные');
    },
  );
}
