import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'data/local_db.dart';
import 'services/share_receiver_service.dart';
import 'services/sync_service.dart';
import 'state/app_controller.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ZettelwerkBootstrapApp());
}

class ZettelwerkBootstrapApp extends StatefulWidget {
  const ZettelwerkBootstrapApp({super.key});

  @override
  State<ZettelwerkBootstrapApp> createState() => _ZettelwerkBootstrapAppState();
}

class _ZettelwerkBootstrapAppState extends State<ZettelwerkBootstrapApp> {
  late final AppController _controller;
  late final ShareReceiverService _shareReceiver;
  StreamSubscription<Uri>? _linkSub;
  bool _ready = false;
  String? _initError;

  @override
  void initState() {
    super.initState();
    _controller = AppController(
      db: LocalDb(),
      sync: SyncService(),
    );
    _shareReceiver = ShareReceiverService();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      await _controller.init();
      unawaited(_initDeepLinks());
      if (mounted) {
        setState(() => _ready = true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _initError = e.toString());
      }
    }
  }

  Future<void> _initDeepLinks() async {
    try {
      final appLinks = AppLinks();
      final initial = await appLinks.getInitialLink();
      if (initial != null) {
        unawaited(_controller.handleDeepLink(initial));
      }
      _linkSub = appLinks.uriLinkStream.listen((uri) {
        unawaited(_controller.handleDeepLink(uri));
      });
    } catch (_) {
      // Ignore if platform link plugin is unavailable
    }
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    _shareReceiver.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        Widget home;
        if (_initError != null) {
          home = Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 48, color: Colors.red),
                    const SizedBox(height: 12),
                    const Text(
                      'Zettelwerk konnte nicht gestartet werden',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _initError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () {
                        setState(() {
                          _initError = null;
                          _ready = false;
                        });
                        _bootstrap();
                      },
                      child: const Text('Erneut versuchen'),
                    ),
                  ],
                ),
              ),
            ),
          );
        } else if (!_ready) {
          home = const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        } else {
          home = HomeScreen(controller: _controller, shareReceiver: _shareReceiver);
        }

        return MaterialApp(
          title: 'Zettelwerk',
          debugShowCheckedModeBanner: false,
          theme: ZettelTheme.light(_controller.accent),
          darkTheme: ZettelTheme.dark(_controller.accent),
          themeMode: _controller.themeMode,
          home: home,
        );
      },
    );
  }
}
