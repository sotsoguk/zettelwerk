import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/entities.dart';
import '../../models/note_block.dart';
import '../../services/link_preview_service.dart';
import '../../services/ocr_service.dart';
import '../../state/app_controller.dart';
import '../dialogs/export_sheet.dart';
import '../dialogs/move_folder_dialog.dart';
import '../dialogs/voice_capture_sheet.dart';
import 'inline_rich_text_controller.dart';

class _EditorSnapshot {
  final String title;
  final List<NoteBlock> blocks;

  const _EditorSnapshot(this.title, this.blocks);
}

class BlockEditor extends StatefulWidget {
  final NoteModel note;
  final AppController controller;
  final VoidCallback? onShare;
  final VoidCallback? onDelete;

  const BlockEditor({
    super.key,
    required this.note,
    required this.controller,
    this.onShare,
    this.onDelete,
  });

  @override
  State<BlockEditor> createState() => _BlockEditorState();
}

class _BlockEditorState extends State<BlockEditor> {
  static const int _maxHistory = 80;

  late TextEditingController _titleController;
  late List<NoteBlock> _blocks;
  final Map<String, InlineRichTextController> _blockControllers = {};
  final Map<String, FocusNode> _focusNodes = {};
  final Map<String, Future<Uint8List?>> _mediaFutures = {};
  String? _activeBlockId;
  final Set<String> _ocrRunningIds = {};
  final ImagePicker _imagePicker = ImagePicker();

  final List<_EditorSnapshot> _undoStack = [];
  final List<_EditorSnapshot> _redoStack = [];
  int _lastTypingSnapshotMs = 0;

  bool get _canUndo => _undoStack.isNotEmpty;
  bool get _canRedo => _redoStack.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _loadFromNote(widget.note);
    _checkPendingVoice();
  }

  @override
  void didUpdateWidget(covariant BlockEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.id != widget.note.id) {
      _disposeBlockControllers();
      _undoStack.clear();
      _redoStack.clear();
      _loadFromNote(widget.note);
      _checkPendingVoice();
    } else if (oldWidget.note.version != widget.note.version && !widget.note.dirty) {
      _disposeBlockControllers();
      _loadFromNote(widget.note);
    }
  }

  void _checkPendingVoice() {
    if (widget.controller.pendingVoiceCapture) {
      widget.controller.consumePendingVoiceCapture();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openVoiceCapture();
      });
    }
  }

  void _loadFromNote(NoteModel note) {
    _titleController = TextEditingController(text: note.title);
    final doc = NoteDocument.fromJsonString(note.contentJson);
    _blocks = List<NoteBlock>.from(doc.blocks);
    if (_blocks.isEmpty) {
      _blocks = [NoteBlock.create()];
    }
    _activeBlockId = _blocks.first.id;
    for (final b in _blocks) {
      _ensureControllerFor(b);
    }
  }

  void _disposeBlockControllers() {
    _titleController.dispose();
    for (final c in _blockControllers.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
    _blockControllers.clear();
    _focusNodes.clear();
    _mediaFutures.clear();
  }

  @override
  void dispose() {
    _disposeBlockControllers();
    super.dispose();
  }

  List<NoteBlock> _cloneBlocks(List<NoteBlock> source) {
    return source
        .map((b) => b.copyWith(rows: b.rows.map((r) => List<String>.from(r)).toList()))
        .toList();
  }

  void _recordUndoSnapshot({bool coalesceTyping = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (coalesceTyping && now - _lastTypingSnapshotMs < 900 && _undoStack.isNotEmpty) {
      return;
    }
    _lastTypingSnapshotMs = now;
    _undoStack.add(_EditorSnapshot(_titleController.text, _cloneBlocks(_blocks)));
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  void _applySnapshot(_EditorSnapshot snap) {
    _titleController.value = TextEditingValue(
      text: snap.title,
      selection: TextSelection.collapsed(offset: snap.title.length),
    );
    _blocks = _cloneBlocks(snap.blocks);
    if (_blocks.isEmpty) {
      _blocks = [NoteBlock.create()];
    }
    final validIds = _blocks.map((b) => b.id).toSet();
    final staleIds = _blockControllers.keys.where((id) => !validIds.contains(id)).toList();
    for (final id in staleIds) {
      _blockControllers.remove(id)?.dispose();
      _focusNodes.remove(id)?.dispose();
    }
    for (final b in _blocks) {
      final ctrl = _ensureControllerFor(b);
      if (ctrl.text != b.text) {
        ctrl.value = TextEditingValue(
          text: b.text,
          selection: TextSelection.collapsed(offset: b.text.length),
        );
      }
    }
    if (!validIds.contains(_activeBlockId)) {
      _activeBlockId = _blocks.first.id;
    }
    setState(() {});
    _commitChanges();
  }

  void _undo() {
    if (!_canUndo) return;
    _redoStack.add(_EditorSnapshot(_titleController.text, _cloneBlocks(_blocks)));
    final prev = _undoStack.removeLast();
    _applySnapshot(prev);
  }

  void _redo() {
    if (!_canRedo) return;
    _undoStack.add(_EditorSnapshot(_titleController.text, _cloneBlocks(_blocks)));
    final next = _redoStack.removeLast();
    _applySnapshot(next);
  }

  InlineRichTextController _ensureControllerFor(NoteBlock block) {
    return _blockControllers.putIfAbsent(
      block.id,
      () => InlineRichTextController(text: block.text),
    );
  }

  FocusNode _ensureFocusFor(NoteBlock block) {
    return _focusNodes.putIfAbsent(block.id, () {
      final node = FocusNode();
      node.addListener(() {
        if (node.hasFocus && _activeBlockId != block.id) {
          setState(() => _activeBlockId = block.id);
        }
      });
      return node;
    });
  }

  NoteBlock? get _activeBlock {
    if (_activeBlockId == null) return null;
    final idx = _blocks.indexWhere((b) => b.id == _activeBlockId);
    return idx == -1 ? null : _blocks[idx];
  }

  int get _activeIndex {
    if (_activeBlockId == null) return _blocks.length - 1;
    final idx = _blocks.indexWhere((b) => b.id == _activeBlockId);
    return idx == -1 ? _blocks.length - 1 : idx;
  }

  void _commitChanges() {
    if (!widget.note.canWrite) return;
    final doc = NoteDocument(blocks: _blocks);
    widget.controller.updateActiveNoteDebounced(
      note: widget.note,
      title: _titleController.text,
      document: doc,
    );
  }

  void _updateBlock(String id, NoteBlock Function(NoteBlock) transform, {bool recordUndo = true}) {
    final idx = _blocks.indexWhere((b) => b.id == id);
    if (idx == -1) return;
    if (recordUndo) _recordUndoSnapshot();
    setState(() {
      _blocks[idx] = transform(_blocks[idx]);
    });
    _commitChanges();
  }

  void _insertBlockAfter(int index, NoteBlock newBlock, {bool focus = true}) {
    _recordUndoSnapshot();
    setState(() {
      _blocks.insert(index + 1, newBlock);
      _ensureControllerFor(newBlock);
      _ensureFocusFor(newBlock);
      _activeBlockId = newBlock.id;
    });
    _commitChanges();
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusNodes[newBlock.id]?.requestFocus();
      });
    }
  }

  void _removeBlockAt(int index) {
    _recordUndoSnapshot();
    if (_blocks.length <= 1) {
      final only = _blocks.first;
      _blockControllers[only.id]?.clear();
      _updateBlock(
        only.id,
        (b) => b.copyWith(type: BlockType.paragraph, text: '', indent: 0),
        recordUndo: false,
      );
      return;
    }
    final removed = _blocks[index];
    final prevIdx = (index - 1).clamp(0, _blocks.length - 2);
    setState(() {
      _blocks.removeAt(index);
      _blockControllers.remove(removed.id)?.dispose();
      _focusNodes.remove(removed.id)?.dispose();
      _activeBlockId = _blocks[prevIdx].id;
    });
    _commitChanges();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNodes[_activeBlockId]?.requestFocus();
    });
  }

  void _reorderBlocks(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _blocks.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= _blocks.length || oldIndex == newIndex) return;
    _recordUndoSnapshot();
    setState(() {
      final item = _blocks.removeAt(oldIndex);
      _blocks.insert(newIndex, item);
    });
    _commitChanges();
  }

  void _onBlockTextChanged(int index, String value) {
    final block = _blocks[index];

    if (value.contains('\n')) {
      final parts = value.split('\n');
      final currentText = parts.first;
      final restText = parts.sublist(1).join('\n');

      final ctrl = _ensureControllerFor(block);
      ctrl.value = TextEditingValue(
        text: currentText,
        selection: TextSelection.collapsed(offset: currentText.length),
      );
      _recordUndoSnapshot();
      _blocks[index] = block.copyWith(text: currentText);

      if (currentText.isEmpty &&
          (block.type == BlockType.bullet ||
              block.type == BlockType.numbered ||
              block.type == BlockType.todo)) {
        if (block.indent > 0) {
          _updateBlock(block.id, (b) => b.copyWith(indent: b.indent - 1), recordUndo: false);
        } else {
          _updateBlock(block.id, (b) => b.copyWith(type: BlockType.paragraph), recordUndo: false);
        }
        return;
      }

      final nextType = (block.type == BlockType.bullet ||
              block.type == BlockType.numbered ||
              block.type == BlockType.todo)
          ? block.type
          : BlockType.paragraph;
      final nextIndent = (nextType == block.type) ? block.indent : 0;

      _insertBlockAfter(
        index,
        NoteBlock.create(type: nextType, text: restText, indent: nextIndent),
      );
      return;
    }

    if (block.type == BlockType.paragraph) {
      BlockType? shortcutType;
      String remainder = value;
      if (value.startsWith('# ')) {
        shortcutType = BlockType.heading1;
        remainder = value.substring(2);
      } else if (value.startsWith('## ')) {
        shortcutType = BlockType.heading2;
        remainder = value.substring(3);
      } else if (value.startsWith('### ')) {
        shortcutType = BlockType.heading3;
        remainder = value.substring(4);
      } else if (value.startsWith('- ') || value.startsWith('* ')) {
        shortcutType = BlockType.bullet;
        remainder = value.substring(2);
      } else if (value.startsWith('1. ')) {
        shortcutType = BlockType.numbered;
        remainder = value.substring(3);
      } else if (value.startsWith('[] ') || value.startsWith('[ ] ')) {
        shortcutType = BlockType.todo;
        remainder = value.startsWith('[] ') ? value.substring(3) : value.substring(4);
      } else if (value.startsWith('> ')) {
        shortcutType = BlockType.quote;
        remainder = value.substring(2);
      }

      if (shortcutType != null) {
        final ctrl = _ensureControllerFor(block);
        ctrl.value = TextEditingValue(
          text: remainder,
          selection: TextSelection.collapsed(offset: remainder.length),
        );
        _updateBlock(block.id, (b) => b.copyWith(type: shortcutType, text: remainder));
        return;
      }
    }

    _recordUndoSnapshot(coalesceTyping: true);
    _blocks[index] = block.copyWith(text: value);
    _commitChanges();
  }

  void _sortCompletedTodosToBottom() {
    final todos = _blocks.where((b) => b.type == BlockType.todo).toList();
    if (todos.isEmpty) return;
    _recordUndoSnapshot();
    final unchecked = todos.where((b) => !b.checked).toList();
    final checked = todos.where((b) => b.checked).toList();
    final reorderedTodos = [...unchecked, ...checked];
    var todoCursor = 0;
    setState(() {
      _blocks = _blocks.map((b) {
        if (b.type == BlockType.todo) {
          return reorderedTodos[todoCursor++];
        }
        return b;
      }).toList();
    });
    _commitChanges();
  }

  void _clearCompletedTodos() {
    _recordUndoSnapshot();
    setState(() {
      _blocks.removeWhere((b) => b.type == BlockType.todo && b.checked);
      if (_blocks.isEmpty) {
        _blocks = [NoteBlock.create()];
      }
    });
    _commitChanges();
  }

  Future<void> _pickAndInsertImage({ImageSource? source}) async {
    if (!widget.note.canWrite) return;
    ImageSource? chosen = source;
    if (chosen == null && (Platform.isAndroid || Platform.isIOS)) {
      chosen = await showModalBottomSheet<ImageSource>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Kamera (Foto / Dokument scannen)'),
                subtitle: const Text('Mit automatischer On-Device-Texterkennung (OCR)'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Aus Galerie wählen'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      );
      if (chosen == null) return;
    }
    chosen ??= ImageSource.gallery;

    try {
      final picked = await _imagePicker.pickImage(source: chosen, imageQuality: 90);
      if (picked == null) return;
      final file = File(picked.path);
      String? mediaId;
      if (widget.controller.isAuthenticated) {
        try {
          mediaId = await widget.controller.uploadImageForNote(file, widget.note.id);
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Offline gespeichert (Upload später): $e')),
            );
          }
        }
      }

      String? ocrText;
      if (chosen == ImageSource.camera && OcrService.isSupported) {
        final ocrRes = await OcrService.recognizeTextFromFile(file.path);
        ocrText = ocrRes.text;
      }

      _insertBlockAfter(
        _activeIndex,
        NoteBlock.create(
          type: BlockType.image,
          mediaId: mediaId,
          localImagePath: file.path,
          ocrText: ocrText,
        ),
        focus: false,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bild konnte nicht geladen werden: $e')),
        );
      }
    }
  }

  Future<void> _runOcrOnImageBlock(NoteBlock block) async {
    if (_ocrRunningIds.contains(block.id)) return;
    setState(() => _ocrRunningIds.add(block.id));
    try {
      String? path = block.localImagePath;
      if ((path == null || !File(path).existsSync()) && block.mediaId != null) {
        final downloaded = await widget.controller.sync.downloadMediaToFile(block.mediaId!);
        path = downloaded?.path;
      }
      if (path == null || !File(path).existsSync()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Bild lokal nicht verfügbar für OCR.')),
          );
        }
        return;
      }
      final result = await OcrService.recognizeTextFromFile(path);
      if (!mounted) return;
      if (result.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.error!)),
        );
        return;
      }
      if (result.text == null || result.text!.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kein Text im Bild erkannt.')),
        );
        return;
      }
      _updateBlock(block.id, (b) => b.copyWith(ocrText: result.text));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Text per On-Device OCR erkannt & für Suche gespeichert.')),
      );
    } finally {
      if (mounted) {
        setState(() => _ocrRunningIds.remove(block.id));
      }
    }
  }

  Future<void> _pickAndInsertPdf() async {
    if (!widget.note.canWrite) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      if (picked.path == null) return;
      final file = File(picked.path!);
      final sizeBytes = await file.length();

      String? mediaId;
      if (widget.controller.isAuthenticated) {
        try {
          mediaId = await widget.controller.uploadImageForNote(file, widget.note.id);
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('PDF offline gespeichert (Upload später): $e')),
            );
          }
        }
      }

      _insertBlockAfter(
        _activeIndex,
        NoteBlock.create(
          type: BlockType.pdf,
          fileName: picked.name,
          fileSizeBytes: sizeBytes,
          mediaId: mediaId,
          localImagePath: file.path,
        ),
        focus: false,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF konnte nicht angehängt werden: $e')),
        );
      }
    }
  }

  Future<void> _openVoiceCapture() async {
    if (!widget.note.canWrite) return;
    final spoken = await showVoiceCaptureSheet(context);
    if (spoken == null || spoken.trim().isEmpty || !mounted) return;
    final active = _activeBlock;
    if (active != null &&
        active.type == BlockType.paragraph &&
        active.text.trim().isEmpty) {
      final ctrl = _ensureControllerFor(active);
      ctrl.value = TextEditingValue(
        text: spoken.trim(),
        selection: TextSelection.collapsed(offset: spoken.trim().length),
      );
      _updateBlock(active.id, (b) => b.copyWith(text: spoken.trim()));
    } else {
      _insertBlockAfter(_activeIndex, NoteBlock.create(text: spoken.trim()));
    }
  }

  Future<void> _showInsertLinkDialog({NoteBlock? existing}) async {
    if (!widget.note.canWrite) return;
    final labelCtrl = TextEditingController(text: existing?.text ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? 'https://');

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Link einfügen' : 'Link bearbeiten'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(
                labelText: 'Titel (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlCtrl,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'URL',
                hintText: 'https://example.com',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Speichern')),
        ],
      ),
    );

    if (result == true && urlCtrl.text.trim().isNotEmpty) {
      var rawUrl = urlCtrl.text.trim();
      if (!rawUrl.startsWith('http://') && !rawUrl.startsWith('https://')) {
        rawUrl = 'https://$rawUrl';
      }
      final label = labelCtrl.text.trim().isEmpty ? rawUrl : labelCtrl.text.trim();
      if (existing != null) {
        _updateBlock(existing.id, (b) => b.copyWith(text: label, url: rawUrl));
        _fetchLinkPreviewForBlock(existing.id, rawUrl, autoFillLabel: labelCtrl.text.trim().isEmpty);
      } else {
        final newBlock = NoteBlock.create(type: BlockType.link, text: label, url: rawUrl);
        _insertBlockAfter(_activeIndex, newBlock, focus: false);
        _fetchLinkPreviewForBlock(newBlock.id, rawUrl, autoFillLabel: labelCtrl.text.trim().isEmpty);
      }
    }
    labelCtrl.dispose();
    urlCtrl.dispose();
  }

  Future<void> _fetchLinkPreviewForBlock(
    String blockId,
    String url, {
    bool autoFillLabel = false,
  }) async {
    final data = await LinkPreviewService.fetch(url);
    if (!mounted || data == null) return;
    _updateBlock(
      blockId,
      (b) => b.copyWith(
        text: (autoFillLabel && data.title != null && data.title!.isNotEmpty)
            ? data.title
            : b.text,
        previewTitle: data.title,
        previewDescription: data.description,
        previewImageUrl: data.imageUrl,
      ),
      recordUndo: false,
    );
  }

  Future<void> _showAddTagDialog() async {
    if (!widget.note.canWrite) return;
    final ctrl = TextEditingController();
    final added = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tag hinzufügen'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'z. B. rezepte, urlaub',
            prefixText: '#',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Hinzufügen'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (added != null) {
      final clean = added.trim().replaceAll('#', '').toLowerCase();
      if (clean.isNotEmpty && !widget.note.tags.contains(clean)) {
        widget.controller.updateActiveNoteDebounced(
          note: widget.note,
          tags: [...widget.note.tags, clean],
        );
      }
    }
  }

  int _headingLevel(BlockType type) {
    return switch (type) {
      BlockType.heading1 => 1,
      BlockType.heading2 => 2,
      BlockType.heading3 => 3,
      _ => 0,
    };
  }

  /// Returns the set of block indices hidden under collapsed headings,
  /// and a map of collapsed heading index -> count of hidden blocks.
  ({Set<int> hidden, Map<int, int> hiddenCounts}) _computeCollapsedState() {
    final hidden = <int>{};
    final counts = <int, int>{};
    int? activeCollapseLevel;
    int? activeCollapseHeadingIdx;

    for (var i = 0; i < _blocks.length; i++) {
      final level = _headingLevel(_blocks[i].type);
      if (activeCollapseLevel != null) {
        if (level > 0 && level <= activeCollapseLevel) {
          activeCollapseLevel = null;
          activeCollapseHeadingIdx = null;
        } else {
          hidden.add(i);
          counts[activeCollapseHeadingIdx!] = (counts[activeCollapseHeadingIdx] ?? 0) + 1;
          continue;
        }
      }
      if (level > 0 && _blocks[i].collapsed) {
        activeCollapseLevel = level;
        activeCollapseHeadingIdx = i;
        counts[i] = 0;
      }
    }
    return (hidden: hidden, hiddenCounts: counts);
  }

  void _applyInlineOrBlockFormat({
    required String marker,
    required NoteBlock Function(NoteBlock) blockFallbackToggle,
  }) {
    final active = _activeBlock;
    if (active == null) return;
    final ctrl = _blockControllers[active.id];
    if (ctrl != null &&
        ctrl.selection.isValid &&
        !ctrl.selection.isCollapsed &&
        ctrl.selection.start >= 0 &&
        ctrl.selection.end <= ctrl.text.length) {
      final start = ctrl.selection.start;
      final end = ctrl.selection.end;
      final text = ctrl.text;
      final selected = text.substring(start, end);
      String nextText;
      TextSelection nextSelection;

      if (selected.startsWith(marker) &&
          selected.endsWith(marker) &&
          selected.length > marker.length * 2) {
        final unwrapped = selected.substring(marker.length, selected.length - marker.length);
        nextText = text.replaceRange(start, end, unwrapped);
        nextSelection = TextSelection(baseOffset: start, extentOffset: start + unwrapped.length);
      } else {
        final wrapped = '$marker$selected$marker';
        nextText = text.replaceRange(start, end, wrapped);
        nextSelection = TextSelection(baseOffset: start, extentOffset: start + wrapped.length);
      }

      ctrl.value = TextEditingValue(text: nextText, selection: nextSelection);
      _updateBlock(active.id, (b) => b.copyWith(text: nextText));
      return;
    }

    _updateBlock(active.id, blockFallbackToggle);
  }

  Future<void> _showInsertNoteLinkDialog() async {
    if (!widget.note.canWrite) return;
    final allNotes = await widget.controller.getAllActiveNotes();
    final candidates = allNotes.where((n) => n.id != widget.note.id).toList();
    if (!mounted) return;

    var query = '';
    final picked = await showDialog<NoteModel>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final filtered = query.trim().isEmpty
              ? candidates
              : candidates.where((n) {
                  final q = query.trim().toLowerCase();
                  return n.title.toLowerCase().contains(q) ||
                      n.plainText.toLowerCase().contains(q);
                }).toList();
          return AlertDialog(
            title: const Text('Notiz verknüpfen'),
            content: SizedBox(
              width: 360,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Notiz suchen…',
                      prefixIcon: Icon(Icons.search, size: 18),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setDialogState(() => query = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('Keine weiteren Notizen gefunden'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final n = filtered[i];
                              return ListTile(
                                dense: true,
                                leading: const Icon(Icons.description_outlined, size: 18),
                                title: Text(
                                  n.title.isEmpty ? 'Unbenannte Notiz' : n.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () => Navigator.pop(ctx, n),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Abbrechen')),
            ],
          );
        },
      ),
    );

    if (picked != null) {
      _insertBlockAfter(
        _activeIndex,
        NoteBlock.create(
          type: BlockType.noteLink,
          text: picked.title.isEmpty ? 'Unbenannte Notiz' : picked.title,
          linkedNoteId: picked.id,
        ),
        focus: false,
      );
    }
  }

  int _computeNumberedIndex(int index) {
    final current = _blocks[index];
    var count = 1;
    for (var i = index - 1; i >= 0; i--) {
      final prev = _blocks[i];
      if (prev.type == BlockType.numbered && prev.indent == current.indent) {
        count++;
      } else if (prev.type == BlockType.numbered && prev.indent > current.indent) {
        continue;
      } else {
        break;
      }
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final readOnly = !widget.note.canWrite || widget.note.isTrashed;
    final hasTodos = _blocks.any((b) => b.type == BlockType.todo);
    final collapseState = _computeCollapsedState();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): _redo,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): _redo,
      },
      child: Column(
        children: [
          // Main Scrollable Editor Canvas (Title + Compact Overflow Menu + Drag&Drop Blocks)
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Title + compact 3-dot overflow menu on the exact same row
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _titleController,
                                    readOnly: readOnly,
                                    style: theme.textTheme.headlineSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: scheme.onSurface,
                                    ),
                                    decoration: const InputDecoration(
                                      hintText: 'Titel',
                                      isCollapsed: true,
                                    ),
                                    onChanged: (_) {
                                      _recordUndoSnapshot(coalesceTyping: true);
                                      _commitChanges();
                                    },
                                  ),
                                ),
                                if (widget.note.isPinned)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 2),
                                    child: Icon(Icons.push_pin, size: 16, color: scheme.primary),
                                  ),
                                if (widget.note.isTrashed)
                                  TextButton.icon(
                                    onPressed: () => widget.controller.restoreNote(widget.note),
                                    icon: const Icon(Icons.restore_from_trash, size: 18),
                                    label: const Text('Wiederherstellen'),
                                  )
                                else
                                  PopupMenuButton<String>(
                                    tooltip: 'Notiz-Aktionen',
                                    icon: const Icon(Icons.more_vert, size: 22),
                                    onSelected: (action) {
                                      switch (action) {
                                        case 'pin':
                                          widget.controller.togglePin(widget.note);
                                        case 'move':
                                          showMoveToFolderSheet(
                                            context: context,
                                            controller: widget.controller,
                                            note: widget.note,
                                          );
                                        case 'share':
                                          widget.onShare?.call();
                                        case 'export':
                                          showExportNoteSheet(context, widget.note);
                                        case 'todo_sort':
                                          _sortCompletedTodosToBottom();
                                        case 'todo_clear':
                                          _clearCompletedTodos();
                                        case 'delete':
                                          widget.onDelete?.call();
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      if (!readOnly)
                                        PopupMenuItem(
                                          value: 'pin',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(
                                              widget.note.isPinned
                                                  ? Icons.push_pin
                                                  : Icons.push_pin_outlined,
                                              size: 20,
                                            ),
                                            title: Text(
                                              widget.note.isPinned ? 'Lösen' : 'Anpinnen',
                                            ),
                                          ),
                                        ),
                                      if (!readOnly)
                                        const PopupMenuItem(
                                          value: 'move',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(Icons.drive_file_move_outlined, size: 20),
                                            title: Text('In Ordner verschieben'),
                                          ),
                                        ),
                                      if (widget.onShare != null &&
                                          widget.note.permission == 'owner')
                                        const PopupMenuItem(
                                          value: 'share',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(Icons.person_add_alt_1_outlined, size: 20),
                                            title: Text('Mit Konto teilen'),
                                          ),
                                        ),
                                      const PopupMenuItem(
                                        value: 'export',
                                        child: ListTile(
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          leading: Icon(Icons.ios_share_outlined, size: 20),
                                          title: Text('Exportieren (TXT / MD / PDF)'),
                                        ),
                                      ),
                                      if (hasTodos && !readOnly) ...[
                                        const PopupMenuDivider(),
                                        const PopupMenuItem(
                                          value: 'todo_sort',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(Icons.sort, size: 20),
                                            title: Text('Erledigte nach unten'),
                                          ),
                                        ),
                                        const PopupMenuItem(
                                          value: 'todo_clear',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(Icons.checklist_rounded, size: 20),
                                            title: Text('Erledigte entfernen'),
                                          ),
                                        ),
                                      ],
                                      if (widget.onDelete != null && !readOnly) ...[
                                        const PopupMenuDivider(),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            leading: Icon(
                                              Icons.delete_outline,
                                              size: 20,
                                              color: scheme.error,
                                            ),
                                            title: Text(
                                              'In Papierkorb',
                                              style: TextStyle(color: scheme.error),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                              ],
                            ),

                            // Shared badge & tags row
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (widget.note.isSharedWithMe)
                                  Chip(
                                    avatar: const Icon(Icons.people_outline, size: 14),
                                    label: Text(
                                      widget.note.canWrite ? 'Geteilt (Bearbeiten)' : 'Geteilt (Lesen)',
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                for (final tag in widget.note.tags)
                                  InputChip(
                                    label: Text('#$tag', style: const TextStyle(fontSize: 12)),
                                    visualDensity: VisualDensity.compact,
                                    onDeleted: readOnly
                                        ? null
                                        : () {
                                            final next = List<String>.from(widget.note.tags)
                                              ..remove(tag);
                                            widget.controller.updateActiveNoteDebounced(
                                              note: widget.note,
                                              tags: next,
                                            );
                                          },
                                  ),
                                if (!readOnly)
                                  ActionChip(
                                    avatar: const Icon(Icons.tag, size: 14),
                                    label: const Text('Tag', style: TextStyle(fontSize: 12)),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _showAddTagDialog,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Reorderable Block List (Drag & Drop for ToDos and all blocks!)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      sliver: SliverReorderableList(
                        itemCount: _blocks.length,
                        onReorder: readOnly ? (_, __) {} : _reorderBlocks,
                        itemBuilder: (context, index) {
                          final block = _blocks[index];
                          if (collapseState.hidden.contains(index)) {
                            return SizedBox.shrink(key: ValueKey(block.id));
                          }
                          final hiddenCount = collapseState.hiddenCounts[index];
                          return Material(
                            key: ValueKey(block.id),
                            color: Colors.transparent,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!readOnly)
                                  ReorderableDragStartListener(
                                    index: index,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 6, right: 2),
                                      child: Icon(
                                        Icons.drag_indicator,
                                        size: 16,
                                        color: scheme.onSurface.withValues(alpha: 0.25),
                                      ),
                                    ),
                                  ),
                                Expanded(
                                  child: _buildBlockWidget(
                                    index,
                                    readOnly,
                                    collapsedHiddenCount: hiddenCount,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),

                    if (!readOnly)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                        sliver: SliverToBoxAdapter(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () =>
                                  _insertBlockAfter(_blocks.length - 1, NoteBlock.create()),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Absatz hinzufügen'),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Formatting & Action Toolbar (with Undo / Redo)
          if (!readOnly) _buildFormattingToolbar(scheme),
        ],
      ),
    );
  }

  Widget _buildBlockWidget(int index, bool readOnly, {int? collapsedHiddenCount}) {
    final block = _blocks[index];
    final isActive = block.id == _activeBlockId;
    final scheme = Theme.of(context).colorScheme;

    switch (block.type) {
      case BlockType.divider:
        return GestureDetector(
          onTap: () => setState(() => _activeBlockId = block.id),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: isActive
                ? BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(6),
                  )
                : null,
            child: Row(
              children: [
                const Expanded(child: Divider(thickness: 1.2)),
                if (isActive && !readOnly)
                  IconButton(
                    icon: const Icon(Icons.close, size: 16),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _removeBlockAt(index),
                  ),
              ],
            ),
          ),
        );

      case BlockType.image:
        return _buildImageBlock(index, block, readOnly);

      case BlockType.pdf:
        return _buildPdfBlock(index, block, readOnly);

      case BlockType.table:
        return _buildTableBlock(index, block, readOnly);

      case BlockType.link:
        return _buildLinkBlock(index, block, readOnly);

      case BlockType.noteLink:
        return _buildNoteLinkBlock(index, block, readOnly);

      default:
        return _buildTextBlock(index, block, readOnly, collapsedHiddenCount: collapsedHiddenCount);
    }
  }

  Widget _buildNoteLinkBlock(int index, NoteBlock block, bool readOnly) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      elevation: 0,
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(Icons.description_outlined, color: scheme.primary, size: 20),
        title: Text(
          block.text.isEmpty ? 'Verknüpfte Notiz' : block.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
        ),
        subtitle: const Text('Verknüpfte Notiz öffnen', style: TextStyle(fontSize: 11.5)),
        trailing: readOnly
            ? Icon(Icons.arrow_forward_ios, size: 14, color: scheme.primary)
            : IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _removeBlockAt(index),
              ),
        onTap: () {
          final id = block.linkedNoteId;
          if (id != null && id.isNotEmpty) {
            widget.controller.openNoteById(id);
          }
        },
      ),
    );
  }

  Widget _buildTextBlock(
    int index,
    NoteBlock block,
    bool readOnly, {
    int? collapsedHiddenCount,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ctrl = _ensureControllerFor(block);
    final focusNode = _ensureFocusFor(block);

    double fontSize = 15.5;
    FontWeight weight = block.bold ? FontWeight.w700 : FontWeight.w400;
    if (block.type == BlockType.heading1) {
      fontSize = 24;
      weight = FontWeight.w700;
    } else if (block.type == BlockType.heading2) {
      fontSize = 20;
      weight = FontWeight.w600;
    } else if (block.type == BlockType.heading3) {
      fontSize = 17;
      weight = FontWeight.w600;
    }

    final decorations = <TextDecoration>[];
    if (block.underline) decorations.add(TextDecoration.underline);
    if (block.strikethrough || (block.type == BlockType.todo && block.checked)) {
      decorations.add(TextDecoration.lineThrough);
    }

    final textStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: weight,
      fontStyle: block.italic || block.type == BlockType.quote ? FontStyle.italic : FontStyle.normal,
      fontFamily: block.code ? 'monospace' : null,
      decoration: decorations.isEmpty ? TextDecoration.none : TextDecoration.combine(decorations),
      backgroundColor: block.highlight
          ? scheme.primary.withValues(alpha: 0.25)
          : (block.code ? scheme.surfaceContainerHigh : null),
      color: (block.type == BlockType.todo && block.checked)
          ? scheme.onSurface.withValues(alpha: 0.45)
          : scheme.onSurface,
      height: 1.45,
    );

    final indentPx = block.indent * 22.0;

    Widget? leading;
    final isHeading = _headingLevel(block.type) > 0;
    if (isHeading) {
      leading = InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _updateBlock(
          block.id,
          (b) => b.copyWith(collapsed: !b.collapsed),
          recordUndo: false,
        ),
        child: Padding(
          padding: const EdgeInsets.only(right: 4, top: 4),
          child: Icon(
            block.collapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
            size: 20,
            color: scheme.primary,
          ),
        ),
      );
    } else if (block.type == BlockType.bullet) {
      final bullets = ['•', '◦', '▪', '•', '◦', '▪'];
      leading = Padding(
        padding: const EdgeInsets.only(right: 8, top: 3),
        child: Text(
          bullets[block.indent % bullets.length],
          style: TextStyle(fontSize: 18, color: scheme.primary, fontWeight: FontWeight.bold),
        ),
      );
    } else if (block.type == BlockType.numbered) {
      final numIdx = _computeNumberedIndex(index);
      leading = Padding(
        padding: const EdgeInsets.only(right: 8, top: 4),
        child: Text(
          '$numIdx.',
          style: TextStyle(fontSize: 15, color: scheme.primary, fontWeight: FontWeight.w600),
        ),
      );
    } else if (block.type == BlockType.todo) {
      leading = Padding(
        padding: const EdgeInsets.only(right: 6),
        child: SizedBox(
          width: 24,
          height: 24,
          child: Checkbox(
            value: block.checked,
            visualDensity: VisualDensity.compact,
            onChanged: readOnly
                ? null
                : (val) => _updateBlock(block.id, (b) => b.copyWith(checked: val ?? false)),
          ),
        ),
      );
    }

    final field = Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && !readOnly) {
          if (event.logicalKey == LogicalKeyboardKey.tab) {
            final shift = HardwareKeyboard.instance.isShiftPressed;
            _updateBlock(
              block.id,
              (b) => b.copyWith(indent: shift ? b.indent - 1 : b.indent + 1),
            );
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.backspace && ctrl.text.isEmpty) {
            if (block.indent > 0) {
              _updateBlock(block.id, (b) => b.copyWith(indent: b.indent - 1));
              return KeyEventResult.handled;
            }
            if (block.type != BlockType.paragraph) {
              _updateBlock(block.id, (b) => b.copyWith(type: BlockType.paragraph));
              return KeyEventResult.handled;
            }
            if (_blocks.length > 1) {
              _removeBlockAt(index);
              return KeyEventResult.handled;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        controller: ctrl,
        focusNode: focusNode,
        readOnly: readOnly,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        style: textStyle,
        decoration: InputDecoration(
          isCollapsed: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 4),
          hintText: index == 0 && _blocks.length == 1 ? 'Schreibe eine Notiz…' : null,
          hintStyle: TextStyle(color: scheme.onSurface.withValues(alpha: 0.35)),
        ),
        onChanged: (v) => _onBlockTextChanged(index, v),
      ),
    );

    Widget content = Padding(
      padding: EdgeInsets.only(left: indentPx, top: 2, bottom: 2, right: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) leading,
          Expanded(child: field),
          if (isHeading && block.collapsed && (collapsedHiddenCount ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.only(left: 6, top: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _updateBlock(
                  block.id,
                  (b) => b.copyWith(collapsed: false),
                  recordUndo: false,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '+$collapsedHiddenCount',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (block.type == BlockType.quote) {
      content = Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: scheme.primary, width: 3)),
          color: scheme.surfaceContainerLow,
        ),
        child: content,
      );
    }

    return content;
  }

  Widget _buildImageBlock(int index, NoteBlock block, bool readOnly) {
    final scheme = Theme.of(context).colorScheme;
    final captionCtrl = _ensureControllerFor(block);

    Widget imageWidget;
    if (block.localImagePath != null && File(block.localImagePath!).existsSync()) {
      imageWidget = Image.file(File(block.localImagePath!), fit: BoxFit.contain);
    } else if (block.mediaId != null) {
      final future = _mediaFutures.putIfAbsent(
        block.mediaId!,
        () => widget.controller.sync.fetchMediaBytes(block.mediaId!),
      );
      imageWidget = FutureBuilder<Uint8List?>(
        future: future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (snap.data != null) {
            return Image.memory(snap.data!, fit: BoxFit.contain);
          }
          return const SizedBox(
            height: 100,
            child: Center(child: Text('Bild offline nicht verfügbar')),
          );
        },
      );
    } else {
      imageWidget = const SizedBox(
        height: 80,
        child: Center(child: Text('Kein Bild')),
      );
    }

    return GestureDetector(
      onTap: () => setState(() => _activeBlockId = block.id),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _activeBlockId == block.id ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                GestureDetector(
                  onTap: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => Dialog(
                        child: InteractiveViewer(child: imageWidget),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 380),
                      child: Center(child: imageWidget),
                    ),
                  ),
                ),
                if (!readOnly)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (OcrService.isSupported)
                          IconButton.filledTonal(
                            tooltip: 'Text im Bild erkennen (OCR)',
                            icon: _ocrRunningIds.contains(block.id)
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.document_scanner_outlined, size: 18),
                            onPressed: _ocrRunningIds.contains(block.id)
                                ? null
                                : () => _runOcrOnImageBlock(block),
                          ),
                        const SizedBox(width: 4),
                        IconButton.filledTonal(
                          tooltip: 'Bild löschen',
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => _removeBlockAt(index),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: captionCtrl,
              readOnly: readOnly,
              style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.7)),
              decoration: const InputDecoration(
                hintText: 'Bildunterschrift…',
                isCollapsed: true,
              ),
              onChanged: (v) {
                _recordUndoSnapshot(coalesceTyping: true);
                _blocks[index] = block.copyWith(text: v);
                _commitChanges();
              },
            ),
            if (block.ocrText?.trim().isNotEmpty == true) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.document_scanner_outlined, size: 14, color: scheme.primary),
                        const SizedBox(width: 4),
                        Text(
                          'Erkannter Text (durchsuchbar)',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                        const Spacer(),
                        if (!readOnly)
                          TextButton(
                            onPressed: () => _insertBlockAfter(
                              index,
                              NoteBlock.create(text: block.ocrText!.trim()),
                            ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                            ),
                            child: const Text('Als Text einfügen', style: TextStyle(fontSize: 11.5)),
                          ),
                      ],
                    ),
                    Text(
                      block.ocrText!.trim(),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurface.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPdfBlock(int index, NoteBlock block, bool readOnly) {
    final scheme = Theme.of(context).colorScheme;
    final name = block.fileName ?? 'Dokument.pdf';
    final sizeKb = block.fileSizeBytes != null
        ? '${(block.fileSizeBytes! / 1024).toStringAsFixed(0)} KB'
        : 'PDF-Anhang';

    Future<void> openOrSharePdf() async {
      String? filePath = block.localImagePath;
      if ((filePath == null || !File(filePath).existsSync()) && block.mediaId != null) {
        final file = await widget.controller.sync.downloadMediaToFile(
          block.mediaId!,
          extension: 'pdf',
        );
        filePath = file?.path;
      }
      if (filePath != null && File(filePath).existsSync()) {
        await Share.shareXFiles([XFile(filePath, mimeType: 'application/pdf')], subject: name);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF offline nicht verfügbar.')),
        );
      }
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: ListTile(
        leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.redAccent, size: 28),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(sizeKb, style: const TextStyle(fontSize: 12)),
        onTap: openOrSharePdf,
        trailing: readOnly
            ? const Icon(Icons.open_in_new, size: 18)
            : IconButton(
                tooltip: 'PDF entfernen',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => _removeBlockAt(index),
              ),
      ),
    );
  }

  Widget _buildTableBlock(int index, NoteBlock block, bool readOnly) {
    final scheme = Theme.of(context).colorScheme;
    final rows = block.rows.isEmpty
        ? [
            ['Spalte 1', 'Spalte 2'],
            ['', ''],
          ]
        : block.rows;
    final colCount = rows.first.length;

    void updateRows(List<List<String>> nextRows) {
      _updateBlock(block.id, (b) => b.copyWith(rows: nextRows));
    }

    return GestureDetector(
      onTap: () => setState(() => _activeBlockId = block.id),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _activeBlockId == block.id ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultColumnWidth: const FixedColumnWidth(145),
                border: TableBorder.all(color: scheme.outlineVariant),
                children: [
                  for (var r = 0; r < rows.length; r++)
                    TableRow(
                      decoration: r == 0 ? BoxDecoration(color: scheme.surfaceContainerLow) : null,
                      children: [
                        for (var c = 0; c < colCount; c++)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: TextFormField(
                              key: ValueKey('${block.id}_${r}_${c}_${rows.length}_$colCount'),
                              initialValue: c < rows[r].length ? rows[r][c] : '',
                              readOnly: readOnly,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: r == 0 ? FontWeight.w600 : FontWeight.normal,
                                color: scheme.onSurface,
                              ),
                              decoration: const InputDecoration(isCollapsed: true),
                              onChanged: (val) {
                                _recordUndoSnapshot(coalesceTyping: true);
                                final copy = rows.map((row) => List<String>.from(row)).toList();
                                while (copy[r].length <= c) {
                                  copy[r].add('');
                                }
                                copy[r][c] = val;
                                _blocks[index] = block.copyWith(rows: copy);
                                _commitChanges();
                              },
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            if (!readOnly) ...[
              const SizedBox(height: 4),
              // Compact single-row icon bar for portrait phones
              Row(
                children: [
                  _tableIconBtn(
                    tooltip: 'Zeile hinzufügen',
                    icon: Icons.table_rows_outlined,
                    badge: '+',
                    onPressed: () {
                      final copy = rows.map((r) => List<String>.from(r)).toList();
                      copy.add(List.filled(colCount, ''));
                      updateRows(copy);
                    },
                  ),
                  _tableIconBtn(
                    tooltip: 'Zeile entfernen',
                    icon: Icons.table_rows_outlined,
                    badge: '−',
                    onPressed: rows.length > 1
                        ? () {
                            final copy = rows.map((r) => List<String>.from(r)).toList()
                              ..removeLast();
                            updateRows(copy);
                          }
                        : null,
                  ),
                  const SizedBox(width: 6),
                  _tableIconBtn(
                    tooltip: 'Spalte hinzufügen',
                    icon: Icons.view_column_outlined,
                    badge: '+',
                    onPressed: () {
                      final copy = rows.map((r) => [...r, '']).toList();
                      updateRows(copy);
                    },
                  ),
                  _tableIconBtn(
                    tooltip: 'Spalte entfernen',
                    icon: Icons.view_column_outlined,
                    badge: '−',
                    onPressed: colCount > 1
                        ? () {
                            final copy = rows
                                .map((r) => List<String>.from(r)..removeLast())
                                .toList();
                            updateRows(copy);
                          }
                        : null,
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Tabelle löschen',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.delete_outline, size: 18, color: scheme.error),
                    onPressed: () => _removeBlockAt(index),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tableIconBtn({
    required String tooltip,
    required IconData icon,
    required String badge,
    VoidCallback? onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final fg = enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.3);

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              Text(
                badge,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: enabled ? scheme.primary : fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLinkBlock(int index, NoteBlock block, bool readOnly) {
    final scheme = Theme.of(context).colorScheme;
    final url = block.url ?? '';
    final host = Uri.tryParse(url)?.host ?? url;
    final hasPreviewContent =
        (block.previewDescription?.isNotEmpty == true) ||
        (block.previewImageUrl?.isNotEmpty == true) ||
        (block.previewTitle?.isNotEmpty == true && block.previewTitle != block.text);

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final uri = Uri.tryParse(url);
          if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: [
                  Icon(Icons.link_rounded, color: scheme.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          block.text.isEmpty ? (block.previewTitle ?? url) : block.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Link-Optionen',
                    icon: const Icon(Icons.more_vert, size: 19),
                    onSelected: (action) {
                      if (action == 'toggle_preview') {
                        _updateBlock(
                          block.id,
                          (b) => b.copyWith(showPreview: !b.showPreview),
                          recordUndo: false,
                        );
                      } else if (action == 'reload_preview') {
                        _fetchLinkPreviewForBlock(block.id, url);
                      } else if (action == 'edit') {
                        _showInsertLinkDialog(existing: block);
                      } else if (action == 'delete') {
                        _removeBlockAt(index);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'toggle_preview',
                        child: Text(
                          block.showPreview ? 'Vorschau ausblenden' : 'Vorschau einblenden',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'reload_preview',
                        child: Text('Vorschau aktualisieren'),
                      ),
                      if (!readOnly) ...[
                        const PopupMenuItem(value: 'edit', child: Text('Link bearbeiten')),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('Löschen', style: TextStyle(color: scheme.error)),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (block.showPreview && hasPreviewContent)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLowest,
                  border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (block.previewImageUrl != null && block.previewImageUrl!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.network(
                            block.previewImageUrl!,
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (block.previewTitle != null &&
                              block.previewTitle!.isNotEmpty &&
                              block.previewTitle != block.text)
                            Text(
                              block.previewTitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                          if (block.previewDescription != null &&
                              block.previewDescription!.isNotEmpty)
                            Text(
                              block.previewDescription!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurface.withValues(alpha: 0.7),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFormattingToolbar(ColorScheme scheme) {
    final active = _activeBlock;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            _toolBtn(
              icon: Icons.undo_rounded,
              tooltip: 'Rückgängig',
              onPressed: _canUndo ? _undo : null,
            ),
            _toolBtn(
              icon: Icons.redo_rounded,
              tooltip: 'Wiederholen',
              onPressed: _canRedo ? _redo : null,
            ),
            const VerticalDivider(indent: 10, endIndent: 10),
            _toolBtn(
              icon: Icons.title,
              tooltip: 'Überschrift',
              selected: active?.type == BlockType.heading1 ||
                  active?.type == BlockType.heading2 ||
                  active?.type == BlockType.heading3,
              onPressed: () {
                if (active == null) return;
                final next = switch (active.type) {
                  BlockType.heading1 => BlockType.heading2,
                  BlockType.heading2 => BlockType.heading3,
                  BlockType.heading3 => BlockType.paragraph,
                  _ => BlockType.heading1,
                };
                _updateBlock(active.id, (b) => b.copyWith(type: next));
              },
            ),
            _toolBtn(
              icon: Icons.format_bold,
              tooltip: 'Fett (Markierung oder Absatz)',
              selected: active?.bold == true,
              onPressed: () => _applyInlineOrBlockFormat(
                marker: '**',
                blockFallbackToggle: (b) => b.copyWith(bold: !b.bold),
              ),
            ),
            _toolBtn(
              icon: Icons.format_italic,
              tooltip: 'Kursiv (Markierung oder Absatz)',
              selected: active?.italic == true,
              onPressed: () => _applyInlineOrBlockFormat(
                marker: '*',
                blockFallbackToggle: (b) => b.copyWith(italic: !b.italic),
              ),
            ),
            _toolBtn(
              icon: Icons.format_underline,
              tooltip: 'Unterstrichen (Markierung oder Absatz)',
              selected: active?.underline == true,
              onPressed: () => _applyInlineOrBlockFormat(
                marker: '__',
                blockFallbackToggle: (b) => b.copyWith(underline: !b.underline),
              ),
            ),
            _toolBtn(
              icon: Icons.strikethrough_s,
              tooltip: 'Durchgestrichen (Markierung oder Absatz)',
              selected: active?.strikethrough == true,
              onPressed: () => _applyInlineOrBlockFormat(
                marker: '~~',
                blockFallbackToggle: (b) => b.copyWith(strikethrough: !b.strikethrough),
              ),
            ),
            _toolBtn(
              icon: Icons.highlight,
              tooltip: 'Markieren (Markierung oder Absatz)',
              selected: active?.highlight == true,
              onPressed: () => _applyInlineOrBlockFormat(
                marker: '==',
                blockFallbackToggle: (b) => b.copyWith(highlight: !b.highlight),
              ),
            ),
            _toolBtn(
              icon: Icons.code,
              tooltip: 'Code (Markierung oder Absatz)',
              selected: active?.code == true,
              onPressed: () => _applyInlineOrBlockFormat(
                marker: '`',
                blockFallbackToggle: (b) => b.copyWith(code: !b.code),
              ),
            ),
            const VerticalDivider(indent: 10, endIndent: 10),
            _toolBtn(
              icon: Icons.format_list_bulleted,
              tooltip: 'Aufzählung',
              selected: active?.type == BlockType.bullet,
              onPressed: () => active != null
                  ? _updateBlock(
                      active.id,
                      (b) => b.copyWith(
                        type: b.type == BlockType.bullet ? BlockType.paragraph : BlockType.bullet,
                      ),
                    )
                  : null,
            ),
            _toolBtn(
              icon: Icons.format_list_numbered,
              tooltip: 'Nummerierte Liste',
              selected: active?.type == BlockType.numbered,
              onPressed: () => active != null
                  ? _updateBlock(
                      active.id,
                      (b) => b.copyWith(
                        type:
                            b.type == BlockType.numbered ? BlockType.paragraph : BlockType.numbered,
                      ),
                    )
                  : null,
            ),
            _toolBtn(
              icon: Icons.check_box_outlined,
              tooltip: 'ToDo-Liste',
              selected: active?.type == BlockType.todo,
              onPressed: () => active != null
                  ? _updateBlock(
                      active.id,
                      (b) => b.copyWith(
                        type: b.type == BlockType.todo ? BlockType.paragraph : BlockType.todo,
                      ),
                    )
                  : null,
            ),
            _toolBtn(
              icon: Icons.format_indent_increase,
              tooltip: 'Einrücken (Nested)',
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(indent: b.indent + 1))
                  : null,
            ),
            _toolBtn(
              icon: Icons.format_indent_decrease,
              tooltip: 'Ausrücken',
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(indent: b.indent - 1))
                  : null,
            ),
            const VerticalDivider(indent: 10, endIndent: 10),
            _toolBtn(
              icon: Icons.table_chart_outlined,
              tooltip: 'Tabelle einfügen',
              onPressed: () => _insertBlockAfter(
                _activeIndex,
                NoteBlock.create(type: BlockType.table),
                focus: false,
              ),
            ),
            _toolBtn(
              icon: Icons.image_outlined,
              tooltip: 'Foto / Kamera / Scan',
              onPressed: _pickAndInsertImage,
            ),
            _toolBtn(
              icon: Icons.picture_as_pdf_outlined,
              tooltip: 'PDF anhängen',
              onPressed: _pickAndInsertPdf,
            ),
            _toolBtn(
              icon: Icons.mic_none_rounded,
              tooltip: 'Spracheingabe (On-Device)',
              onPressed: _openVoiceCapture,
            ),
            _toolBtn(
              icon: Icons.link_rounded,
              tooltip: 'Web-Link einfügen',
              onPressed: () => _showInsertLinkDialog(),
            ),
            _toolBtn(
              icon: Icons.article_outlined,
              tooltip: 'Notiz verknüpfen',
              onPressed: _showInsertNoteLinkDialog,
            ),
            _toolBtn(
              icon: Icons.format_quote_outlined,
              tooltip: 'Zitat',
              selected: active?.type == BlockType.quote,
              onPressed: () => active != null
                  ? _updateBlock(
                      active.id,
                      (b) => b.copyWith(
                        type: b.type == BlockType.quote ? BlockType.paragraph : BlockType.quote,
                      ),
                    )
                  : null,
            ),
            _toolBtn(
              icon: Icons.horizontal_rule,
              tooltip: 'Trennlinie',
              onPressed: () => _insertBlockAfter(
                _activeIndex,
                NoteBlock.create(type: BlockType.divider),
                focus: false,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolBtn({
    required IconData icon,
    required String tooltip,
    bool selected = false,
    VoidCallback? onPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      icon: Icon(
        icon,
        size: 20,
        color: !enabled
            ? scheme.onSurface.withValues(alpha: 0.28)
            : (selected ? scheme.primary : scheme.onSurface),
      ),
      style: selected ? IconButton.styleFrom(backgroundColor: scheme.primaryContainer) : null,
      onPressed: onPressed,
    );
  }
}
