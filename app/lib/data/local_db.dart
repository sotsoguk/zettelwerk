import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/entities.dart';

class LocalDb {
  Database? _db;
  String? _dbPath;
  bool _ftsAvailable = false;

  String? get dbPath => _dbPath;

  Future<void> init({String? overridePath}) async {
    if (_db != null) return;

    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    if (overridePath != null) {
      _dbPath = overridePath;
    } else if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final supportDir = await getApplicationSupportDirectory();
      await supportDir.create(recursive: true);
      _dbPath = p.join(supportDir.path, 'zettelwerk.db');
    } else {
      final dbDir = await getDatabasesPath();
      _dbPath = p.join(dbDir, 'zettelwerk.db');
    }

    _db = await openDatabase(
      _dbPath!,
      version: 2,
      onConfigure: (db) async {
        // Android's execSQL() throws if a PRAGMA returns a row, so use rawQuery.
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL;');
        } catch (_) {}
        try {
          await db.execute('PRAGMA foreign_keys = ON;');
        } catch (_) {}
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE folders (
            id TEXT PRIMARY KEY,
            owner_id TEXT NOT NULL,
            parent_id TEXT,
            name TEXT NOT NULL,
            icon TEXT NOT NULL DEFAULT 'folder',
            color TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            version INTEGER NOT NULL DEFAULT 0,
            permission TEXT NOT NULL DEFAULT 'owner',
            dirty INTEGER NOT NULL DEFAULT 0
          );
        ''');

        await db.execute('''
          CREATE TABLE notes (
            id TEXT PRIMARY KEY,
            owner_id TEXT NOT NULL,
            folder_id TEXT,
            title TEXT NOT NULL DEFAULT '',
            content_json TEXT NOT NULL,
            plain_text TEXT NOT NULL DEFAULT '',
            tags_json TEXT NOT NULL DEFAULT '[]',
            is_pinned INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            version INTEGER NOT NULL DEFAULT 0,
            permission TEXT NOT NULL DEFAULT 'owner',
            dirty INTEGER NOT NULL DEFAULT 0
          );
        ''');

        try {
          await db.execute('''
            CREATE VIRTUAL TABLE notes_fts USING fts5(
              note_id UNINDEXED,
              title,
              plain_text,
              tags
            );
          ''');
        } catch (_) {
          // Some Android builds ship SQLite without FTS5; fallback to LIKE search.
        }

        await db.execute('''
          CREATE TABLE folder_shares (
            folder_id TEXT NOT NULL,
            user_id TEXT NOT NULL,
            username TEXT NOT NULL,
            display_name TEXT NOT NULL,
            permission TEXT NOT NULL,
            PRIMARY KEY (folder_id, user_id)
          );
        ''');

        await db.execute('''
          CREATE TABLE note_shares (
            note_id TEXT NOT NULL,
            user_id TEXT NOT NULL,
            username TEXT NOT NULL,
            display_name TEXT NOT NULL,
            permission TEXT NOT NULL,
            PRIMARY KEY (note_id, user_id)
          );
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          try {
            await db.execute(
              'ALTER TABLE notes ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0;',
            );
          } catch (_) {}
        }
      },
    );

    // Detect whether notes_fts is available on this platform
    try {
      final res = await _db!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'notes_fts'",
      );
      _ftsAvailable = res.isNotEmpty;
    } catch (_) {
      _ftsAvailable = false;
    }
  }

  Database get _database {
    final db = _db;
    if (db == null) {
      throw StateError('LocalDb not initialized');
    }
    return db;
  }

  Future<void> clearAllData() async {
    await _database.transaction((txn) async {
      await txn.delete('folder_shares');
      await txn.delete('note_shares');
      if (_ftsAvailable) {
        await txn.delete('notes_fts');
      }
      await txn.delete('notes');
      await txn.delete('folders');
    });
  }

  Future<List<FolderModel>> getFolders() async {
    final rows = await _database.query(
      'folders',
      where: 'deleted_at IS NULL',
      orderBy: 'sort_order ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(_folderFromMap).toList();
  }

  Future<List<FolderModel>> getDirtyFolders() async {
    final rows = await _database.query('folders', where: 'dirty = 1');
    return rows.map(_folderFromMap).toList();
  }

  Future<void> upsertFolder(FolderModel folder) async {
    await _database.insert(
      'folders',
      {
        'id': folder.id,
        'owner_id': folder.ownerId,
        'parent_id': folder.parentId,
        'name': folder.name,
        'icon': folder.icon,
        'color': folder.color,
        'sort_order': folder.sortOrder,
        'updated_at': folder.updatedAt,
        'deleted_at': folder.deletedAt,
        'version': folder.version,
        'permission': folder.permission,
        'dirty': folder.dirty ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> markFolderSynced(String id, int version) async {
    await _database.update(
      'folders',
      {'dirty': 0, 'version': version},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<NoteModel>> getNotes({
    String? folderId,
    bool onlyPinned = false,
    bool onlySharedWithMe = false,
    bool onlyTrash = false,
    String? tag,
    String? searchQuery,
  }) async {
    final q = searchQuery?.trim() ?? '';
    if (q.isNotEmpty) {
      if (_ftsAvailable) {
        final terms = q
            .split(RegExp(r'\s+'))
            .where((t) => t.isNotEmpty)
            .map((t) => '"${t.replaceAll('"', '')}"*')
            .join(' AND ');
        final rows = await _database.rawQuery(
          '''
          SELECT n.* FROM notes_fts fts
          JOIN notes n ON n.id = fts.note_id
          WHERE notes_fts MATCH ? AND n.deleted_at IS NULL
          ORDER BY n.is_pinned DESC, n.updated_at DESC
          LIMIT 100
          ''',
          [terms],
        );
        return rows.map(_noteFromMap).toList();
      } else {
        final pattern = '%$q%';
        final rows = await _database.query(
          'notes',
          where:
              'deleted_at IS NULL AND (title LIKE ? OR plain_text LIKE ? OR tags_json LIKE ?)',
          whereArgs: [pattern, pattern, pattern],
          orderBy: 'is_pinned DESC, updated_at DESC',
          limit: 100,
        );
        return rows.map(_noteFromMap).toList();
      }
    }

    final whereParts = <String>[];
    final args = <Object?>[];

    if (onlyTrash) {
      whereParts.add('deleted_at IS NOT NULL');
    } else {
      whereParts.add('deleted_at IS NULL');
      if (folderId != null) {
        whereParts.add('folder_id = ?');
        args.add(folderId);
      }
      if (onlyPinned) {
        whereParts.add('is_pinned = 1');
      }
      if (onlySharedWithMe) {
        whereParts.add("permission != 'owner'");
      }
    }

    final rows = await _database.query(
      'notes',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'is_pinned DESC, sort_order ASC, updated_at DESC',
    );
    var notes = rows.map(_noteFromMap).toList();
    if (tag != null && tag.isNotEmpty) {
      notes = notes.where((n) => n.tags.contains(tag)).toList();
    }
    return notes;
  }

  Future<NoteModel?> getNoteById(String id) async {
    final rows = await _database.query('notes', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return _noteFromMap(rows.first);
  }

  Future<List<NoteModel>> getDirtyNotes() async {
    final rows = await _database.query('notes', where: 'dirty = 1');
    return rows.map(_noteFromMap).toList();
  }

  Future<void> upsertNote(NoteModel note) async {
    await _database.transaction((txn) async {
      await txn.insert(
        'notes',
        {
          'id': note.id,
          'owner_id': note.ownerId,
          'folder_id': note.folderId,
          'title': note.title,
          'content_json': note.contentJson,
          'plain_text': note.plainText,
          'tags_json': jsonEncode(note.tags),
          'is_pinned': note.isPinned ? 1 : 0,
          'sort_order': note.sortOrder,
          'created_at': note.createdAt,
          'updated_at': note.updatedAt,
          'deleted_at': note.deletedAt,
          'version': note.version,
          'permission': note.permission,
          'dirty': note.dirty ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      if (_ftsAvailable) {
        await txn.delete('notes_fts', where: 'note_id = ?', whereArgs: [note.id]);
        if (note.deletedAt == null) {
          await txn.insert('notes_fts', {
            'note_id': note.id,
            'title': note.title,
            'plain_text': note.plainText,
            'tags': note.tags.join(' '),
          });
        }
      }
    });
  }

  Future<void> markNoteSynced(String id, int version) async {
    await _database.update(
      'notes',
      {'dirty': 0, 'version': version},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> replaceShares({
    required List<ShareEntry> folderShares,
    required List<ShareEntry> noteShares,
  }) async {
    await _database.transaction((txn) async {
      await txn.delete('folder_shares');
      for (final s in folderShares) {
        await txn.insert('folder_shares', {
          'folder_id': s.targetId,
          'user_id': s.userId,
          'username': s.username,
          'display_name': s.displayName,
          'permission': s.permission,
        });
      }
      await txn.delete('note_shares');
      for (final s in noteShares) {
        await txn.insert('note_shares', {
          'note_id': s.targetId,
          'user_id': s.userId,
          'username': s.username,
          'display_name': s.displayName,
          'permission': s.permission,
        });
      }
    });
  }

  Future<List<ShareEntry>> getFolderShares(String folderId) async {
    final rows = await _database.query(
      'folder_shares',
      where: 'folder_id = ?',
      whereArgs: [folderId],
    );
    return rows
        .map((r) => ShareEntry(
              targetId: r['folder_id'] as String,
              userId: r['user_id'] as String,
              username: r['username'] as String,
              displayName: r['display_name'] as String,
              permission: r['permission'] as String,
            ))
        .toList();
  }

  Future<List<ShareEntry>> getNoteShares(String noteId) async {
    final rows = await _database.query(
      'note_shares',
      where: 'note_id = ?',
      whereArgs: [noteId],
    );
    return rows
        .map((r) => ShareEntry(
              targetId: r['note_id'] as String,
              userId: r['user_id'] as String,
              username: r['username'] as String,
              displayName: r['display_name'] as String,
              permission: r['permission'] as String,
            ))
        .toList();
  }

  Future<Set<String>> getSharedFolderIds() async {
    final rows = await _database.rawQuery('SELECT DISTINCT folder_id FROM folder_shares');
    return rows.map((r) => r['folder_id'] as String).toSet();
  }

  Future<Set<String>> getSharedNoteIds() async {
    final rows = await _database.rawQuery('SELECT DISTINCT note_id FROM note_shares');
    return rows.map((r) => r['note_id'] as String).toSet();
  }

  FolderModel _folderFromMap(Map<String, Object?> r) {
    return FolderModel(
      id: r['id'] as String,
      ownerId: r['owner_id'] as String,
      parentId: r['parent_id'] as String?,
      name: r['name'] as String,
      icon: (r['icon'] as String?) ?? 'folder',
      color: r['color'] as String?,
      sortOrder: (r['sort_order'] as int?) ?? 0,
      updatedAt: r['updated_at'] as int,
      deletedAt: r['deleted_at'] as int?,
      version: (r['version'] as int?) ?? 0,
      permission: (r['permission'] as String?) ?? 'owner',
      dirty: (r['dirty'] as int?) == 1,
    );
  }

  NoteModel _noteFromMap(Map<String, Object?> r) {
    final tagsRaw = (r['tags_json'] as String?) ?? '[]';
    final tags = (jsonDecode(tagsRaw) as List).map((e) => e.toString()).toList();
    return NoteModel(
      id: r['id'] as String,
      ownerId: r['owner_id'] as String,
      folderId: r['folder_id'] as String?,
      title: (r['title'] as String?) ?? '',
      contentJson: r['content_json'] as String,
      plainText: (r['plain_text'] as String?) ?? '',
      tags: tags,
      isPinned: (r['is_pinned'] as int?) == 1,
      sortOrder: (r['sort_order'] as int?) ?? 0,
      createdAt: r['created_at'] as int,
      updatedAt: r['updated_at'] as int,
      deletedAt: r['deleted_at'] as int?,
      version: (r['version'] as int?) ?? 0,
      permission: (r['permission'] as String?) ?? 'owner',
      dirty: (r['dirty'] as int?) == 1,
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
