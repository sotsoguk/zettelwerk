import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class OcrResult {
  final String? text;
  final String? error;

  const OcrResult({this.text, this.error});
}

class OcrService {
  static bool get isSupported => Platform.isAndroid || Platform.isIOS;

  static Future<OcrResult> recognizeTextFromFile(String imagePath) async {
    if (!isSupported) {
      return const OcrResult(error: 'OCR wird auf dieser Plattform nicht unterstützt.');
    }
    if (!File(imagePath).existsSync()) {
      return const OcrResult(error: 'Bilddatei lokal nicht gefunden.');
    }

    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(inputImage);
      final cleaned = recognized.text.trim();
      return OcrResult(text: cleaned.isEmpty ? null : cleaned);
    } catch (e) {
      return OcrResult(error: 'OCR-Fehler: $e');
    } finally {
      await recognizer.close();
    }
  }
}
