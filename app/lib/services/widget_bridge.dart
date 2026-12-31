import 'dart:io';
import 'package:flutter/services.dart';

class WidgetBridge {
  static const _channel = MethodChannel('uk.sotsog.zettelwerk/widget');

  static Future<void> refreshWidgets() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('refreshWidgets');
    } catch (_) {
      // Ignore in tests or when widget provider is not active
    }
  }
}
