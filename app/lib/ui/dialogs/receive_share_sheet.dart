import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../models/entities.dart';
import '../../services/share_receiver_service.dart';
import '../../state/app_controller.dart';

Future<void> showReceiveShareSheet({
  required BuildContext context,
  required AppController controller,
  required SharedPayload payload,
}) async {
  final allNotes = await controller.getAllActiveNotes();
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _ReceiveShareContent(
      controller: controller,
      payload: payload,
      notes: allNotes,
    ),
  );
}

class _ReceiveShareContent extends StatefulWidget {
  final AppController controller;
  final SharedPayload payload;
  final List<NoteModel> notes;

  const _ReceiveShareContent({
    required this.controller,
    required this.payload,
    required this.notes,
  });

  @override
  State<_ReceiveShareContent> createState() => _ReceiveShareContentState();
}

class _ReceiveShareContentState extends State<_ReceiveShareContent> {
  bool _showNoteList = false;
  bool _busy = false;
  String _filter = '';
  final _dateFormat = DateFormat('dd.MM.yy HH:mm');

  Future<void> _handleNewNote() async {
    setState(() => _busy = true);
    try {
      await widget.controller.createNoteFromSharedPayload(widget.payload);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleAppendTo(NoteModel note) async {
    setState(() => _busy = true);
    try {
      await widget.controller.appendSharedPayloadToNote(note, widget.payload);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final previewText = [
      if (widget.payload.subject?.isNotEmpty == true) widget.payload.subject!,
      if (widget.payload.text?.isNotEmpty == true) widget.payload.text!,
    ].join('\n');

    final filteredNotes = _filter.trim().isEmpty
        ? widget.notes
        : widget.notes.where((n) {
            final q = _filter.trim().toLowerCase();
            return n.title.toLowerCase().contains(q) || n.plainText.toLowerCase().contains(q);
          }).toList();

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  Icon(Icons.share_outlined, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _showNoteList ? 'Notiz zum Anfügen wählen' : 'An Zettelwerk senden',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (_showNoteList)
                    TextButton(
                      onPressed: () => setState(() => _showNoteList = false),
                      child: const Text('Zurück'),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Preview of shared item
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  children: [
                    if (widget.payload.imagePath != null &&
                        File(widget.payload.imagePath!).existsSync())
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.file(
                            File(widget.payload.imagePath!),
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        previewText.isEmpty ? 'Geteiltes Bild' : previewText,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            if (_busy)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (!_showNoteList) ...[
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: scheme.primaryContainer,
                  child: Icon(Icons.note_add_outlined, color: scheme.onPrimaryContainer),
                ),
                title: const Text('Neue Notiz erstellen',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Legt eine frische Notiz mit dem geteilten Inhalt an'),
                onTap: _handleNewNote,
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: scheme.surfaceContainerHigh,
                  child: Icon(Icons.playlist_add_rounded, color: scheme.onSurface),
                ),
                title: const Text('An bestehende Notiz anfügen',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${widget.notes.length} Notizen verfügbar'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() => _showNoteList = true),
              ),
              const SizedBox(height: 16),
            ] else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TextField(
                  autofocus: false,
                  decoration: InputDecoration(
                    hintText: 'Notiz filtern…',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    filled: true,
                    fillColor: scheme.surfaceContainerLow,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (v) => setState(() => _filter = v),
                ),
              ),
              const SizedBox(height: 4),
              Flexible(
                child: filteredNotes.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('Keine passenden Notizen')),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: filteredNotes.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final note = filteredNotes[index];
                          return ListTile(
                            leading: Icon(
                              note.isPinned ? Icons.push_pin : Icons.description_outlined,
                              size: 20,
                              color: note.isPinned ? scheme.primary : null,
                            ),
                            title: Text(
                              note.title.isEmpty ? 'Unbenannte Notiz' : note.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              _dateFormat.format(
                                DateTime.fromMillisecondsSinceEpoch(note.updatedAt),
                              ),
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            onTap: () => _handleAppendTo(note),
                          );
                        },
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
