import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'data/local_db.dart';
import 'services/sync_service.dart';
import 'state/app_controller.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final controller = AppController(
    db: LocalDb(),
    sync: SyncService(),
  );
  await controller.init();

  runApp(ZettelwerkApp(controller: controller));
}

class ZettelwerkApp extends StatefulWidget {
  final AppController controller;

  const ZettelwerkApp({super.key, required this.controller});

  @override
  State<ZettelwerkApp> createState() => _ZettelwerkAppState();
}

class _ZettelwerkAppState extends State<ZettelwerkApp> {
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    _initDeepLinks();
  }

  Future<void> _initDeepLinks() async {
    try {
      final appLinks = AppLinks();
      final initial = await appLinks.getInitialLink();
      if (initial != null) {
        unawaited(widget.controller.handleDeepLink(initial));
      }
      _linkSub = appLinks.uriLinkStream.listen((uri) {
        unawaited(widget.controller.handleDeepLink(uri));
      });
    } catch (_) {
      // Ignore if platform link plugin is unavailable in tests
    }
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'Zettelwerk',
          debugShowCheckedModeBanner: false,
          theme: ZettelTheme.light(),
          darkTheme: ZettelTheme.dark(),
          themeMode: widget.controller.themeMode,
          home: HomeScreen(controller: widget.controller),
        );
      },
    );
  }
}
