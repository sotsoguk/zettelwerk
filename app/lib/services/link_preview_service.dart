import 'dart:convert';
import 'package:http/http.dart' as http;

class LinkPreviewData {
  final String? title;
  final String? description;
  final String? imageUrl;

  const LinkPreviewData({this.title, this.description, this.imageUrl});

  bool get hasData =>
      (title?.isNotEmpty ?? false) ||
      (description?.isNotEmpty ?? false) ||
      (imageUrl?.isNotEmpty ?? false);
}

class LinkPreviewService {
  static Future<LinkPreviewData?> fetch(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    try {
      final client = http.Client();
      try {
        final req = http.Request('GET', uri)
          ..headers['User-Agent'] = 'Zettelwerk/1.0 (LinkPreview)'
          ..headers['Accept'] = 'text/html,application/xhtml+xml';
        final streamed = await client.send(req).timeout(const Duration(seconds: 4));
        if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
          return null;
        }
        final contentType = streamed.headers['content-type'] ?? '';
        if (!contentType.contains('text/html') && !contentType.contains('application/xhtml')) {
          return null;
        }

        // Read at most 64 KB to keep previews fast and lightweight
        final bytes = <int>[];
        await for (final chunk in streamed.stream) {
          bytes.addAll(chunk);
          if (bytes.length >= 65536) break;
        }
        final html = utf8.decode(bytes, allowMalformed: true);

        final ogTitle = _extractMeta(html, 'og:title') ?? _extractTitleTag(html);
        final ogDesc = _extractMeta(html, 'og:description') ?? _extractMeta(html, 'description');
        var ogImg = _extractMeta(html, 'og:image');

        if (ogImg != null && ogImg.isNotEmpty) {
          final resolvedImg = uri.resolve(ogImg);
          if (resolvedImg.scheme == 'http' || resolvedImg.scheme == 'https') {
            ogImg = resolvedImg.toString();
          } else {
            ogImg = null;
          }
        }

        final data = LinkPreviewData(
          title: _clean(ogTitle),
          description: _clean(ogDesc),
          imageUrl: ogImg,
        );
        return data.hasData ? data : null;
      } finally {
        client.close();
      }
    } catch (_) {
      return null;
    }
  }

  static String? _extractMeta(String html, String nameOrProperty) {
    final escaped = RegExp.escape(nameOrProperty);
    final pattern1 = RegExp(
      '<meta[^>]+(?:property|name)=["\']$escaped["\'][^>]+content=["\']([^"\']+)["\']',
      caseSensitive: false,
    );
    final match1 = pattern1.firstMatch(html);
    if (match1 != null) return match1.group(1);

    final pattern2 = RegExp(
      '<meta[^>]+content=["\']([^"\']+)["\'][^>]+(?:property|name)=["\']$escaped["\']',
      caseSensitive: false,
    );
    final match2 = pattern2.firstMatch(html);
    return match2?.group(1);
  }

  static String? _extractTitleTag(String html) {
    final match = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false).firstMatch(html);
    return match?.group(1);
  }

  static String? _clean(String? raw) {
    if (raw == null) return null;
    final decoded = raw
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return decoded.isEmpty ? null : decoded;
  }
}
