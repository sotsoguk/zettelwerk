import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/entities.dart';
import '../models/note_block.dart';
import '../services/share_receiver_service.dart';
import '../state/app_controller.dart';
import 'dialogs/export_sheet.dart';
import 'dialogs/move_folder_dialog.dart';
import 'dialogs/receive_share_sheet.dart';
import 'dialogs/settings_dialog.dart';
import 'dialogs/share_dialog.dart';
import 'editor/block_editor.dart';

class HomeScreen extends StatefulWidget {
  final AppController controller;
  final ShareReceiverService? shareReceiver;

  const HomeScreen({super.key, required this.controller, this.shareReceiver});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _searchCtrl = TextEditingController();
  final _dateFormat = DateFormat('dd.MM.yy HH:mm');
  StreamSubscription<SharedPayload>? _shareSub;
  bool _gridReorderMode = false;

  @override
  void initState() {
    super.initState();
    final receiver = widget.shareReceiver;
    if (receiver != null) {
      _shareSub = receiver.stream.listen((payload) {
        if (!mounted) return;
        showReceiveShareSheet(
          context: context,
          controller: widget.controller,
          payload: payload,
        );
      });
      unawaited(receiver.init());
    }
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _showCreateFolderDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Neuer Ordner'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'z. B. Gemeinsam, Rezepte, Urlaub',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Anlegen'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && name.trim().isNotEmpty) {
      final folder = await widget.controller.createFolder(name.trim());
      await widget.controller.selectFilter(SidebarFilter.folder, folderId: folder.id);
    }
  }

  Future<void> _showFolderActions(FolderModel folder) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(folder.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            if (folder.permission == 'owner') ...[
              ListTile(
                leading: const Icon(Icons.person_add_alt_1_outlined),
                title: const Text('Ordner teilen'),
                onTap: () => Navigator.pop(ctx, 'share'),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Umbenennen'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
                title: Text(
                  'Löschen',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ],
          ],
        ),
      ),
    );

    if (!mounted) return;
    if (action == 'share') {
      await showDialog<void>(
        context: context,
        builder: (_) => ShareDialog(
          controller: widget.controller,
          targetId: folder.id,
          targetTitle: folder.name,
          isFolder: true,
        ),
      );
    } else if (action == 'rename') {
      final ctrl = TextEditingController(text: folder.name);
      final newName = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ordner umbenennen'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(border: OutlineInputBorder()),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Speichern'),
            ),
          ],
        ),
      );
      ctrl.dispose();
      if (newName != null && newName.trim().isNotEmpty) {
        await widget.controller.renameFolder(folder, newName);
      }
    } else if (action == 'delete') {
      await widget.controller.deleteFolder(folder);
    }
  }

  void _openSettingsDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => SettingsDialog(controller: widget.controller),
    );
  }

  void _openShareNoteDialog(NoteModel note) {
    showDialog<void>(
      context: context,
      builder: (_) => ShareDialog(
        controller: widget.controller,
        targetId: note.id,
        targetTitle: note.title.isEmpty ? 'Unbenannte Notiz' : note.title,
        isFolder: false,
      ),
    );
  }

  Future<void> _showNoteContextMenu(NoteModel note) async {
    final scheme = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                note.isPinned ? Icons.push_pin : Icons.description_outlined,
                color: scheme.primary,
              ),
              title: Text(
                note.title.isEmpty ? 'Unbenannte Notiz' : note.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const Divider(height: 1),
            if (note.isTrashed)
              ListTile(
                leading: const Icon(Icons.restore_from_trash),
                title: const Text('Wiederherstellen'),
                onTap: () => Navigator.pop(ctx, 'restore'),
              )
            else ...[
              if (widget.controller.isGridView &&
                  widget.controller.searchQuery.isEmpty &&
                  widget.controller.filter != SidebarFilter.trash)
                ListTile(
                  leading: const Icon(Icons.open_with_rounded),
                  title: const Text('Kacheln anordnen'),
                  onTap: () => Navigator.pop(ctx, 'reorder_grid'),
                ),
              if (note.canWrite)
                ListTile(
                  leading: Icon(note.isPinned ? Icons.push_pin : Icons.push_pin_outlined),
                  title: Text(note.isPinned ? 'Lösen' : 'Anpinnen'),
                  onTap: () => Navigator.pop(ctx, 'pin'),
                ),
              if (note.canWrite)
                ListTile(
                  leading: const Icon(Icons.drive_file_move_outlined),
                  title: const Text('In Ordner verschieben'),
                  onTap: () => Navigator.pop(ctx, 'move'),
                ),
              if (note.permission == 'owner')
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1_outlined),
                  title: const Text('Mit Konto teilen'),
                  onTap: () => Navigator.pop(ctx, 'share_account'),
                ),
              ListTile(
                leading: const Icon(Icons.ios_share_outlined),
                title: const Text('Teilen / Exportieren (TXT, MD, PDF)'),
                onTap: () => Navigator.pop(ctx, 'export'),
              ),
              if (note.canWrite)
                ListTile(
                  leading: Icon(Icons.delete_outline, color: scheme.error),
                  title: Text('Löschen', style: TextStyle(color: scheme.error)),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
            ],
            const SizedBox(height: 6),
          ],
        ),
      ),
    );

    if (!mounted || action == null) return;
    switch (action) {
      case 'reorder_grid':
        setState(() => _gridReorderMode = true);
      case 'pin':
        await widget.controller.togglePin(note);
      case 'move':
        await showMoveToFolderSheet(
          context: context,
          controller: widget.controller,
          note: note,
        );
      case 'share_account':
        _openShareNoteDialog(note);
      case 'export':
        await showExportNoteSheet(context, note);
      case 'delete':
        await widget.controller.trashNote(note);
      case 'restore':
        await widget.controller.restoreNote(note);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            if (width >= 920) {
              return _buildDesktopLayout();
            }
            if (width >= 600) {
              return _buildTabletLayout();
            }
            return _buildMobileLayout();
          },
        );
      },
    );
  }

  Widget _buildDesktopLayout() {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Row(
        children: [
          SizedBox(
            width: 240,
            child: Material(
              color: scheme.surfaceContainerLow,
              child: _buildSidebar(closeDrawer: false),
            ),
          ),
          VerticalDivider(width: 1, color: scheme.outlineVariant),
          SizedBox(
            width: 300,
            child: _buildNoteListPane(isMobile: false),
          ),
          VerticalDivider(width: 1, color: scheme.outlineVariant),
          Expanded(child: _buildEditorPane()),
        ],
      ),
    );
  }

  Widget _buildTabletLayout() {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      drawer: Drawer(child: _buildSidebar(closeDrawer: true)),
      body: Row(
        children: [
          SizedBox(
            width: 280,
            child: _buildNoteListPane(isMobile: false, showMenuButton: true),
          ),
          VerticalDivider(width: 1, color: scheme.outlineVariant),
          Expanded(child: _buildEditorPane()),
        ],
      ),
    );
  }

  Widget _buildMobileLayout() {
    final selected = widget.controller.selectedNote;
    if (selected != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            widget.controller.navigateBackFromNote();
          }
        },
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => widget.controller.navigateBackFromNote(),
            ),
            titleSpacing: 0,
            title: const Text('Zurück', style: TextStyle(fontSize: 16)),
          ),
          body: _buildEditorPane(),
        ),
      );
    }

    return PopScope(
      canPop: !_gridReorderMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _gridReorderMode) {
          setState(() => _gridReorderMode = false);
        }
      },
      child: Scaffold(
        drawer: Drawer(child: _buildSidebar(closeDrawer: true)),
        body: _buildNoteListPane(isMobile: true, showMenuButton: true),
        floatingActionButton: _gridReorderMode
            ? null
            : FloatingActionButton(
                onPressed: () => widget.controller.createNote(),
                child: const Icon(Icons.edit_note_rounded),
              ),
      ),
    );
  }

  Widget _buildSidebar({required bool closeDrawer}) {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    void pick(SidebarFilter filter, {String? folderId}) {
      ctrl.selectFilter(filter, folderId: folderId);
      if (closeDrawer && Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    }

    IconData syncIcon;
    Color syncColor;
    switch (ctrl.syncState) {
      case SyncConnectionState.connected:
        syncIcon = Icons.cloud_done_outlined;
        syncColor = Colors.green;
      case SyncConnectionState.syncing:
        syncIcon = Icons.sync;
        syncColor = scheme.primary;
      case SyncConnectionState.error:
        syncIcon = Icons.cloud_off_outlined;
        syncColor = scheme.error;
      case SyncConnectionState.offline:
        syncIcon = Icons.cloud_queue_outlined;
        syncColor = scheme.onSurface.withValues(alpha: 0.55);
    }

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                Icon(Icons.sticky_note_2_rounded, color: scheme.primary, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Zettelwerk',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined, size: 20),
                  onPressed: _openSettingsDialog,
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                _sidebarTile(
                  icon: Icons.notes_rounded,
                  label: 'Alle Notizen',
                  selected: ctrl.filter == SidebarFilter.all,
                  onTap: () => pick(SidebarFilter.all),
                ),
                _sidebarTile(
                  icon: Icons.push_pin_outlined,
                  label: 'Angepinnt',
                  selected: ctrl.filter == SidebarFilter.pinned,
                  onTap: () => pick(SidebarFilter.pinned),
                ),
                _sidebarTile(
                  icon: Icons.check_circle_outline,
                  label: 'Offene ToDos',
                  selected: ctrl.filter == SidebarFilter.openTodos,
                  onTap: () => pick(SidebarFilter.openTodos),
                ),
                _sidebarTile(
                  icon: Icons.people_outline,
                  label: 'Mit mir geteilt',
                  selected: ctrl.filter == SidebarFilter.sharedWithMe,
                  onTap: () => pick(SidebarFilter.sharedWithMe),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Row(
                    children: [
                      Text(
                        'ORDNER',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.8,
                          color: scheme.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Neuer Ordner',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                        onPressed: _showCreateFolderDialog,
                      ),
                    ],
                  ),
                ),

                // Drag & Drop reorderable folder list
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: ctrl.folders.length,
                  onReorder: ctrl.reorderFolders,
                  itemBuilder: (context, index) {
                    final folder = ctrl.folders[index];
                    final selected =
                        ctrl.filter == SidebarFilter.folder && ctrl.selectedFolderId == folder.id;
                    return Material(
                      key: ValueKey(folder.id),
                      color: Colors.transparent,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.only(left: 4, right: 4),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          selected: selected,
                          selectedTileColor: scheme.primaryContainer,
                          leading: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ReorderableDragStartListener(
                                index: index,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                                  child: Icon(
                                    Icons.drag_indicator,
                                    size: 15,
                                    color: scheme.onSurface.withValues(alpha: 0.3),
                                  ),
                                ),
                              ),
                              Icon(
                                folder.isSharedWithMe || ctrl.sharedFolderIds.contains(folder.id)
                                    ? Icons.folder_shared_outlined
                                    : Icons.folder_outlined,
                                size: 19,
                                color: selected ? scheme.primary : null,
                              ),
                            ],
                          ),
                          title: Text(
                            folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                          trailing: folder.permission == 'owner'
                              ? IconButton(
                                  icon: const Icon(Icons.more_horiz, size: 16),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _showFolderActions(folder),
                                )
                              : null,
                          onTap: () => pick(SidebarFilter.folder, folderId: folder.id),
                          onLongPress: () => _showFolderActions(folder),
                        ),
                      ),
                    );
                  },
                ),

                const SizedBox(height: 12),
                _sidebarTile(
                  icon: Icons.delete_outline,
                  label: 'Papierkorb',
                  selected: ctrl.filter == SidebarFilter.trash,
                  onTap: () => pick(SidebarFilter.trash),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            dense: true,
            leading: Icon(syncIcon, color: syncColor, size: 20),
            title: Text(
              ctrl.currentUser != null ? ctrl.currentUser!.displayName : 'Lokal (Offline)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              ctrl.currentUser != null ? '@${ctrl.currentUser!.username}' : 'Einstellungen & Sync…',
              style: const TextStyle(fontSize: 11),
            ),
            trailing: ctrl.isAuthenticated
                ? IconButton(
                    tooltip: 'Synchronisieren',
                    icon: const Icon(Icons.sync, size: 18),
                    onPressed: () => ctrl.syncNow(),
                  )
                : const Icon(Icons.settings_outlined, size: 18),
            onTap: _openSettingsDialog,
          ),
        ],
      ),
    );
  }

  Widget _sidebarTile({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: ListTile(
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        selected: selected,
        selectedTileColor: scheme.primaryContainer,
        leading: Icon(icon, size: 19, color: selected ? scheme.primary : null),
        title: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
        ),
        onTap: onTap,
      ),
    );
  }

  Widget _buildNoteListPane({required bool isMobile, bool showMenuButton = false}) {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    String headerTitle;
    switch (ctrl.filter) {
      case SidebarFilter.all:
        headerTitle = 'Alle Notizen';
      case SidebarFilter.pinned:
        headerTitle = 'Angepinnt';
      case SidebarFilter.openTodos:
        headerTitle = 'Offene ToDos';
      case SidebarFilter.sharedWithMe:
        headerTitle = 'Mit mir geteilt';
      case SidebarFilter.trash:
        headerTitle = 'Papierkorb';
      case SidebarFilter.folder:
        headerTitle = ctrl.folders
                .where((f) => f.id == ctrl.selectedFolderId)
                .map((f) => f.name)
                .firstOrNull ??
            'Ordner';
    }

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
            child: Row(
              children: [
                if (showMenuButton)
                  Builder(
                    builder: (ctx) => IconButton(
                      icon: const Icon(Icons.menu),
                      onPressed: () => Scaffold.of(ctx).openDrawer(),
                    ),
                  ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    headerTitle,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: ctrl.isGridView ? 'Listenansicht' : 'Kachelansicht',
                  icon: Icon(
                    ctrl.isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
                    size: 20,
                  ),
                  onPressed: () {
                    if (_gridReorderMode) {
                      setState(() => _gridReorderMode = false);
                    }
                    ctrl.toggleGridView();
                  },
                ),
                if (isMobile)
                  IconButton(
                    tooltip: 'Einstellungen',
                    icon: const Icon(Icons.settings_outlined, size: 21),
                    onPressed: _openSettingsDialog,
                  ),
                if (!isMobile)
                  IconButton.filledTonal(
                    tooltip: 'Neue Notiz',
                    icon: const Icon(Icons.edit_note_rounded, size: 20),
                    onPressed: () => ctrl.createNote(),
                  ),
              ],
            ),
          ),

          // Search Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Suchen…',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          ctrl.setSearchQuery('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: scheme.surfaceContainerLow,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (v) => ctrl.setSearchQuery(v),
            ),
          ),

          if (ctrl.allTags.isNotEmpty)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final tag in ctrl.allTags)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text('#$tag', style: const TextStyle(fontSize: 11.5)),
                        selected: ctrl.selectedTag == tag,
                        visualDensity: VisualDensity.compact,
                        onSelected: (sel) => ctrl.selectTag(sel ? tag : null),
                      ),
                    ),
                ],
              ),
            ),

          const SizedBox(height: 4),

          Expanded(
            child: ctrl.notes.isEmpty
                ? Center(
                    child: Text(
                      ctrl.searchQuery.isNotEmpty ? 'Keine Treffer' : 'Noch keine Notizen',
                      style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.5)),
                    ),
                  )
                : ctrl.isGridView
                    ? _buildNotesGridView(ctrl, scheme)
                    : ReorderableListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    buildDefaultDragHandles: false,
                    itemCount: ctrl.notes.length,
                    onReorder: (oldIndex, newIndex) {
                      if (ctrl.searchQuery.isEmpty && ctrl.filter != SidebarFilter.trash) {
                        ctrl.reorderNotes(oldIndex, newIndex);
                      }
                    },
                    itemBuilder: (context, index) {
                      final note = ctrl.notes[index];
                      final isSelected = ctrl.selectedNote?.id == note.id;
                      final preview = note.plainText.replaceAll(RegExp(r'\s+'), ' ').trim();
                      final isShared =
                          note.isSharedWithMe || ctrl.sharedNoteIds.contains(note.id);
                      final canReorder =
                          ctrl.searchQuery.isEmpty && ctrl.filter != SidebarFilter.trash;

                      return Padding(
                        key: ValueKey(note.id),
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Material(
                          color: isSelected ? scheme.primaryContainer : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => ctrl.selectNote(note),
                            onLongPress: () => _showNoteContextMenu(note),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(6, 10, 12, 10),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (canReorder)
                                    ReorderableDragStartListener(
                                      index: index,
                                      child: Padding(
                                        padding: const EdgeInsets.only(top: 2, right: 4),
                                        child: Icon(
                                          Icons.drag_indicator,
                                          size: 16,
                                          color: scheme.onSurface.withValues(alpha: 0.26),
                                        ),
                                      ),
                                    )
                                  else
                                    const SizedBox(width: 6),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            if (note.isPinned)
                                              Padding(
                                                padding: const EdgeInsets.only(right: 4),
                                                child: Icon(
                                                  Icons.push_pin,
                                                  size: 14,
                                                  color: scheme.primary,
                                                ),
                                              ),
                                            Expanded(
                                              child: Text(
                                                note.title.isEmpty
                                                    ? 'Unbenannte Notiz'
                                                    : note.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 14.5,
                                                ),
                                              ),
                                            ),
                                            if (isShared)
                                              Icon(
                                                Icons.people_outline,
                                                size: 15,
                                                color: scheme.primary,
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          preview.isEmpty ? 'Kein weiterer Text' : preview,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: scheme.onSurface.withValues(alpha: 0.65),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _dateFormat.format(
                                            DateTime.fromMillisecondsSinceEpoch(note.updatedAt),
                                          ),
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: scheme.onSurface.withValues(alpha: 0.45),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotesGridView(AppController ctrl, ColorScheme scheme) {
    final canReorder = _gridReorderMode &&
        ctrl.searchQuery.isEmpty &&
        ctrl.filter != SidebarFilter.trash;

    Widget buildTileCard(NoteModel note, {bool isDraggingTarget = false, bool elevated = false}) {
      final isSelected = ctrl.selectedNote?.id == note.id;
      final preview = note.plainText.replaceAll(RegExp(r'\s+'), ' ').trim();
      final isShared = note.isSharedWithMe || ctrl.sharedNoteIds.contains(note.id);
      final openTodos = NoteDocument.fromJsonString(note.contentJson).openTodoCount;

      return Material(
        elevation: elevated ? 6 : 0,
        color: isDraggingTarget
            ? scheme.primaryContainer.withValues(alpha: 0.7)
            : (isSelected ? scheme.primaryContainer : scheme.surfaceContainerLow),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: canReorder ? null : () => ctrl.selectNote(note),
          onLongPress: canReorder ? null : () => _showNoteContextMenu(note),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDraggingTarget || canReorder
                    ? scheme.primary
                    : (isSelected ? scheme.primary : scheme.outlineVariant),
                width: isDraggingTarget ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (canReorder)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(Icons.drag_indicator, size: 15, color: scheme.primary),
                      )
                    else if (note.isPinned)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(Icons.push_pin, size: 13, color: scheme.primary),
                      ),
                    Expanded(
                      child: Text(
                        note.title.isEmpty ? 'Unbenannte Notiz' : note.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                    ),
                    if (isShared) Icon(Icons.people_outline, size: 14, color: scheme.primary),
                  ],
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: Text(
                    preview.isEmpty ? 'Kein weiterer Text' : preview,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: scheme.onSurface.withValues(alpha: 0.72),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _dateFormat.format(DateTime.fromMillisecondsSinceEpoch(note.updatedAt)),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurface.withValues(alpha: 0.48),
                        ),
                      ),
                    ),
                    if (openTodos > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '☐ $openTodos',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        if (canReorder)
          Container(
            margin: const EdgeInsets.fromLTRB(10, 2, 10, 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.open_with_rounded, size: 16, color: scheme.onPrimaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Kacheln ziehen zum Anordnen',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () => setState(() => _gridReorderMode = false),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: const Text('Fertig'),
                ),
              ],
            ),
          ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 80),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 0.92,
            ),
            itemCount: ctrl.notes.length,
            itemBuilder: (context, index) {
              final note = ctrl.notes[index];
              if (!canReorder) {
                return buildTileCard(note);
              }
              return DragTarget<int>(
                onWillAcceptWithDetails: (details) => details.data != index,
                onAcceptWithDetails: (details) {
                  final fromIndex = details.data;
                  final toIndex = fromIndex < index ? index + 1 : index;
                  ctrl.reorderNotes(fromIndex, toIndex);
                },
                builder: (context, candidateData, _) {
                  final isTarget = candidateData.isNotEmpty;
                  return Draggable<int>(
                    data: index,
                    feedback: SizedBox(
                      width: 170,
                      height: 170,
                      child: Opacity(
                        opacity: 0.9,
                        child: buildTileCard(note, elevated: true),
                      ),
                    ),
                    childWhenDragging: Opacity(
                      opacity: 0.3,
                      child: buildTileCard(note),
                    ),
                    child: buildTileCard(note, isDraggingTarget: isTarget),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildEditorPane() {
    final note = widget.controller.selectedNote;
    if (note == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.sticky_note_2_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              'Notiz auswählen oder neue anlegen',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => widget.controller.createNote(),
              icon: const Icon(Icons.add),
              label: const Text('Neue Notiz'),
            ),
          ],
        ),
      );
    }

    return BlockEditor(
      note: note,
      controller: widget.controller,
      onShare: () => _openShareNoteDialog(note),
      onDelete: () => widget.controller.trashNote(note),
    );
  }
}
