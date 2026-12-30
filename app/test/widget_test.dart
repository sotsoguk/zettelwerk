import 'package:flutter_test/flutter_test.dart';
import 'package:zettelwerk/models/note_block.dart';

void main() {
  group('NoteDocument & NoteBlock serialization', () {
    test('round-trips nested lists, todos, tables, and links', () {
      final doc = NoteDocument(blocks: [
        NoteBlock.create(type: BlockType.heading1, text: 'Urlaubsplanung'),
        NoteBlock.create(type: BlockType.bullet, text: 'Packliste', indent: 0),
        NoteBlock.create(type: BlockType.bullet, text: 'Reisepass', indent: 1),
        NoteBlock.create(type: BlockType.todo, text: 'Sonnencreme', checked: true),
        NoteBlock.create(
          type: BlockType.link,
          text: 'Hotel',
          url: 'https://example.com/hotel',
        ),
        NoteBlock.create(type: BlockType.table, rows: [
          ['Tag', 'Plan'],
          ['Montag', 'Anreise'],
        ]),
      ]);

      final encoded = doc.toJsonString();
      final decoded = NoteDocument.fromJsonString(encoded);

      expect(decoded.blocks.length, 6);
      expect(decoded.blocks[0].type, BlockType.heading1);
      expect(decoded.blocks[2].indent, 1);
      expect(decoded.blocks[3].checked, isTrue);
      expect(decoded.blocks[4].url, 'https://example.com/hotel');
      expect(decoded.blocks[5].rows[1][1], 'Anreise');

      final plain = decoded.extractPlainText();
      expect(plain, contains('Urlaubsplanung'));
      expect(plain, contains('Reisepass'));
      expect(plain, contains('Anreise'));
      expect(plain, contains('https://example.com/hotel'));
    });
  });
}
