import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/entities.dart';
import '../../models/note_block.dart';
import '../../state/app_controller.dart';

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
  late TextEditingController _titleController;
  late List<NoteBlock> _blocks;
  final Map<String, TextEditingController> _blockControllers = {};
  final Map<String, FocusNode> _focusNodes = {};
  final Map<String, Future<Uint8List?>> _mediaFutures = {};
  String? _activeBlockId;
  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _loadFromNote(widget.note);
  }

  @override
  void didUpdateWidget(covariant BlockEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.id != widget.note.id) {
      _disposeBlockControllers();
      _loadFromNote(widget.note);
    } else if (oldWidget.note.version != widget.note.version &&
        !widget.note.dirty) {
      // Remote sync updated this note
      _disposeBlockControllers();
      _loadFromNote(widget.note);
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

  TextEditingController _ensureControllerFor(NoteBlock block) {
    return _blockControllers.putIfAbsent(
      block.id,
      () => TextEditingController(text: block.text),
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

  void _updateBlock(String id, NoteBlock Function(NoteBlock) transform) {
    final idx = _blocks.indexWhere((b) => b.id == id);
    if (idx == -1) return;
    setState(() {
      _blocks[idx] = transform(_blocks[idx]);
    });
    _commitChanges();
  }

  void _insertBlockAfter(int index, NoteBlock newBlock, {bool focus = true}) {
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
    if (_blocks.length <= 1) {
      final only = _blocks.first;
      _blockControllers[only.id]?.clear();
      _updateBlock(only.id, (b) => b.copyWith(type: BlockType.paragraph, text: '', indent: 0));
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

  void _moveActiveBlock(int delta) {
    final idx = _activeIndex;
    final target = idx + delta;
    if (target < 0 || target >= _blocks.length) return;
    setState(() {
      final item = _blocks.removeAt(idx);
      _blocks.insert(target, item);
    });
    _commitChanges();
  }

  void _onBlockTextChanged(int index, String value) {
    final block = _blocks[index];

    // Handle Enter key inside single-line-style list/todo/heading blocks
    if (value.contains('\n')) {
      final parts = value.split('\n');
      final currentText = parts.first;
      final restText = parts.sublist(1).join('\n');

      final ctrl = _ensureControllerFor(block);
      ctrl.value = TextEditingValue(
        text: currentText,
        selection: TextSelection.collapsed(offset: currentText.length),
      );
      _blocks[index] = block.copyWith(text: currentText);

      // Empty list/todo item + Enter converts back to paragraph
      if (currentText.isEmpty &&
          (block.type == BlockType.bullet ||
              block.type == BlockType.numbered ||
              block.type == BlockType.todo)) {
        if (block.indent > 0) {
          _updateBlock(block.id, (b) => b.copyWith(indent: b.indent - 1));
        } else {
          _updateBlock(block.id, (b) => b.copyWith(type: BlockType.paragraph));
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

    // Smart Markdown shortcuts at start of paragraph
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

    _blocks[index] = block.copyWith(text: value);
    _commitChanges();
  }

  void _sortCompletedTodosToBottom() {
    final todos = _blocks.where((b) => b.type == BlockType.todo).toList();
    if (todos.isEmpty) return;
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
    setState(() {
      _blocks.removeWhere((b) => b.type == BlockType.todo && b.checked);
      if (_blocks.isEmpty) {
        _blocks = [NoteBlock.create()];
      }
    });
    _commitChanges();
  }

  Future<void> _pickAndInsertImage() async {
    if (!widget.note.canWrite) return;
    try {
      final picked = await _imagePicker.pickImage(source: ImageSource.gallery, imageQuality: 90);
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
      _insertBlockAfter(
        _activeIndex,
        NoteBlock.create(
          type: BlockType.image,
          mediaId: mediaId,
          localImagePath: file.path,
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
      } else {
        _insertBlockAfter(
          _activeIndex,
          NoteBlock.create(type: BlockType.link, text: label, url: rawUrl),
          focus: false,
        );
      }
    }
    labelCtrl.dispose();
    urlCtrl.dispose();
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

    return Column(
      children: [
        // Top Note Action Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
          ),
          child: Row(
            children: [
              if (widget.note.isSharedWithMe)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Chip(
                    avatar: const Icon(Icons.people_outline, size: 16),
                    label: Text(widget.note.canWrite ? 'Geteilt (Bearbeiten)' : 'Geteilt (Lesen)'),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              const Spacer(),
              if (hasTodos && !readOnly)
                PopupMenuButton<String>(
                  tooltip: 'Checklisten-Aktionen',
                  icon: const Icon(Icons.checklist_rounded, size: 20),
                  onSelected: (v) {
                    if (v == 'sort') _sortCompletedTodosToBottom();
                    if (v == 'clear') _clearCompletedTodos();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'sort', child: Text('Erledigte nach unten sortieren')),
                    PopupMenuItem(value: 'clear', child: Text('Erledigte Punkte entfernen')),
                  ],
                ),
              if (!readOnly)
                IconButton(
                  tooltip: widget.note.isPinned ? 'Lösen' : 'Anpinnen',
                  icon: Icon(
                    widget.note.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    size: 20,
                    color: widget.note.isPinned ? scheme.primary : null,
                  ),
                  onPressed: () => widget.controller.togglePin(widget.note),
                ),
              if (widget.onShare != null && widget.note.permission == 'owner')
                IconButton(
                  tooltip: 'Notiz teilen',
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 20),
                  onPressed: widget.onShare,
                ),
              if (widget.note.isTrashed)
                TextButton.icon(
                  onPressed: () => widget.controller.restoreNote(widget.note),
                  icon: const Icon(Icons.restore_from_trash, size: 18),
                  label: const Text('Wiederherstellen'),
                )
              else if (widget.onDelete != null && !readOnly)
                IconButton(
                  tooltip: 'In Papierkorb',
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: widget.onDelete,
                ),
            ],
          ),
        ),

        // Main Scrollable Editor Canvas
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  // Title
                  TextField(
                    controller: _titleController,
                    readOnly: readOnly,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Titel',
                      isCollapsed: true,
                      contentPadding: EdgeInsets.only(bottom: 8),
                    ),
                    onChanged: (_) => _commitChanges(),
                  ),

                  // Tags row
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final tag in widget.note.tags)
                        InputChip(
                          label: Text('#$tag', style: const TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                          onDeleted: readOnly
                              ? null
                              : () {
                                  final next = List<String>.from(widget.note.tags)..remove(tag);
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
                  const SizedBox(height: 12),

                  // Blocks
                  for (var i = 0; i < _blocks.length; i++) _buildBlockWidget(i, readOnly),

                  if (!readOnly) ...[
                    const SizedBox(height: 16),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _insertBlockAfter(_blocks.length - 1, NoteBlock.create()),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Absatz hinzufügen'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),

        // Formatting Toolbar (Apple Notes style)
        if (!readOnly) _buildFormattingToolbar(scheme),
      ],
    );
  }

  Widget _buildBlockWidget(int index, bool readOnly) {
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

      case BlockType.table:
        return _buildTableBlock(index, block, readOnly);

      case BlockType.link:
        return _buildLinkBlock(index, block, readOnly);

      default:
        return _buildTextBlock(index, block, readOnly);
    }
  }

  Widget _buildTextBlock(int index, NoteBlock block, bool readOnly) {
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

    final indentPx = block.indent * 24.0;

    Widget? leading;
    if (block.type == BlockType.bullet) {
      final bullets = ['•', '◦', '▪', '•', '◦', '▪'];
      leading = Padding(
        padding: const EdgeInsets.only(right: 10, top: 3),
        child: Text(
          bullets[block.indent % bullets.length],
          style: TextStyle(fontSize: 18, color: scheme.primary, fontWeight: FontWeight.bold),
        ),
      );
    } else if (block.type == BlockType.numbered) {
      final numIdx = _computeNumberedIndex(index);
      leading = Padding(
        padding: const EdgeInsets.only(right: 10, top: 4),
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
      padding: EdgeInsets.only(left: indentPx, top: 2, bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) leading,
          Expanded(child: field),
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
                    child: IconButton.filledTonal(
                      icon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: () => _removeBlockAt(index),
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
                _blocks[index] = block.copyWith(text: v);
                _commitChanges();
              },
            ),
          ],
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
                defaultColumnWidth: const FixedColumnWidth(150),
                border: TableBorder.all(color: scheme.outlineVariant),
                children: [
                  for (var r = 0; r < rows.length; r++)
                    TableRow(
                      decoration: r == 0
                          ? BoxDecoration(color: scheme.surfaceContainerLow)
                          : null,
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
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  TextButton.icon(
                    onPressed: () {
                      final copy = rows.map((r) => List<String>.from(r)).toList();
                      copy.add(List.filled(colCount, ''));
                      updateRows(copy);
                    },
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Zeile', style: TextStyle(fontSize: 12)),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      final copy = rows.map((r) => [...r, '']).toList();
                      updateRows(copy);
                    },
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Spalte', style: TextStyle(fontSize: 12)),
                  ),
                  if (rows.length > 1)
                    TextButton.icon(
                      onPressed: () {
                        final copy = rows.map((r) => List<String>.from(r)).toList()..removeLast();
                        updateRows(copy);
                      },
                      icon: const Icon(Icons.remove, size: 16),
                      label: const Text('Zeile', style: TextStyle(fontSize: 12)),
                    ),
                  if (colCount > 1)
                    TextButton.icon(
                      onPressed: () {
                        final copy = rows
                            .map((r) => List<String>.from(r)..removeLast())
                            .toList();
                        updateRows(copy);
                      },
                      icon: const Icon(Icons.remove, size: 16),
                      label: const Text('Spalte', style: TextStyle(fontSize: 12)),
                    ),
                  TextButton.icon(
                    onPressed: () => _removeBlockAt(index),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('Tabelle löschen', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLinkBlock(int index, NoteBlock block, bool readOnly) {
    final scheme = Theme.of(context).colorScheme;
    final url = block.url ?? '';

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: ListTile(
        leading: Icon(Icons.link_rounded, color: scheme.primary),
        title: Text(
          block.text.isEmpty ? url : block.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          url,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
        onTap: () async {
          final uri = Uri.tryParse(url);
          if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
        trailing: readOnly
            ? const Icon(Icons.open_in_new, size: 18)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () => _showInsertLinkDialog(existing: block),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () => _removeBlockAt(index),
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
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            _toolBtn(
              icon: Icons.title,
              tooltip: 'Überschrift',
              selected: active?.type == BlockType.heading1 || active?.type == BlockType.heading2,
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
              tooltip: 'Fett',
              selected: active?.bold == true,
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(bold: !b.bold))
                  : null,
            ),
            _toolBtn(
              icon: Icons.format_italic,
              tooltip: 'Kursiv',
              selected: active?.italic == true,
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(italic: !b.italic))
                  : null,
            ),
            _toolBtn(
              icon: Icons.format_underline,
              tooltip: 'Unterstrichen',
              selected: active?.underline == true,
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(underline: !b.underline))
                  : null,
            ),
            _toolBtn(
              icon: Icons.strikethrough_s,
              tooltip: 'Durchgestrichen',
              selected: active?.strikethrough == true,
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(strikethrough: !b.strikethrough))
                  : null,
            ),
            _toolBtn(
              icon: Icons.highlight,
              tooltip: 'Markieren',
              selected: active?.highlight == true,
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(highlight: !b.highlight))
                  : null,
            ),
            _toolBtn(
              icon: Icons.code,
              tooltip: 'Code',
              selected: active?.code == true,
              onPressed: () => active != null
                  ? _updateBlock(active.id, (b) => b.copyWith(code: !b.code))
                  : null,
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
              tooltip: 'Bild einfügen',
              onPressed: _pickAndInsertImage,
            ),
            _toolBtn(
              icon: Icons.link_rounded,
              tooltip: 'Link einfügen',
              onPressed: () => _showInsertLinkDialog(),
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
            const VerticalDivider(indent: 10, endIndent: 10),
            _toolBtn(
              icon: Icons.arrow_upward,
              tooltip: 'Block nach oben',
              onPressed: () => _moveActiveBlock(-1),
            ),
            _toolBtn(
              icon: Icons.arrow_downward,
              tooltip: 'Block nach unten',
              onPressed: () => _moveActiveBlock(1),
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
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 20, color: selected ? scheme.primary : scheme.onSurface),
      style: selected
          ? IconButton.styleFrom(backgroundColor: scheme.primaryContainer)
          : null,
      onPressed: onPressed,
    );
  }
}
