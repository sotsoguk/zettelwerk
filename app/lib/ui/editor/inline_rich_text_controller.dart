import 'package:flutter/material.dart';

/// Custom TextEditingController that renders inline formatting markers live:
/// **bold**, *italic*, __underline__, ~~strikethrough~~, ==highlight==, `code`.
class InlineRichTextController extends TextEditingController {
  InlineRichTextController({super.text});

  static final RegExp _tokenPattern = RegExp(
    r'(\*\*[^*\n]+\*\*|__[^_\n]+__|~~[^~\n]+~~|==[^=\n]+==|`[^`\n]+`|\*[^*\n]+\*)',
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle();
    final scheme = Theme.of(context).colorScheme;
    final raw = text;
    if (raw.isEmpty) {
      return TextSpan(style: baseStyle, text: '');
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    final markerStyle = baseStyle.copyWith(
      color: (baseStyle.color ?? scheme.onSurface).withValues(alpha: 0.28),
      fontWeight: FontWeight.normal,
      fontStyle: FontStyle.normal,
    );

    for (final match in _tokenPattern.allMatches(raw)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: raw.substring(cursor, match.start), style: baseStyle));
      }

      final token = match.group(0)!;
      String marker;
      TextStyle innerStyle;

      if (token.startsWith('**') && token.endsWith('**')) {
        marker = '**';
        innerStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);
      } else if (token.startsWith('__') && token.endsWith('__')) {
        marker = '__';
        innerStyle = baseStyle.copyWith(decoration: TextDecoration.underline);
      } else if (token.startsWith('~~') && token.endsWith('~~')) {
        marker = '~~';
        innerStyle = baseStyle.copyWith(decoration: TextDecoration.lineThrough);
      } else if (token.startsWith('==') && token.endsWith('==')) {
        marker = '==';
        innerStyle = baseStyle.copyWith(
          backgroundColor: scheme.primary.withValues(alpha: 0.28),
        );
      } else if (token.startsWith('`') && token.endsWith('`')) {
        marker = '`';
        innerStyle = baseStyle.copyWith(
          fontFamily: 'monospace',
          backgroundColor: scheme.surfaceContainerHigh,
        );
      } else {
        marker = '*';
        innerStyle = baseStyle.copyWith(fontStyle: FontStyle.italic);
      }

      final inner = token.substring(marker.length, token.length - marker.length);
      spans.add(TextSpan(text: marker, style: markerStyle));
      spans.add(TextSpan(text: inner, style: innerStyle));
      spans.add(TextSpan(text: marker, style: markerStyle));

      cursor = match.end;
    }

    if (cursor < raw.length) {
      spans.add(TextSpan(text: raw.substring(cursor), style: baseStyle));
    }

    return TextSpan(style: baseStyle, children: spans);
  }
}
