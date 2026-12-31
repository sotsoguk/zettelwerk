import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

Future<String?> showVoiceCaptureSheet(BuildContext context) async {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => const _VoiceCaptureContent(),
  );
}

class _VoiceCaptureContent extends StatefulWidget {
  const _VoiceCaptureContent();

  @override
  State<_VoiceCaptureContent> createState() => _VoiceCaptureContentState();
}

class _VoiceCaptureContentState extends State<_VoiceCaptureContent> {
  final SpeechToText _speech = SpeechToText();
  final TextEditingController _textCtrl = TextEditingController();
  bool _available = false;
  bool _listening = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _initAndStart();
  }

  Future<void> _initAndStart() async {
    try {
      final ok = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() => _listening = false);
          }
        },
        onError: (err) {
          if (!mounted) return;
          setState(() {
            _listening = false;
            _statusMessage = 'Spracherkennung: ${err.errorMsg}';
          });
        },
      );
      if (!mounted) return;
      setState(() => _available = ok);
      if (ok) {
        await _startListening();
      } else {
        setState(() => _statusMessage = 'Spracherkennung auf diesem Gerät nicht verfügbar.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Spracherkennung nicht verfügbar: $e');
      }
    }
  }

  Future<void> _startListening() async {
    if (!_available) return;
    setState(() {
      _listening = true;
      _statusMessage = 'Höre zu (On-Device bevorzugt)…';
    });
    final baseText = _textCtrl.text.trim();
    await _speech.listen(
      localeId: 'de_DE',
      listenOptions: SpeechListenOptions(
        onDevice: true,
        partialResults: true,
        listenMode: ListenMode.dictation,
      ),
      onResult: (result) {
        if (!mounted) return;
        final combined = baseText.isEmpty
            ? result.recognizedWords
            : '$baseText ${result.recognizedWords}';
        _textCtrl.value = TextEditingValue(
          text: combined,
          selection: TextSelection.collapsed(offset: combined.length),
        );
      },
    );
  }

  Future<void> _stopListening() async {
    await _speech.stop();
    if (mounted) {
      setState(() {
        _listening = false;
        _statusMessage = 'Pausiert';
      });
    }
  }

  @override
  void dispose() {
    _speech.stop();
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                _listening ? Icons.mic : Icons.mic_none_rounded,
                color: _listening ? scheme.error : scheme.primary,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Spracheingabe',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurface.withValues(alpha: 0.65),
                ),
              ),
            ),
          TextField(
            controller: _textCtrl,
            maxLines: 5,
            minLines: 3,
            decoration: InputDecoration(
              hintText: 'Sprich jetzt… der Text erscheint hier live.',
              filled: true,
              fillColor: scheme.surfaceContainerLow,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: scheme.outlineVariant),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: _available
                    ? (_listening ? _stopListening : _startListening)
                    : null,
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_listening ? 'Stopp' : 'Aufnehmen'),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () {
                  final text = _textCtrl.text.trim();
                  Navigator.pop(context, text.isEmpty ? null : text);
                },
                icon: const Icon(Icons.check),
                label: const Text('Einfügen'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
