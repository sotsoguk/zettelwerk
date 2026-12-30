import 'package:flutter/material.dart';
import '../../state/app_controller.dart';
import '../theme.dart';
import 'account_dialog.dart';

class SettingsDialog extends StatelessWidget {
  final AppController controller;

  const SettingsDialog({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final user = controller.currentUser;

        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.settings_outlined, size: 22),
              SizedBox(width: 8),
              Text('Einstellungen'),
            ],
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Theme section
                  Text(
                    'Erscheinungsbild',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.system,
                          icon: Icon(Icons.brightness_auto_outlined, size: 16),
                          label: Text('System', style: TextStyle(fontSize: 12)),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          icon: Icon(Icons.light_mode_outlined, size: 16),
                          label: Text('Hell', style: TextStyle(fontSize: 12)),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          icon: Icon(Icons.dark_mode_outlined, size: 16),
                          label: Text('Dunkel', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                      selected: {controller.themeMode},
                      onSelectionChanged: (s) => controller.setThemeMode(s.first),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Accent color section
                  Text(
                    'Akzentfarbe',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final accent in ZettelAccent.values)
                        _AccentDot(
                          accent: accent,
                          selected: controller.accent == accent,
                          isDark: Theme.of(context).brightness == Brightness.dark,
                          onTap: () => controller.setAccent(accent),
                        ),
                    ],
                  ),

                  const SizedBox(height: 20),
                  const Divider(),
                  const SizedBox(height: 12),

                  // Sync Account section
                  Text(
                    'Konto & Synchronisierung',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface.withValues(alpha: 0.65),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: scheme.primaryContainer,
                              child: Icon(
                                user != null ? Icons.person : Icons.cloud_off_outlined,
                                size: 18,
                                color: scheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    user != null ? user.displayName : 'Nicht verbunden (Lokal)',
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    user != null
                                        ? '@${user.username} • ${controller.sync.serverUrl ?? ''}'
                                        : 'Verbinde dein NAS-Sync-Konto',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: scheme.onSurface.withValues(alpha: 0.65),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            if (user != null) ...[
                              OutlinedButton.icon(
                                onPressed: () => controller.syncNow(),
                                icon: const Icon(Icons.sync, size: 16),
                                label: const Text('Sync'),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () async {
                                  await controller.logout();
                                },
                                child: Text('Abmelden', style: TextStyle(color: scheme.error)),
                              ),
                            ] else
                              FilledButton.icon(
                                onPressed: () {
                                  showDialog<void>(
                                    context: context,
                                    builder: (_) => AccountDialog(controller: controller),
                                  );
                                },
                                icon: const Icon(Icons.login, size: 16),
                                label: const Text('Anmelden / Registrieren'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fertig'),
            ),
          ],
        );
      },
    );
  }
}

class _AccentDot extends StatelessWidget {
  final ZettelAccent accent;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _AccentDot({
    required this.accent,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isDark ? accent.darkColor : accent.lightColor;
    return Tooltip(
      message: accent.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: selected
                ? Border.all(
                    color: Theme.of(context).colorScheme.onSurface,
                    width: 2.5,
                  )
                : null,
          ),
          child: selected
              ? Icon(
                  Icons.check,
                  size: 18,
                  color: isDark && accent == ZettelAccent.mono ? Colors.black : Colors.white,
                )
              : null,
        ),
      ),
    );
  }
}
