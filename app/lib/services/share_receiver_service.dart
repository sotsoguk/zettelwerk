import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

class SharedPayload {
  final String? text;
  final String? subject;
  final String? imagePath;

  const SharedPayload({this.text, this.subject, this.imagePath});

  bool get isEmpty =>
      (text?.trim().isEmpty ?? true) &&
      (subject?.trim().isEmpty ?? true) &&
      (imagePath?.trim().isEmpty ?? true);

  String? get extractedUrl {
    final t = text?.trim() ?? '';
    if (t.isEmpty) return null;
    final match = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(t);
    return match?.group(0);
  }
}

class ShareReceiverService {
  static const _channel = MethodChannel('uk.sotsog.zettelwerk/share');
  final _controller = StreamController<SharedPayload>.broadcast();
  bool _initialized = false;

  Stream<SharedPayload> get stream => _controller.stream;

  Future<void> init() async {
    if (_initialized || !Platform.isAndroid) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedPayload' && call.arguments is Map) {
        final payload = _parseMap(call.arguments as Map);
        if (!payload.isEmpty) {
          _controller.add(payload);
        }
      }
    });

    try {
      final initial = await _channel.invokeMethod<dynamic>('getInitialSharedPayload');
      if (initial is Map) {
        final payload = _parseMap(initial);
        if (!payload.isEmpty) {
          _controller.add(payload);
        }
      }
    } catch (_) {
      // Channel unavailable on non-Android platforms or tests
    }
  }

  SharedPayload _parseMap(Map raw) {
    return SharedPayload(
      text: raw['text']?.toString(),
      subject: raw['subject']?.toString(),
      imagePath: raw['imagePath']?.toString(),
    );
  }

  void dispose() {
    _controller.close();
  }
}
