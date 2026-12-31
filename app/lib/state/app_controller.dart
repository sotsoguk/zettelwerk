import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../data/local_db.dart';
import '../models/entities.dart';
import '../models/note_block.dart';
import '../services/link_preview_service.dart';
import '../services/share_receiver_service.dart';
import '../services/sync_service.dart';
import '../services/widget_bridge.dart';
import '../ui/theme.dart';

const _uuid = Uuid();

enum SidebarFilter {
  all,
  pinned,
  openTodos,
  sharedWithMe,
  folder,
  trash,
}

class AppController extends ChangeNotifier {
  final LocalDb db;
  final SyncService sync;

  AppController({required this.db, required this.sync});

  static const _kThemeMode = 'zw_theme_mode';
  static const _kAccent = 'zw_accent';
  static const _kGridView = 'zw_grid_view';

  ThemeMode _themeMode = ThemeMode.system;
  ZettelAccent _accent = ZettelAccent.amber;
  bool _isGridView = false;
  SidebarFilter _filter = SidebarFilter.all;
  String? _selectedFolderId;
  String? _selectedTag;
  String _searchQuery = '';

  List<FolderModel> _folders = [];
  List<NoteModel> _notes = [];
  NoteModel? _selectedNote;
  final List<String> _noteBackStack = [];
  Set<String> _sharedFolderIds = {};
  Set<String> _sharedNoteIds = {};

  SyncConnectionState _syncState = SyncConnectionState.offline;
  String? _lastSyncError;
  bool _isSyncing = false;
  bool _pendingVoiceCapture = false;
  Timer? _autoSaveTimer;

  bool get pendingVoiceCapture => _pendingVoiceCapture;
  void consumePendingVoiceCapture() {
    if (_pendingVoiceCapture) {
      _pendingVoiceCapture = false;
    }
  }

  ThemeMode get themeMode => _themeMode;
  ZettelAccent get accent => _accent;
  bool get isGridView => _isGridView;
  SidebarFilter get filter => _filter;
  String? get selectedFolderId => _selectedFolderId;
  String? get selectedTag => _selectedTag;
  String get searchQuery => _searchQuery;
  List<FolderModel> get folders => _folders;
  List<NoteModel> get notes => _notes;
  NoteModel? get selectedNote => _selectedNote;
  Set<String> get sharedFolderIds => _sharedFolderIds;
  Set<String> get sharedNoteIds => _sharedNoteIds;
  SyncConnectionState get syncState => _syncState;
  String? get lastSyncError => _lastSyncError;
  UserAccount? get currentUser => sync.currentUser;
  bool get isAuthenticated => sync.isAuthenticated;

  String get _localOwnerId => sync.currentUser?.id ?? 'local-user';

  List<String> get allTags {
    final set = <String>{};
    for (final n in _notes) {
      set.addAll(n.tags);
    }
    final list = set.toList()..sort();
    return list;
  }

  Future<void> init({String? overrideDbPath}) async {
    await db.init(overridePath: overrideDbPath);
    await sync.init();

    final prefs = await SharedPreferences.getInstance();
    final modeStr = prefs.getString(_kThemeMode);
    if (modeStr == 'light') _themeMode = ThemeMode.light;
    if (modeStr == 'dark') _themeMode = ThemeMode.dark;
    _accent = ZettelAccent.fromName(prefs.getString(_kAccent));
    _isGridView = prefs.getBool(_kGridView) ?? false;

    sync.onRemoteChange = (_) => syncNow();
    sync.onConnectionStateChanged = (state) {
      _syncState = state;
      notifyListeners();
    };

    await _ensureDefaultLocalFolder();
    await reload();

    if (sync.isAuthenticated) {
      sync.connectWebSocket();
      unawaited(syncNow());
    }
  }

  Future<void> _ensureDefaultLocalFolder() async {
    final existing = await db.getFolders();
    if (existing.isEmpty) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final defaultFolder = FolderModel(
        id: _uuid.v4(),
        ownerId: _localOwnerId,
        name: 'Notizen',
        icon: 'folder',
        sortOrder: 0,
        updatedAt: now,
        dirty: sync.isAuthenticated,
      );
      await db.upsertFolder(defaultFolder);

      // Create a helpful welcome note on first launch
      final welcomeDoc = NoteDocument(blocks: [
        NoteBlock.create(
          type: BlockType.heading2,
          text: 'Willkommen bei Zettelwerk',
        ),
        NoteBlock.create(
          type: BlockType.paragraph,
          text:
              'Deine schnelle, lokale Notiz-App im Apple-Notes-Stil — mit Synchronisation über dein NAS.',
        ),
        NoteBlock.create(type: BlockType.todo, text: 'Eigenes Konto & NAS-Server in den Einstellungen verbinden'),
        NoteBlock.create(type: BlockType.todo, text: 'Gemeinsamen Ordner anlegen und teilen'),
        NoteBlock.create(type: BlockType.bullet, text: 'Verschachtelte Listen (Tab / Shift+Tab)'),
        NoteBlock.create(type: BlockType.bullet, text: 'Unterpunkt einrücken', indent: 1),
        NoteBlock.create(type: BlockType.table, rows: [
          ['Feature', 'Status'],
          ['Tabellen & Bilder', 'Bereit'],
          ['Multi-User Sync', 'Bereit'],
        ]),
      ]);
      final welcomeNote = NoteModel(
        id: _uuid.v4(),
        ownerId: _localOwnerId,
        folderId: defaultFolder.id,
        title: 'Erste Schritte',
        contentJson: welcomeDoc.toJsonString(),
        plainText: welcomeDoc.extractPlainText(),
        tags: const ['start'],
        isPinned: true,
        createdAt: now,
        updatedAt: now,
        dirty: sync.isAuthenticated,
      );
      await db.upsertNote(welcomeNote);
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeMode, mode.name);
  }

  Future<void> setAccent(ZettelAccent accent) async {
    _accent = accent;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccent, accent.name);
  }

  Future<void> toggleGridView() async {
    _isGridView = !_isGridView;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kGridView, _isGridView);
  }

  Future<void> openNoteById(String noteId) async {
    final note = await db.getNoteById(noteId);
    if (note != null) {
      if (_selectedNote != null && _selectedNote!.id != note.id) {
        _noteBackStack.add(_selectedNote!.id);
      }
      _selectedNote = note;
      notifyListeners();
    }
  }

  Future<void> reload() async {
    _folders = await db.getFolders();
    _sharedFolderIds = await db.getSharedFolderIds();
    _sharedNoteIds = await db.getSharedNoteIds();

    var loadedNotes = await db.getNotes(
      folderId: _filter == SidebarFilter.folder ? _selectedFolderId : null,
      onlyPinned: _filter == SidebarFilter.pinned,
      onlySharedWithMe: _filter == SidebarFilter.sharedWithMe,
      onlyTrash: _filter == SidebarFilter.trash,
      tag: _selectedTag,
      searchQuery: _searchQuery,
    );

    if (_filter == SidebarFilter.openTodos && _searchQuery.trim().isEmpty) {
      loadedNotes = loadedNotes
          .where((n) => NoteDocument.fromJsonString(n.contentJson).openTodoCount > 0)
          .toList();
    }
    _notes = loadedNotes;

    if (_selectedNote != null) {
      final refreshed = await db.getNoteById(_selectedNote!.id);
      _selectedNote = refreshed;
    }
    notifyListeners();
    unawaited(WidgetBridge.refreshWidgets());
  }

  Future<void> selectFilter(SidebarFilter filter, {String? folderId}) async {
    _filter = filter;
    _selectedFolderId = folderId;
    _selectedTag = null;
    await reload();
  }

  Future<void> selectTag(String? tag) async {
    _selectedTag = tag;
    await reload();
  }

  Future<void> setSearchQuery(String query) async {
    _searchQuery = query;
    await reload();
  }

  void selectNote(NoteModel? note) {
    if (note == null) {
      _noteBackStack.clear();
    }
    _selectedNote = note;
    notifyListeners();
  }

  Future<bool> navigateBackFromNote() async {
    if (_selectedNote == null) return false;
    while (_noteBackStack.isNotEmpty) {
      final prevId = _noteBackStack.removeLast();
      final prevNote = await db.getNoteById(prevId);
      if (prevNote != null && !prevNote.isTrashed) {
        _selectedNote = prevNote;
        notifyListeners();
        return true;
      }
    }
    _selectedNote = null;
    notifyListeners();
    return true;
  }

  Future<FolderModel> createFolder(String name, {String icon = 'folder'}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final folder = FolderModel(
      id: _uuid.v4(),
      ownerId: _localOwnerId,
      name: name.trim(),
      icon: icon,
      sortOrder: _folders.length,
      updatedAt: now,
      dirty: true,
    );
    await db.upsertFolder(folder);
    await reload();
    unawaited(syncNow());
    return folder;
  }

  Future<void> renameFolder(FolderModel folder, String newName) async {
    if (!folder.canWrite || newName.trim().isEmpty) return;
    final updated = folder.copyWith(
      name: newName.trim(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      dirty: true,
    );
    await db.upsertFolder(updated);
    await reload();
    unawaited(syncNow());
  }

  Future<void> deleteFolder(FolderModel folder) async {
    if (folder.permission != 'owner') return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final deleted = folder.copyWith(
      deletedAt: now,
      updatedAt: now,
      dirty: true,
    );
    await db.upsertFolder(deleted);
    if (_selectedFolderId == folder.id) {
      _filter = SidebarFilter.all;
      _selectedFolderId = null;
    }
    await reload();
    unawaited(syncNow());
  }

  Future<void> reorderFolders(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _folders.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= _folders.length || oldIndex == newIndex) return;

    final reordered = List<FolderModel>.from(_folders);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);

    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < reordered.length; i++) {
      final f = reordered[i];
      if (f.sortOrder != i) {
        final updated = f.copyWith(
          sortOrder: i,
          updatedAt: now,
          dirty: f.canWrite,
        );
        reordered[i] = updated;
        await db.upsertFolder(updated);
      }
    }
    _folders = reordered;
    notifyListeners();
    unawaited(syncNow());
  }

  Future<NoteModel> createNote({
    String title = '',
    String? initialBody,
    String? folderId,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final targetFolderId = folderId ??
        (_filter == SidebarFilter.folder
            ? _selectedFolderId
            : (_folders.isNotEmpty ? _folders.first.id : null));

    final doc = (initialBody != null && initialBody.trim().isNotEmpty)
        ? NoteDocument.fromPlainText(initialBody)
        : NoteDocument.empty();

    final note = NoteModel(
      id: _uuid.v4(),
      ownerId: _localOwnerId,
      folderId: targetFolderId,
      title: title,
      contentJson: doc.toJsonString(),
      plainText: doc.extractPlainText(),
      tags: const [],
      isPinned: false,
      createdAt: now,
      updatedAt: now,
      dirty: true,
    );

    await db.upsertNote(note);
    _selectedNote = note;
    if (_filter == SidebarFilter.trash) {
      _filter = SidebarFilter.all;
    }
    await reload();
    unawaited(syncNow());
    return note;
  }

  void updateActiveNoteDebounced({
    required NoteModel note,
    String? title,
    NoteDocument? document,
    List<String>? tags,
  }) {
    if (!note.canWrite) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = note.copyWith(
      title: title ?? note.title,
      contentJson: document?.toJsonString() ?? note.contentJson,
      plainText: document?.extractPlainText() ?? note.plainText,
      tags: tags ?? note.tags,
      updatedAt: now,
      dirty: true,
    );
    _selectedNote = updated;
    final idx = _notes.indexWhere((n) => n.id == updated.id);
    if (idx != -1) {
      _notes[idx] = updated;
    }
    notifyListeners();

    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 350), () async {
      await db.upsertNote(updated);
      unawaited(WidgetBridge.refreshWidgets());
      unawaited(syncNow());
    });
  }

  Future<void> togglePin(NoteModel note) async {
    if (!note.canWrite) return;
    final updated = note.copyWith(
      isPinned: !note.isPinned,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      dirty: true,
    );
    await db.upsertNote(updated);
    await reload();
    unawaited(syncNow());
  }

  Future<void> moveNoteToFolder(NoteModel note, String? folderId) async {
    if (!note.canWrite) return;
    final updated = note.copyWith(
      folderId: folderId,
      clearFolderId: folderId == null,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      dirty: true,
    );
    await db.upsertNote(updated);
    await reload();
    unawaited(syncNow());
  }

  Future<void> trashNote(NoteModel note) async {
    if (!note.canWrite) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = note.copyWith(
      deletedAt: now,
      updatedAt: now,
      dirty: true,
    );
    await db.upsertNote(updated);
    if (_selectedNote?.id == note.id) {
      _selectedNote = null;
    }
    await reload();
    unawaited(syncNow());
  }

  Future<void> restoreNote(NoteModel note) async {
    if (!note.canWrite) return;
    final updated = note.copyWith(
      clearDeletedAt: true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      dirty: true,
    );
    await db.upsertNote(updated);
    await reload();
    unawaited(syncNow());
  }

  Future<void> reorderNotes(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _notes.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= _notes.length || oldIndex == newIndex) return;

    final reordered = List<NoteModel>.from(_notes);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);

    for (var i = 0; i < reordered.length; i++) {
      final n = reordered[i];
      if (n.sortOrder != i) {
        final updated = n.copyWith(sortOrder: i);
        reordered[i] = updated;
        await db.upsertNote(updated);
      }
    }
    _notes = reordered;
    notifyListeners();
  }

  Future<List<NoteModel>> getAllActiveNotes() async {
    return db.getNotes();
  }

  Future<List<NoteBlock>> _blocksFromSharedPayload(SharedPayload payload, String noteId) async {
    final blocks = <NoteBlock>[];
    if (payload.imagePath != null && File(payload.imagePath!).existsSync()) {
      String? mediaId;
      if (isAuthenticated) {
        try {
          mediaId = await uploadImageForNote(File(payload.imagePath!), noteId);
        } catch (_) {}
      }
      blocks.add(NoteBlock.create(
        type: BlockType.image,
        mediaId: mediaId,
        localImagePath: payload.imagePath,
        text: payload.subject ?? '',
      ));
    }

    final url = payload.extractedUrl;
    final rawText = payload.text?.trim() ?? '';
    if (url != null) {
      final preview = await LinkPreviewService.fetch(url);
      final label = (payload.subject?.trim().isNotEmpty == true)
          ? payload.subject!.trim()
          : (preview?.title ?? url);
      blocks.add(NoteBlock.create(
        type: BlockType.link,
        text: label,
        url: url,
        previewTitle: preview?.title,
        previewDescription: preview?.description,
        previewImageUrl: preview?.imageUrl,
        showPreview: true,
      ));
      final remainder = rawText.replaceFirst(url, '').trim();
      if (remainder.isNotEmpty) {
        blocks.add(NoteBlock.create(text: remainder));
      }
    } else if (rawText.isNotEmpty) {
      for (final line in rawText.split('\n')) {
        blocks.add(NoteBlock.create(text: line));
      }
    }
    if (blocks.isEmpty) {
      blocks.add(NoteBlock.create());
    }
    return blocks;
  }

  Future<NoteModel> createNoteFromSharedPayload(SharedPayload payload) async {
    final note = await createNote(title: payload.subject?.trim() ?? '');
    final blocks = await _blocksFromSharedPayload(payload, note.id);
    final doc = NoteDocument(blocks: blocks);
    final title = note.title.isNotEmpty
        ? note.title
        : (blocks.first.type == BlockType.link && blocks.first.text.isNotEmpty
            ? blocks.first.text
            : '');
    final updated = note.copyWith(
      title: title,
      contentJson: doc.toJsonString(),
      plainText: doc.extractPlainText(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      dirty: true,
    );
    await db.upsertNote(updated);
    _selectedNote = updated;
    await reload();
    unawaited(syncNow());
    return updated;
  }

  Future<void> appendSharedPayloadToNote(NoteModel target, SharedPayload payload) async {
    final fresh = await db.getNoteById(target.id) ?? target;
    final existingDoc = NoteDocument.fromJsonString(fresh.contentJson);
    final newBlocks = await _blocksFromSharedPayload(payload, fresh.id);
    final merged = NoteDocument(blocks: [...existingDoc.blocks, ...newBlocks]);

    final updated = fresh.copyWith(
      contentJson: merged.toJsonString(),
      plainText: merged.extractPlainText(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      dirty: true,
    );
    await db.upsertNote(updated);
    _filter = SidebarFilter.all;
    _selectedNote = updated;
    await reload();
    unawaited(syncNow());
  }

  Future<void> handleDeepLink(Uri uri) async {
    if (uri.scheme != 'zettelwerk') return;
    if (uri.host == 'note' && uri.pathSegments.isNotEmpty) {
      final id = uri.pathSegments.first;
      final note = await db.getNoteById(id);
      if (note != null) {
        _filter = SidebarFilter.all;
        _selectedNote = note;
        await reload();
      }
    } else if (uri.host == 'new') {
      final title = uri.queryParameters['title'] ?? '';
      final body = uri.queryParameters['body'] ?? '';
      await createNote(title: title, initialBody: body);
    } else if (uri.host == 'voice') {
      await createNote(title: 'Sprachnotiz');
      _pendingVoiceCapture = true;
      notifyListeners();
    }
  }

  Future<String?> uploadImageForNote(File file, String noteId) async {
    if (!sync.isAuthenticated) return null;
    return sync.uploadImage(file, noteId: noteId);
  }

  Future<void> loginAndSync({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    await sync.login(serverUrl: serverUrl, username: username, password: password);
    await db.clearAllData();
    sync.connectWebSocket();
    await syncNow();
  }

  Future<void> registerAndSync({
    required String serverUrl,
    required String username,
    required String displayName,
    required String password,
  }) async {
    await sync.register(
      serverUrl: serverUrl,
      username: username,
      displayName: displayName,
      password: password,
    );
    sync.connectWebSocket();
    await syncNow();
  }

  Future<void> logout({bool allDevices = false}) async {
    await sync.logout(allDevices: allDevices);
    await db.clearAllData();
    _selectedNote = null;
    await _ensureDefaultLocalFolder();
    await reload();
  }

  Future<void> syncNow() async {
    if (!sync.isAuthenticated || _isSyncing) return;
    _isSyncing = true;
    _syncState = SyncConnectionState.syncing;
    _lastSyncError = null;
    notifyListeners();

    try {
      final dirtyFolders = await db.getDirtyFolders();
      final dirtyNotes = await db.getDirtyNotes();
      if (dirtyFolders.isNotEmpty || dirtyNotes.isNotEmpty) {
        final pushRes = await sync.pushDirty(folders: dirtyFolders, notes: dirtyNotes);
        for (final f in (pushRes['acceptedFolders'] as List? ?? const [])) {
          final m = f as Map<String, dynamic>;
          await db.markFolderSynced(m['id'] as String, (m['version'] as num).toInt());
        }
        for (final n in (pushRes['acceptedNotes'] as List? ?? const [])) {
          final m = n as Map<String, dynamic>;
          await db.markNoteSynced(m['id'] as String, (m['version'] as num).toInt());
        }
      }

      final pulled = await sync.pullDelta();
      for (final f in pulled.folders) {
        await db.upsertFolder(f);
      }
      for (final n in pulled.notes) {
        await db.upsertNote(n);
      }
      await db.replaceShares(
        folderShares: pulled.folderShares,
        noteShares: pulled.noteShares,
      );

      _syncState = SyncConnectionState.connected;
      await reload();
    } catch (e) {
      _syncState = SyncConnectionState.error;
      _lastSyncError = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
    } finally {
      _isSyncing = false;
    }
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    sync.dispose();
    super.dispose();
  }
}
