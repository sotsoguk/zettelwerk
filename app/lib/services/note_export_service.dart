import 'dart:io';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import '../models/entities.dart';
import '../models/note_block.dart';

enum ExportFormat { txt, markdown, pdf }

class NoteExportService {
  static String _safeFilename(String title, String ext) {
    final cleaned = title
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß _-]+'), '')
        .replaceAll(RegExp(r'\s+'), '_');
    final base = cleaned.isEmpty ? 'zettelwerk_notiz' : cleaned.substring(0, cleaned.length.clamp(0, 48));
    return '$base.$ext';
  }

  static String toPlainText(NoteModel note) {
    final doc = NoteDocument.fromJsonString(note.contentJson);
    final buf = StringBuffer();
    if (note.title.trim().isNotEmpty) {
      buf.writeln(note.title.trim());
      buf.writeln('=' * note.title.trim().length.clamp(3, 40));
      buf.writeln();
    }
    if (note.tags.isNotEmpty) {
      buf.writeln(note.tags.map((t) => '#$t').join(' '));
      buf.writeln();
    }

    var numberedCounter = 0;
    for (final b in doc.blocks) {
      final pad = '  ' * b.indent;
      if (b.type != BlockType.numbered) numberedCounter = 0;

      switch (b.type) {
        case BlockType.heading1:
        case BlockType.heading2:
        case BlockType.heading3:
          buf.writeln('\n${b.text}');
        case BlockType.bullet:
          buf.writeln('$pad• ${b.text}');
        case BlockType.numbered:
          numberedCounter++;
          buf.writeln('$pad$numberedCounter. ${b.text}');
        case BlockType.todo:
          buf.writeln('$pad[${b.checked ? 'x' : ' '}] ${b.text}');
        case BlockType.quote:
          buf.writeln('> ${b.text}');
        case BlockType.divider:
          buf.writeln('---');
        case BlockType.link:
          final label = b.text.trim();
          final url = b.url ?? '';
          buf.writeln(label.isNotEmpty && label != url ? '$label ($url)' : url);
        case BlockType.noteLink:
          buf.writeln('→ ${b.text.trim()}');
        case BlockType.image:
          buf.writeln('[Bild${b.text.trim().isNotEmpty ? ': ${b.text.trim()}' : ''}]');
          if (b.ocrText?.trim().isNotEmpty == true) {
            buf.writeln(b.ocrText!.trim());
          }
        case BlockType.pdf:
          buf.writeln('[PDF: ${b.fileName ?? 'Dokument.pdf'}]');
        case BlockType.table:
          for (final row in b.rows) {
            buf.writeln(row.join(' | '));
          }
          buf.writeln();
        case BlockType.paragraph:
          buf.writeln('$pad${b.text}');
      }
    }
    return buf.toString().trim();
  }

  static String toMarkdown(NoteModel note) {
    final doc = NoteDocument.fromJsonString(note.contentJson);
    final buf = StringBuffer();
    if (note.title.trim().isNotEmpty) {
      buf.writeln('# ${note.title.trim()}');
      buf.writeln();
    }
    if (note.tags.isNotEmpty) {
      buf.writeln(note.tags.map((t) => '#$t').join(' '));
      buf.writeln();
    }

    var numberedCounter = 0;
    for (final b in doc.blocks) {
      final pad = '  ' * b.indent;
      if (b.type != BlockType.numbered) numberedCounter = 0;

      String styledText(NoteBlock block) {
        var t = block.text;
        if (t.isEmpty) return t;
        if (block.code) t = '`$t`';
        if (block.bold) t = '**$t**';
        if (block.italic) t = '*$t*';
        if (block.strikethrough) t = '~~$t~~';
        return t;
      }

      switch (b.type) {
        case BlockType.heading1:
          buf.writeln('# ${b.text}');
        case BlockType.heading2:
          buf.writeln('## ${b.text}');
        case BlockType.heading3:
          buf.writeln('### ${b.text}');
        case BlockType.bullet:
          buf.writeln('$pad- ${styledText(b)}');
        case BlockType.numbered:
          numberedCounter++;
          buf.writeln('$pad$numberedCounter. ${styledText(b)}');
        case BlockType.todo:
          buf.writeln('$pad- [${b.checked ? 'x' : ' '}] ${styledText(b)}');
        case BlockType.quote:
          buf.writeln('> ${styledText(b)}');
        case BlockType.divider:
          buf.writeln('\n---\n');
        case BlockType.link:
          final label = b.text.trim().isEmpty ? (b.url ?? '') : b.text.trim();
          buf.writeln('[$label](${b.url ?? ''})');
        case BlockType.noteLink:
          buf.writeln('[[${b.text.trim()}]]');
        case BlockType.image:
          buf.writeln('![${b.text.trim()}](image)');
          if (b.ocrText?.trim().isNotEmpty == true) {
            buf.writeln('\n> OCR: ${b.ocrText!.trim()}\n');
          }
        case BlockType.pdf:
          buf.writeln('[PDF: ${b.fileName ?? 'Dokument.pdf'}](attachment.pdf)');
        case BlockType.table:
          if (b.rows.isNotEmpty) {
            final header = b.rows.first;
            buf.writeln('| ${header.join(' | ')} |');
            buf.writeln('| ${header.map((_) => '---').join(' | ')} |');
            for (final row in b.rows.skip(1)) {
              buf.writeln('| ${row.join(' | ')} |');
            }
            buf.writeln();
          }
        case BlockType.paragraph:
          buf.writeln('$pad${styledText(b)}');
      }
    }
    return buf.toString().trim();
  }

  static Future<File> toPdfFile(NoteModel note) async {
    final doc = NoteDocument.fromJsonString(note.contentJson);
    final pdf = pw.Document();
    final dateStr = DateFormat('dd.MM.yyyy HH:mm')
        .format(DateTime.fromMillisecondsSinceEpoch(note.updatedAt));

    final widgets = <pw.Widget>[
      pw.Text(
        note.title.trim().isEmpty ? 'Unbenannte Notiz' : note.title.trim(),
        style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        [
          dateStr,
          if (note.tags.isNotEmpty) note.tags.map((t) => '#$t').join(' '),
        ].join('  •  '),
        style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600),
      ),
      pw.Divider(color: PdfColors.grey300),
      pw.SizedBox(height: 8),
    ];

    var numberedCounter = 0;
    for (final b in doc.blocks) {
      if (b.type != BlockType.numbered) numberedCounter = 0;
      final leftPad = b.indent * 16.0;

      switch (b.type) {
        case BlockType.heading1:
          widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
            child: pw.Text(b.text, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
          ));
        case BlockType.heading2:
          widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8, bottom: 4),
            child: pw.Text(b.text, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
          ));
        case BlockType.heading3:
          widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
            child: pw.Text(b.text, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          ));
        case BlockType.bullet:
          widgets.add(pw.Padding(
            padding: pw.EdgeInsets.only(left: leftPad, bottom: 3),
            child: pw.Text('•  ${b.text}', style: const pw.TextStyle(fontSize: 11.5)),
          ));
        case BlockType.numbered:
          numberedCounter++;
          widgets.add(pw.Padding(
            padding: pw.EdgeInsets.only(left: leftPad, bottom: 3),
            child: pw.Text('$numberedCounter.  ${b.text}', style: const pw.TextStyle(fontSize: 11.5)),
          ));
        case BlockType.todo:
          widgets.add(pw.Padding(
            padding: pw.EdgeInsets.only(left: leftPad, bottom: 3),
            child: pw.Text(
              '[${b.checked ? 'x' : ' '}]  ${b.text}',
              style: pw.TextStyle(
                fontSize: 11.5,
                decoration: b.checked ? pw.TextDecoration.lineThrough : null,
                color: b.checked ? PdfColors.grey600 : PdfColors.black,
              ),
            ),
          ));
        case BlockType.quote:
          widgets.add(pw.Container(
            margin: const pw.EdgeInsets.symmetric(vertical: 4),
            padding: const pw.EdgeInsets.only(left: 8, top: 3, bottom: 3),
            decoration: const pw.BoxDecoration(
              border: pw.Border(left: pw.BorderSide(color: PdfColors.amber, width: 2.5)),
            ),
            child: pw.Text(b.text, style: pw.TextStyle(fontSize: 11, fontStyle: pw.FontStyle.italic)),
          ));
        case BlockType.divider:
          widgets.add(pw.Divider(color: PdfColors.grey400));
        case BlockType.link:
          widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 3),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  b.text.isEmpty ? (b.url ?? '') : b.text,
                  style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold, color: PdfColors.blue700),
                ),
                if (b.url != null)
                  pw.Text(b.url!, style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
              ],
            ),
          ));
        case BlockType.noteLink:
          widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 3),
            child: pw.Text(
              'Verknüpfte Notiz: ${b.text}',
              style: pw.TextStyle(fontSize: 11.5, fontWeight: pw.FontWeight.bold, color: PdfColors.amber800),
            ),
          ));
        case BlockType.image:
          if (b.localImagePath != null && File(b.localImagePath!).existsSync()) {
            try {
              final imgBytes = await File(b.localImagePath!).readAsBytes();
              final memImg = pw.MemoryImage(imgBytes);
              widgets.add(pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 6),
                child: pw.Image(memImg, height: 200, fit: pw.BoxFit.contain),
              ));
            } catch (_) {}
          }
          if (b.text.trim().isNotEmpty) {
            widgets.add(pw.Text(b.text.trim(), style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey600)));
          }
        case BlockType.pdf:
          widgets.add(pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            child: pw.Text(
              'PDF-Anhang: ${b.fileName ?? 'Dokument.pdf'}',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.red700),
            ),
          ));
        case BlockType.table:
          if (b.rows.isNotEmpty) {
            widgets.add(pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              child: pw.TableHelper.fromTextArray(
                data: b.rows,
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10.5),
                cellStyle: const pw.TextStyle(fontSize: 10),
                headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
                border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.6),
              ),
            ));
          }
        case BlockType.paragraph:
          widgets.add(pw.Padding(
            padding: pw.EdgeInsets.only(left: leftPad, bottom: 4),
            child: pw.Text(
              b.text,
              style: pw.TextStyle(
                fontSize: 11.5,
                fontWeight: b.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                fontStyle: b.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
              ),
            ),
          ));
      }
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (_) => widgets,
      ),
    );

    final tmpDir = await getTemporaryDirectory();
    final file = File(p.join(tmpDir.path, _safeFilename(note.title, 'pdf')));
    await file.writeAsBytes(await pdf.save());
    return file;
  }

  static Future<void> shareNote(NoteModel note, ExportFormat format) async {
    final tmpDir = await getTemporaryDirectory();
    final subject = note.title.trim().isEmpty ? 'Zettelwerk Notiz' : note.title.trim();

    switch (format) {
      case ExportFormat.txt:
        final content = toPlainText(note);
        final file = File(p.join(tmpDir.path, _safeFilename(note.title, 'txt')));
        await file.writeAsString(content);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'text/plain')],
          subject: subject,
          text: content,
        );
      case ExportFormat.markdown:
        final content = toMarkdown(note);
        final file = File(p.join(tmpDir.path, _safeFilename(note.title, 'md')));
        await file.writeAsString(content);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'text/markdown')],
          subject: subject,
        );
      case ExportFormat.pdf:
        final file = await toPdfFile(note);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/pdf')],
          subject: subject,
        );
    }
  }
}
