import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class OcrService {
  static bool get isSupported => Platform.isAndroid || Platform.isIOS;

  static Future<String?> recognizeTextFromFile(String imagePath) async {
    if (!isSupported) return null;
    if (!File(imagePath).existsSync()) return null;

    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(inputImage);
      final cleaned = recognized.text.trim();
      return cleaned.isEmpty ? null : cleaned;
    } catch (_) {
      return null;
    } finally {
      await recognizer.close();
    }
  }
}
