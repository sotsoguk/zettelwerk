import 'package:flutter/material.dart';
import '../../models/entities.dart';
import '../../services/note_export_service.dart';

Future<void> showExportNoteSheet(BuildContext context, NoteModel note) async {
  final format = await showModalBottomSheet<ExportFormat>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('Notiz teilen / exportieren', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('Format für das Teilen-Menü wählen'),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Text (.txt)'),
            subtitle: const Text('Schlichter Text für WhatsApp, E-Mail & Co.'),
            onTap: () => Navigator.pop(ctx, ExportFormat.txt),
          ),
          ListTile(
            leading: const Icon(Icons.code_rounded),
            title: const Text('Markdown (.md)'),
            subtitle: const Text('Mit Formatierungen, Listen & Tabellen'),
            onTap: () => Navigator.pop(ctx, ExportFormat.markdown),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('PDF (.pdf)'),
            subtitle: const Text('Sauberes A4-Dokument zum Weitergeben'),
            onTap: () => Navigator.pop(ctx, ExportFormat.pdf),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  if (format == null) return;
  try {
    await NoteExportService.shareNote(note, format);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export fehlgeschlagen: $e')),
      );
    }
  }
}
