import 'dart:convert';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

enum BlockType {
  paragraph,
  heading1,
  heading2,
  heading3,
  bullet,
  numbered,
  todo,
  quote,
  divider,
  image,
  pdf,
  table,
  link,
  noteLink;

  static BlockType fromString(String value) {
    return BlockType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => BlockType.paragraph,
    );
  }
}

class NoteBlock {
  final String id;
  final BlockType type;
  final String text;
  final int indent;
  final bool checked;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;
  final bool highlight;
  final bool code;
  final String? url;
  final String? previewTitle;
  final String? previewDescription;
  final String? previewImageUrl;
  final bool showPreview;
  final bool collapsed;
  final String? linkedNoteId;
  final String? mediaId;
  final String? localImagePath;
  final String? ocrText;
  final String? fileName;
  final int? fileSizeBytes;
  final List<List<String>> rows;

  const NoteBlock({
    required this.id,
    this.type = BlockType.paragraph,
    this.text = '',
    this.indent = 0,
    this.checked = false,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.highlight = false,
    this.code = false,
    this.url,
    this.previewTitle,
    this.previewDescription,
    this.previewImageUrl,
    this.showPreview = true,
    this.collapsed = false,
    this.linkedNoteId,
    this.mediaId,
    this.localImagePath,
    this.ocrText,
    this.fileName,
    this.fileSizeBytes,
    this.rows = const [],
  });

  factory NoteBlock.create({
    BlockType type = BlockType.paragraph,
    String text = '',
    int indent = 0,
    bool checked = false,
    String? url,
    String? previewTitle,
    String? previewDescription,
    String? previewImageUrl,
    bool showPreview = true,
    bool collapsed = false,
    String? linkedNoteId,
    String? mediaId,
    String? localImagePath,
    String? ocrText,
    String? fileName,
    int? fileSizeBytes,
    List<List<String>>? rows,
  }) {
    return NoteBlock(
      id: _uuid.v4(),
      type: type,
      text: text,
      indent: indent.clamp(0, 5),
      checked: checked,
      url: url,
      previewTitle: previewTitle,
      previewDescription: previewDescription,
      previewImageUrl: previewImageUrl,
      showPreview: showPreview,
      collapsed: collapsed,
      linkedNoteId: linkedNoteId,
      mediaId: mediaId,
      localImagePath: localImagePath,
      ocrText: ocrText,
      fileName: fileName,
      fileSizeBytes: fileSizeBytes,
      rows: rows ??
          (type == BlockType.table
              ? [
                  ['Spalte 1', 'Spalte 2'],
                  ['', ''],
                ]
              : const []),
    );
  }

  NoteBlock copyWith({
    BlockType? type,
    String? text,
    int? indent,
    bool? checked,
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strikethrough,
    bool? highlight,
    bool? code,
    String? url,
    String? previewTitle,
    String? previewDescription,
    String? previewImageUrl,
    bool? showPreview,
    bool? collapsed,
    String? linkedNoteId,
    String? mediaId,
    String? localImagePath,
    String? ocrText,
    String? fileName,
    int? fileSizeBytes,
    List<List<String>>? rows,
  }) {
    return NoteBlock(
      id: id,
      type: type ?? this.type,
      text: text ?? this.text,
      indent: (indent ?? this.indent).clamp(0, 5),
      checked: checked ?? this.checked,
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strikethrough: strikethrough ?? this.strikethrough,
      highlight: highlight ?? this.highlight,
      code: code ?? this.code,
      url: url ?? this.url,
      previewTitle: previewTitle ?? this.previewTitle,
      previewDescription: previewDescription ?? this.previewDescription,
      previewImageUrl: previewImageUrl ?? this.previewImageUrl,
      showPreview: showPreview ?? this.showPreview,
      collapsed: collapsed ?? this.collapsed,
      linkedNoteId: linkedNoteId ?? this.linkedNoteId,
      mediaId: mediaId ?? this.mediaId,
      localImagePath: localImagePath ?? this.localImagePath,
      ocrText: ocrText ?? this.ocrText,
      fileName: fileName ?? this.fileName,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      rows: rows ?? this.rows,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type.name,
      'text': text,
      if (indent > 0) 'indent': indent,
      if (checked) 'checked': checked,
      if (bold) 'bold': bold,
      if (italic) 'italic': italic,
      if (underline) 'underline': underline,
      if (strikethrough) 'strikethrough': strikethrough,
      if (highlight) 'highlight': highlight,
      if (code) 'code': code,
      if (url != null) 'url': url,
      if (previewTitle != null) 'previewTitle': previewTitle,
      if (previewDescription != null) 'previewDescription': previewDescription,
      if (previewImageUrl != null) 'previewImageUrl': previewImageUrl,
      if (!showPreview) 'showPreview': false,
      if (collapsed) 'collapsed': true,
      if (linkedNoteId != null) 'linkedNoteId': linkedNoteId,
      if (mediaId != null) 'mediaId': mediaId,
      if (localImagePath != null) 'localImagePath': localImagePath,
      if (ocrText != null && ocrText!.isNotEmpty) 'ocrText': ocrText,
      if (fileName != null) 'fileName': fileName,
      if (fileSizeBytes != null) 'fileSizeBytes': fileSizeBytes,
      if (rows.isNotEmpty) 'rows': rows,
    };
  }

  factory NoteBlock.fromJson(Map<String, dynamic> json) {
    final rawRows = json['rows'];
    final parsedRows = <List<String>>[];
    if (rawRows is List) {
      for (final row in rawRows) {
        if (row is List) {
          parsedRows.add(row.map((e) => e?.toString() ?? '').toList());
        }
      }
    }

    return NoteBlock(
      id: (json['id'] as String?) ?? _uuid.v4(),
      type: BlockType.fromString((json['type'] as String?) ?? 'paragraph'),
      text: (json['text'] as String?) ?? '',
      indent: ((json['indent'] as num?)?.toInt() ?? 0).clamp(0, 5),
      checked: json['checked'] == true,
      bold: json['bold'] == true,
      italic: json['italic'] == true,
      underline: json['underline'] == true,
      strikethrough: json['strikethrough'] == true,
      highlight: json['highlight'] == true,
      code: json['code'] == true,
      url: json['url'] as String?,
      previewTitle: json['previewTitle'] as String?,
      previewDescription: json['previewDescription'] as String?,
      previewImageUrl: json['previewImageUrl'] as String?,
      showPreview: json['showPreview'] != false,
      collapsed: json['collapsed'] == true,
      linkedNoteId: json['linkedNoteId'] as String?,
      mediaId: json['mediaId'] as String?,
      localImagePath: json['localImagePath'] as String?,
      ocrText: json['ocrText'] as String?,
      fileName: json['fileName'] as String?,
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      rows: parsedRows,
    );
  }
}

class NoteDocument {
  final int version;
  final List<NoteBlock> blocks;

  const NoteDocument({this.version = 1, required this.blocks});

  factory NoteDocument.empty() {
    return NoteDocument(blocks: [NoteBlock.create()]);
  }

  factory NoteDocument.fromPlainText(String text) {
    final lines = text.split('\n');
    if (lines.isEmpty) return NoteDocument.empty();
    return NoteDocument(
      blocks: lines.map((line) => NoteBlock.create(text: line)).toList(),
    );
  }

  String toJsonString() {
    return jsonEncode({
      'version': version,
      'blocks': blocks.map((b) => b.toJson()).toList(),
    });
  }

  factory NoteDocument.fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && decoded['blocks'] is List) {
        final list = (decoded['blocks'] as List)
            .whereType<Map<String, dynamic>>()
            .map(NoteBlock.fromJson)
            .toList();
        return NoteDocument(
          version: (decoded['version'] as num?)?.toInt() ?? 1,
          blocks: list.isEmpty ? [NoteBlock.create()] : list,
        );
      }
    } catch (_) {
      // Fallback to plain text paragraph
    }
    return NoteDocument.empty();
  }

  int get openTodoCount => blocks.where((b) => b.type == BlockType.todo && !b.checked).length;

  String extractPlainText() {
    final buffer = StringBuffer();
    for (final block in blocks) {
      if (block.type == BlockType.table) {
        for (final row in block.rows) {
          final joined = row.where((c) => c.trim().isNotEmpty).join(' | ');
          if (joined.isNotEmpty) {
            buffer.writeln(joined);
          }
        }
      } else if (block.type == BlockType.link) {
        final label = block.text.trim();
        final link = block.url?.trim() ?? '';
        if (label.isNotEmpty) buffer.writeln(label);
        if (link.isNotEmpty) buffer.writeln(link);
      } else if (block.type == BlockType.pdf) {
        if (block.fileName?.trim().isNotEmpty == true) buffer.writeln(block.fileName!.trim());
        if (block.text.trim().isNotEmpty) buffer.writeln(block.text.trim());
      } else {
        if (block.text.trim().isNotEmpty) buffer.writeln(block.text.trim());
        if (block.ocrText?.trim().isNotEmpty == true) buffer.writeln(block.ocrText!.trim());
      }
    }
    return buffer.toString().trim();
  }
}
