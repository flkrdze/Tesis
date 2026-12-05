import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

class MeetingNote {
  const MeetingNote({
    required this.id,
    required this.createdAt,
    required this.title,
    required this.content,
  });

  final String id;
  final DateTime createdAt;
  final String title;
  final String content;

  MeetingNote copyWith({String? title, String? content}) => MeetingNote(
    id: id,
    createdAt: createdAt,
    title: title ?? this.title,
    content: content ?? this.content,
  );

  Map<String, Object> toDatabaseMap() => {
    'id': id,
    'created_at': createdAt.microsecondsSinceEpoch,
    'title': title,
    'content': content,
  };

  factory MeetingNote.fromDatabaseMap(Map<String, Object?> row) => MeetingNote(
    id: row['id']! as String,
    createdAt: DateTime.fromMicrosecondsSinceEpoch(row['created_at']! as int),
    title: row['title'] as String? ?? 'Конспект встречи',
    content: row['content']! as String,
  );

  factory MeetingNote.fromLegacyJson(Map<String, dynamic> json) => MeetingNote(
    id: json['id'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    title: json['title'] as String? ?? 'Конспект встречи',
    content: json['content'] as String,
  );
}

class MeetingNoteStore {
  static const _databaseName = 'meeting_notes.db';
  static const _legacyImportKey = 'legacy_json_import_completed';

  Future<Database>? _database;

  Future<Database> get _db => _database ??= _openDatabase();

  Future<List<MeetingNote>> getAll() async {
    final rows = await (await _db).query(
      'meeting_notes',
      orderBy: 'created_at DESC',
    );
    return rows.map(MeetingNote.fromDatabaseMap).toList();
  }

  Future<void> save(MeetingNote note) async {
    await (await _db).insert(
      'meeting_notes',
      note.toDatabaseMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> close() async {
    final databaseFuture = _database;
    if (databaseFuture == null) return;
    await (await databaseFuture).close();
    _database = null;
  }

  Future<Database> _openDatabase() async {
    final databasePath = await getDatabasesPath();
    final database = await openDatabase(
      '$databasePath/$_databaseName',
      version: 2,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE meeting_notes (
            id TEXT PRIMARY KEY,
            created_at INTEGER NOT NULL,
            title TEXT NOT NULL,
            content TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE app_metadata (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            "ALTER TABLE meeting_notes ADD COLUMN title TEXT NOT NULL "
            "DEFAULT 'Конспект встречи'",
          );
          await db.execute('''
            CREATE TABLE app_metadata (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
        }
      },
    );
    await _importLegacyJson(database);
    return database;
  }

  Future<void> _importLegacyJson(Database database) async {
    final completed = await database.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_legacyImportKey],
      limit: 1,
    );
    if (completed.isNotEmpty) return;

    final appDirectory = await getApplicationDocumentsDirectory();
    final legacyDirectory = Directory('${appDirectory.path}/notes');
    final legacyNotes = <MeetingNote>[];
    if (await legacyDirectory.exists()) {
      await for (final entity in legacyDirectory.list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          final json =
              jsonDecode(await entity.readAsString()) as Map<String, dynamic>;
          legacyNotes.add(MeetingNote.fromLegacyJson(json));
        }
      }
    }

    await database.transaction((transaction) async {
      for (final note in legacyNotes) {
        await transaction.insert(
          'meeting_notes',
          note.toDatabaseMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await transaction.insert('app_metadata', {
        'key': _legacyImportKey,
        'value': 'true',
      });
    });
  }
}
